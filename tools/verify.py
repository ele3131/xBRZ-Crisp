#!/usr/bin/env python3
"""Headless validator, multi-profile GLSL ES compiler, static linter, and pixel-diff runner.

Requires zero external packages beyond Python 3 + Pillow/NumPy + system libEGL/libGLESv2.

Usage:
    python3 tools/verify.py                        # Sync check + lint + ES 1.00 / ES 3.00 compile + multipass
    python3 tools/verify.py --diff                 # Pixel-diff 12 GBA scenes in docs/img/ vs docs/img/*-crisp20.png
    python3 tools/verify.py --save-baseline DIR    # Save 6x reference renders into DIR before refactoring
    python3 tools/verify.py --diff-baseline DIR    # Assert 0 pixel changes (or inspect deltas) vs DIR
"""
import argparse
import concurrent.futures
import ctypes
import glob
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOLS_DIR = os.path.join(ROOT, "tools")
SRC_DIR = os.path.join(TOOLS_DIR, "src")
SHADERS_DIR = os.path.join(ROOT, "shaders")
DOCS_IMG_DIR = os.path.join(ROOT, "docs", "img")
SPV_CACHE_PATH = os.path.join(ROOT, "build", "cache", "verify", "spv_ok.json")

os.environ.setdefault("LP_NATIVE_VECTOR_WIDTH", "128")


class HeadlessGLES:
    """Zero-dependency ctypes wrapper over surfaceless EGL + OpenGL ES 2/3."""

    EGL_DEFAULT_DISPLAY = None
    EGL_NO_CONTEXT = None
    EGL_NO_SURFACE = None
    EGL_NO_DISPLAY = None
    EGL_PLATFORM_SURFACELESS_MESA = 0x31DD
    EGL_SURFACE_TYPE = 0x3033
    EGL_RENDERABLE_TYPE = 0x3040
    EGL_OPENGL_ES2_BIT = 0x0004
    EGL_RED_SIZE = 0x3024
    EGL_GREEN_SIZE = 0x3023
    EGL_BLUE_SIZE = 0x3022
    EGL_ALPHA_SIZE = 0x3021
    EGL_NONE = 0x3038
    EGL_OPENGL_ES_API = 0x30A0
    EGL_CONTEXT_CLIENT_VERSION = 0x3098

    GL_VERTEX_SHADER = 0x8B31
    GL_FRAGMENT_SHADER = 0x8B30
    GL_COMPILE_STATUS = 0x8B81
    GL_LINK_STATUS = 0x8B82
    GL_ARRAY_BUFFER = 0x8892
    GL_STATIC_DRAW = 0x88E4
    GL_DYNAMIC_DRAW = 0x88E8
    GL_FLOAT = 0x1406
    GL_FALSE = 0
    GL_TEXTURE_2D = 0x0DE1
    GL_TEXTURE_MIN_FILTER = 0x2801
    GL_TEXTURE_MAG_FILTER = 0x2800
    GL_TEXTURE_WRAP_S = 0x2802
    GL_TEXTURE_WRAP_T = 0x2803
    GL_NEAREST = 0x2600
    GL_CLAMP_TO_EDGE = 0x812F
    GL_RGBA = 0x1908
    GL_UNSIGNED_BYTE = 0x1401
    GL_UNPACK_ALIGNMENT = 0x0CF5
    GL_PACK_ALIGNMENT = 0x0D05
    GL_FRAMEBUFFER = 0x8D40
    GL_COLOR_ATTACHMENT0 = 0x8CE0
    GL_TEXTURE0 = 0x84C0
    GL_TRIANGLE_STRIP = 0x0005

    def __init__(self) -> None:
        self.egl = ctypes.CDLL("libEGL.so.1")
        self.gl = ctypes.CDLL("libGLESv2.so.2")
        self._bind_prototypes()
        self.dpy = self._init_display()
        self.ctx = self._init_context()
        self.vbo = self._init_quad()
        self._vbo_uv: tuple[float, float] = (1.0, 1.0)
        self._uloc_cache: dict[tuple[int, bytes], int] = {}
        self._pot_pool: dict[tuple[int, int], tuple[int, list[int], list[int]]] = {}
        self._out_fbo: tuple[int, int, int, int] | None = None

    def _bind_prototypes(self) -> None:
        self.egl.eglGetProcAddress.argtypes = [ctypes.c_char_p]
        self.egl.eglGetProcAddress.restype = ctypes.c_void_p
        self.egl.eglInitialize.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_int)]
        self.egl.eglInitialize.restype = ctypes.c_uint
        self.egl.eglChooseConfig.argtypes = [
            ctypes.c_void_p, ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_void_p),
            ctypes.c_int, ctypes.POINTER(ctypes.c_int),
        ]
        self.egl.eglChooseConfig.restype = ctypes.c_uint
        self.egl.eglBindAPI.argtypes = [ctypes.c_uint]
        self.egl.eglBindAPI.restype = ctypes.c_uint
        self.egl.eglCreateContext.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.POINTER(ctypes.c_int)]
        self.egl.eglCreateContext.restype = ctypes.c_void_p
        self.egl.eglMakeCurrent.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p]
        self.egl.eglMakeCurrent.restype = ctypes.c_uint
        self.egl.eglDestroyContext.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
        self.egl.eglTerminate.argtypes = [ctypes.c_void_p]

        self.gl.glCreateShader.argtypes = [ctypes.c_uint]
        self.gl.glCreateShader.restype = ctypes.c_uint
        self.gl.glShaderSource.argtypes = [ctypes.c_uint, ctypes.c_int, ctypes.POINTER(ctypes.c_char_p), ctypes.c_void_p]
        self.gl.glCompileShader.argtypes = [ctypes.c_uint]
        self.gl.glGetShaderiv.argtypes = [ctypes.c_uint, ctypes.c_uint, ctypes.POINTER(ctypes.c_int)]
        self.gl.glGetShaderInfoLog.argtypes = [ctypes.c_uint, ctypes.c_int, ctypes.c_void_p, ctypes.c_char_p]
        self.gl.glDeleteShader.argtypes = [ctypes.c_uint]
        self.gl.glCreateProgram.restype = ctypes.c_uint
        self.gl.glBindAttribLocation.argtypes = [ctypes.c_uint, ctypes.c_uint, ctypes.c_char_p]
        self.gl.glAttachShader.argtypes = [ctypes.c_uint, ctypes.c_uint]
        self.gl.glLinkProgram.argtypes = [ctypes.c_uint]
        self.gl.glGetProgramiv.argtypes = [ctypes.c_uint, ctypes.c_uint, ctypes.POINTER(ctypes.c_int)]
        self.gl.glGetProgramInfoLog.argtypes = [ctypes.c_uint, ctypes.c_int, ctypes.c_void_p, ctypes.c_char_p]
        self.gl.glDeleteProgram.argtypes = [ctypes.c_uint]
        self.gl.glUseProgram.argtypes = [ctypes.c_uint]
        self.gl.glGetUniformLocation.argtypes = [ctypes.c_uint, ctypes.c_char_p]
        self.gl.glGetUniformLocation.restype = ctypes.c_int
        self.gl.glUniform1f.argtypes = [ctypes.c_int, ctypes.c_float]
        self.gl.glUniform2f.argtypes = [ctypes.c_int, ctypes.c_float, ctypes.c_float]
        self.gl.glUniform1i.argtypes = [ctypes.c_int, ctypes.c_int]
        self.gl.glUniformMatrix4fv.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_ubyte, ctypes.POINTER(ctypes.c_float)]
        self.gl.glGenBuffers.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_uint)]
        self.gl.glBindBuffer.argtypes = [ctypes.c_uint, ctypes.c_uint]
        self.gl.glBufferData.argtypes = [ctypes.c_uint, ctypes.c_ssize_t, ctypes.c_void_p, ctypes.c_uint]
        self.gl.glBufferSubData.argtypes = [ctypes.c_uint, ctypes.c_ssize_t, ctypes.c_ssize_t, ctypes.c_void_p]
        self.gl.glDeleteBuffers.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_uint)]
        self.gl.glEnableVertexAttribArray.argtypes = [ctypes.c_uint]
        self.gl.glVertexAttribPointer.argtypes = [ctypes.c_uint, ctypes.c_int, ctypes.c_uint, ctypes.c_ubyte, ctypes.c_int, ctypes.c_void_p]
        self.gl.glGenTextures.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_uint)]
        self.gl.glDeleteTextures.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_uint)]
        self.gl.glBindTexture.argtypes = [ctypes.c_uint, ctypes.c_uint]
        self.gl.glActiveTexture.argtypes = [ctypes.c_uint]
        self.gl.glTexParameteri.argtypes = [ctypes.c_uint, ctypes.c_uint, ctypes.c_int]
        self.gl.glPixelStorei.argtypes = [ctypes.c_uint, ctypes.c_int]
        self.gl.glTexImage2D.argtypes = [
            ctypes.c_uint, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int,
            ctypes.c_int, ctypes.c_uint, ctypes.c_uint, ctypes.c_void_p,
        ]
        self.gl.glTexSubImage2D.argtypes = [
            ctypes.c_uint, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int,
            ctypes.c_uint, ctypes.c_uint, ctypes.c_void_p,
        ]
        self.gl.glGenFramebuffers.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_uint)]
        self.gl.glDeleteFramebuffers.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_uint)]
        self.gl.glBindFramebuffer.argtypes = [ctypes.c_uint, ctypes.c_uint]
        self.gl.glFramebufferTexture2D.argtypes = [ctypes.c_uint, ctypes.c_uint, ctypes.c_uint, ctypes.c_uint, ctypes.c_int]
        self.gl.glViewport.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int]
        self.gl.glDrawArrays.argtypes = [ctypes.c_uint, ctypes.c_int, ctypes.c_int]
        self.gl.glFinish.argtypes = []
        self.gl.glReadPixels.argtypes = [
            ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_uint, ctypes.c_uint, ctypes.c_void_p
        ]

    def _init_display(self) -> int:
        gpd_addr = self.egl.eglGetProcAddress(b"eglGetPlatformDisplayEXT")
        if not gpd_addr:
            raise RuntimeError("eglGetPlatformDisplayEXT unavailable")
        gpd_fn = ctypes.CFUNCTYPE(ctypes.c_void_p, ctypes.c_uint, ctypes.c_void_p, ctypes.c_void_p)(gpd_addr)
        dpy = gpd_fn(self.EGL_PLATFORM_SURFACELESS_MESA, None, None)
        maj, mn = ctypes.c_int(0), ctypes.c_int(0)
        if not dpy or not self.egl.eglInitialize(dpy, ctypes.byref(maj), ctypes.byref(mn)):
            raise RuntimeError("eglInitialize failed")
        return dpy

    def _init_context(self) -> int:
        att = (ctypes.c_int * 13)(
            self.EGL_SURFACE_TYPE, 0,
            self.EGL_RENDERABLE_TYPE, self.EGL_OPENGL_ES2_BIT,
            self.EGL_RED_SIZE, 8, self.EGL_GREEN_SIZE, 8, self.EGL_BLUE_SIZE, 8, self.EGL_ALPHA_SIZE, 8,
            self.EGL_NONE,
        )
        cfg = ctypes.c_void_p()
        ncfg = ctypes.c_int(0)
        if not self.egl.eglChooseConfig(self.dpy, att, ctypes.byref(cfg), 1, ctypes.byref(ncfg)) or ncfg.value < 1:
            raise RuntimeError("eglChooseConfig failed")
        self.egl.eglBindAPI(self.EGL_OPENGL_ES_API)
        ctx_att = (ctypes.c_int * 3)(self.EGL_CONTEXT_CLIENT_VERSION, 3, self.EGL_NONE)
        ctx = self.egl.eglCreateContext(self.dpy, cfg, None, ctx_att)
        if not ctx or not self.egl.eglMakeCurrent(self.dpy, None, None, ctx):
            raise RuntimeError("eglCreateContext / eglMakeCurrent failed")
        return ctx

    def _init_quad(self) -> ctypes.c_uint:
        quad = (ctypes.c_float * 32)(
            -1.0, -1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0,
             1.0, -1.0, 0.0, 1.0, 1.0, 0.0, 0.0, 0.0,
            -1.0,  1.0, 0.0, 1.0, 0.0, 1.0, 0.0, 0.0,
             1.0,  1.0, 0.0, 1.0, 1.0, 1.0, 0.0, 0.0,
        )
        vbo = ctypes.c_uint(0)
        self.gl.glGenBuffers(1, ctypes.byref(vbo))
        self.gl.glBindBuffer(self.GL_ARRAY_BUFFER, vbo)
        self.gl.glBufferData(self.GL_ARRAY_BUFFER, ctypes.sizeof(quad), quad, self.GL_DYNAMIC_DRAW)
        return vbo

    def _set_quad_uv(self, u_max: float, v_max: float) -> None:
        uv = (float(u_max), float(v_max))
        if uv == self._vbo_uv:
            return
        quad = (ctypes.c_float * 32)(
            -1.0, -1.0, 0.0, 1.0, 0.0,   0.0,   0.0, 0.0,
             1.0, -1.0, 0.0, 1.0, uv[0], 0.0,   0.0, 0.0,
            -1.0,  1.0, 0.0, 1.0, 0.0,   uv[1], 0.0, 0.0,
             1.0,  1.0, 0.0, 1.0, uv[0], uv[1], 0.0, 0.0,
        )
        self.gl.glBindBuffer(self.GL_ARRAY_BUFFER, self.vbo)
        self.gl.glBufferSubData(self.GL_ARRAY_BUFFER, 0, ctypes.sizeof(quad), quad)
        self._vbo_uv = uv

    def _uloc(self, prog: int, name: bytes) -> int:
        key = (prog, name)
        loc = self._uloc_cache.get(key)
        if loc is None:
            loc = self.gl.glGetUniformLocation(prog, name)
            self._uloc_cache[key] = loc
        return loc

    def delete_program(self, prog: int) -> None:
        self.gl.glDeleteProgram(prog)
        for k in [k for k in self._uloc_cache if k[0] == prog]:
            del self._uloc_cache[k]

    @staticmethod
    def preprocess_retroarch_glsl(raw_src: str, is_vertex: bool, version_hdr: str, param_uniform: bool = True) -> bytes:
        stage_def = "#define VERTEX" if is_vertex else "#define FRAGMENT"
        param_def = "\n#define PARAMETER_UNIFORM" if param_uniform else ""
        lines = [
            "" if (ln.startswith("#pragma ") or ln.startswith("#version ")) else ln
            for ln in raw_src.splitlines()
        ]
        return f"{version_hdr}\n{stage_def}{param_def}\n" .encode("utf-8") + "\n".join(lines).encode("utf-8")

    def compile_program(self, glsl_path: str, version_hdr: str = "#version 300 es", param_uniform: bool = True) -> int:
        with open(glsl_path, "r", encoding="utf-8") as f:
            raw = f.read()

        def _comp(stype: int, src_bytes: bytes) -> int:
            sh = self.gl.glCreateShader(stype)
            ptr = ctypes.c_char_p(src_bytes)
            self.gl.glShaderSource(sh, 1, ctypes.byref(ptr), None)
            self.gl.glCompileShader(sh)
            ok = ctypes.c_int(0)
            self.gl.glGetShaderiv(sh, self.GL_COMPILE_STATUS, ctypes.byref(ok))
            if not ok.value:
                buf = ctypes.create_string_buffer(4096)
                self.gl.glGetShaderInfoLog(sh, 4096, None, buf)
                self.gl.glDeleteShader(sh)
                raise RuntimeError(f"Compile error in {glsl_path} ({version_hdr}):\n{buf.value.decode('utf-8', 'replace')}")
            return sh

        vs = _comp(self.GL_VERTEX_SHADER, self.preprocess_retroarch_glsl(raw, True, version_hdr, param_uniform))
        fs = _comp(self.GL_FRAGMENT_SHADER, self.preprocess_retroarch_glsl(raw, False, version_hdr, param_uniform))
        prog = self.gl.glCreateProgram()
        self.gl.glBindAttribLocation(prog, 0, b"VertexCoord")
        self.gl.glBindAttribLocation(prog, 1, b"TexCoord")
        self.gl.glAttachShader(prog, vs)
        self.gl.glAttachShader(prog, fs)
        self.gl.glLinkProgram(prog)
        self.gl.glDeleteShader(vs)
        self.gl.glDeleteShader(fs)
        ok = ctypes.c_int(0)
        self.gl.glGetProgramiv(prog, self.GL_LINK_STATUS, ctypes.byref(ok))
        if not ok.value:
            buf = ctypes.create_string_buffer(4096)
            self.gl.glGetProgramInfoLog(prog, 4096, None, buf)
            self.gl.glDeleteProgram(prog)
            raise RuntimeError(f"Link error in {glsl_path} ({version_hdr}):\n{buf.value.decode('utf-8', 'replace')}")
        return prog

    def _make_tex(self, w: int, h: int, data_ptr: ctypes.c_void_p = None) -> ctypes.c_uint:
        t = ctypes.c_uint(0)
        self.gl.glGenTextures(1, ctypes.byref(t))
        self.gl.glBindTexture(self.GL_TEXTURE_2D, t)
        self.gl.glTexParameteri(self.GL_TEXTURE_2D, self.GL_TEXTURE_MIN_FILTER, self.GL_NEAREST)
        self.gl.glTexParameteri(self.GL_TEXTURE_2D, self.GL_TEXTURE_MAG_FILTER, self.GL_NEAREST)
        self.gl.glTexParameteri(self.GL_TEXTURE_2D, self.GL_TEXTURE_WRAP_S, self.GL_CLAMP_TO_EDGE)
        self.gl.glTexParameteri(self.GL_TEXTURE_2D, self.GL_TEXTURE_WRAP_T, self.GL_CLAMP_TO_EDGE)
        self.gl.glPixelStorei(self.GL_UNPACK_ALIGNMENT, 1)
        self.gl.glTexImage2D(self.GL_TEXTURE_2D, 0, self.GL_RGBA, w, h, 0, self.GL_RGBA, self.GL_UNSIGNED_BYTE, data_ptr)
        return t

    @staticmethod
    def _pot_dim(v: int) -> int:
        if v <= 512:
            return 512
        return 1 << (v - 1).bit_length()

    def _get_pot_targets(self, tw: int, th: int) -> tuple[int, list[int], list[int]]:
        entry = self._pot_pool.get((tw, th))
        if entry is not None:
            return entry
        tex_orig = self._make_tex(tw, th, None).value
        n_inter = 4  # Covers both 4-pass (plain) and 5-pass (crisp) intermediate passes
        fbos_arr = (ctypes.c_uint * n_inter)()
        self.gl.glGenFramebuffers(n_inter, fbos_arr)
        tex_pass = []
        fbos = []
        for i in range(n_inter):
            t = self._make_tex(tw, th, None).value
            f = fbos_arr[i]
            self.gl.glBindFramebuffer(self.GL_FRAMEBUFFER, f)
            self.gl.glFramebufferTexture2D(self.GL_FRAMEBUFFER, self.GL_COLOR_ATTACHMENT0, self.GL_TEXTURE_2D, t, 0)
            tex_pass.append(t)
            fbos.append(f)
        entry = (tex_orig, tex_pass, fbos)
        self._pot_pool[(tw, th)] = entry
        return entry

    def _get_out_fbo(self, ow: int, oh: int) -> tuple[int, int]:
        if self._out_fbo is not None:
            cw, ch, tex, fbo = self._out_fbo
            if cw >= ow and ch >= oh:
                return tex, fbo
            self.gl.glDeleteFramebuffers(1, ctypes.byref(ctypes.c_uint(fbo)))
            self.gl.glDeleteTextures(1, ctypes.byref(ctypes.c_uint(tex)))
            nw, nh = max(cw, ow), max(ch, oh)
        else:
            nw, nh = ow, oh
        fbo_c = ctypes.c_uint(0)
        self.gl.glGenFramebuffers(1, ctypes.byref(fbo_c))
        tex = self._make_tex(nw, nh, None).value
        self.gl.glBindFramebuffer(self.GL_FRAMEBUFFER, fbo_c.value)
        self.gl.glFramebufferTexture2D(self.GL_FRAMEBUFFER, self.GL_COLOR_ATTACHMENT0, self.GL_TEXTURE_2D, tex, 0)
        self._out_fbo = (nw, nh, tex, fbo_c.value)
        return tex, fbo_c.value

    def _bind_pass_uniforms(
        self, p: int, i: int, n: int, w: int, h: int, pw: int, ph: int,
        tex_orig: int, tex_pass, ident,
        minc: float, diag: float, tol: float, steep: float, dom: float,
        tw: int | None = None, th: int | None = None,
    ) -> None:
        ftw = float(w if tw is None else tw)
        fth = float(h if th is None else th)
        fw, fh = float(w), float(h)
        self.gl.glUseProgram(p)
        mvp = self._uloc(p, b"MVPMatrix")
        if mvp >= 0:
            self.gl.glUniformMatrix4fv(mvp, 1, self.GL_FALSE, ident)

        def u1f(name: bytes, v: float) -> None:
            loc = self._uloc(p, name)
            if loc >= 0:
                self.gl.glUniform1f(loc, v)

        def u2f(name: bytes, x: float, y: float) -> None:
            loc = self._uloc(p, name)
            if loc >= 0:
                self.gl.glUniform2f(loc, x, y)

        def utex(name: bytes, unit: int, tex: int) -> None:
            loc = self._uloc(p, name)
            if loc >= 0:
                self.gl.glActiveTexture(self.GL_TEXTURE0 + unit)
                self.gl.glBindTexture(self.GL_TEXTURE_2D, tex)
                self.gl.glUniform1i(loc, unit)

        u2f(b"TextureSize", ftw, fth)
        u2f(b"InputSize", fw, fh)
        u2f(b"OutputSize", float(pw), float(ph))
        u1f(b"XBRZ_MINC", minc)
        u1f(b"XBRZ_DIAG", diag)
        u1f(b"XBRZ_TOL", tol)
        u1f(b"XBRZ_STEEP", steep)
        u1f(b"XBRZ_DOM", dom)
        utex(b"Texture", 0, tex_orig if i == 0 else tex_pass[i - 1])
        if n == 5:
            if i == 2:
                utex(b"PassPrev2Texture", 1, tex_pass[0])
                u2f(b"PassPrev2TextureSize", ftw, fth)
                u2f(b"PassPrev2InputSize", fw, fh)
            elif i == 3:
                utex(b"PassPrev2Texture", 1, tex_pass[1])
                u2f(b"PassPrev2TextureSize", ftw, fth)
                utex(b"PassPrev3Texture", 2, tex_pass[0])
                u2f(b"PassPrev3TextureSize", ftw, fth)
                u2f(b"PassPrev3InputSize", fw, fh)
            elif i == 4:
                utex(b"PassPrev4Texture", 1, tex_pass[0])
                u2f(b"PassPrev4TextureSize", ftw, fth)
                u2f(b"PassPrev4InputSize", fw, fh)
        elif n == 4:
            if i == 2:
                utex(b"PassPrev2Texture", 1, tex_pass[0])
                u2f(b"PassPrev2TextureSize", ftw, fth)
                u2f(b"PassPrev2InputSize", fw, fh)
            elif i == 3:
                utex(b"PassPrev3Texture", 1, tex_pass[0])
                u2f(b"PassPrev3TextureSize", ftw, fth)
                u2f(b"PassPrev3InputSize", fw, fh)

    def render_pipeline_partial(
        self, progs: list[int | None], in_rgba, scale: int = 6,
        minc: float = 20.0, diag: float = 100.0, tol: float = 15.0, steep: float = 3.2, dom: float = 3.8,
        start_pass: int = 0, cached_passes=None, run_pass1: bool = True, return_passes: bool = False,
    ):
        """Render passes [start_pass .. n-1] (or n-2 if run_pass1=False) on a pooled POT-512 FBO set."""
        import numpy as np
        n = len(progs)
        if in_rgba is not None:
            h, w = in_rgba.shape[:2]
        elif cached_passes:
            sample = cached_passes[0] if isinstance(cached_passes, (list, tuple)) else next(iter(cached_passes.values()))
            h, w = sample.shape[:2]
        else:
            raise ValueError("in_rgba or cached_passes required to determine dimensions")
        ow, oh = w * scale, h * scale
        tw, th = self._pot_dim(w), self._pot_dim(h)
        ident = (ctypes.c_float * 16)(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)

        tex_orig, tex_pass, fbos = self._get_pot_targets(tw, th)
        self.gl.glPixelStorei(self.GL_UNPACK_ALIGNMENT, 1)
        if start_pass == 0:
            src_c = np.ascontiguousarray(in_rgba)
            self.gl.glBindTexture(self.GL_TEXTURE_2D, tex_orig)
            self.gl.glTexSubImage2D(
                self.GL_TEXTURE_2D, 0, 0, 0, w, h,
                self.GL_RGBA, self.GL_UNSIGNED_BYTE, ctypes.c_void_p(src_c.ctypes.data),
            )
        elif cached_passes is not None:
            for k in range(start_pass):
                arr = cached_passes[k] if isinstance(cached_passes, (list, tuple)) else cached_passes.get(k)
                if arr is not None:
                    arr_c = np.ascontiguousarray(arr)
                    self.gl.glBindTexture(self.GL_TEXTURE_2D, tex_pass[k])
                    self.gl.glTexSubImage2D(
                        self.GL_TEXTURE_2D, 0, 0, 0, w, h,
                        self.GL_RGBA, self.GL_UNSIGNED_BYTE, ctypes.c_void_p(arr_c.ctypes.data),
                    )

        out_fbo = 0
        if run_pass1:
            _, out_fbo = self._get_out_fbo(ow, oh)

        self._set_quad_uv(w / float(tw), h / float(th))
        self.gl.glBindBuffer(self.GL_ARRAY_BUFFER, self.vbo)
        self.gl.glEnableVertexAttribArray(0)
        self.gl.glVertexAttribPointer(0, 4, self.GL_FLOAT, self.GL_FALSE, 32, ctypes.c_void_p(0))
        self.gl.glEnableVertexAttribArray(1)
        self.gl.glVertexAttribPointer(1, 4, self.GL_FLOAT, self.GL_FALSE, 32, ctypes.c_void_p(16))

        pass_outputs: list = [None] * (n - 1)
        if cached_passes is not None:
            for k in range(min(start_pass, n - 1)):
                pass_outputs[k] = cached_passes[k] if isinstance(cached_passes, (list, tuple)) else cached_passes.get(k)

        end_pass = n if run_pass1 else n - 1
        for i in range(start_pass, end_pass):
            p = progs[i]
            if p is None:
                raise RuntimeError(f"Missing compiled program for pass {i}")
            if i == n - 1:
                pw, ph = ow, oh
                self.gl.glBindFramebuffer(self.GL_FRAMEBUFFER, out_fbo)
            else:
                pw, ph = w, h
                self.gl.glBindFramebuffer(self.GL_FRAMEBUFFER, fbos[i])
            self.gl.glViewport(0, 0, pw, ph)
            self._bind_pass_uniforms(
                p, i, n, w, h, pw, ph, tex_orig, tex_pass, ident,
                minc, diag, tol, steep, dom, tw=tw, th=th,
            )
            self.gl.glDrawArrays(self.GL_TRIANGLE_STRIP, 0, 4)
            if return_passes and i < n - 1:
                pbuf = np.empty((ph, pw, 4), dtype=np.uint8)
                self.gl.glPixelStorei(self.GL_PACK_ALIGNMENT, 1)
                self.gl.glReadPixels(0, 0, pw, ph, self.GL_RGBA, self.GL_UNSIGNED_BYTE, ctypes.c_void_p(pbuf.ctypes.data))
                pass_outputs[i] = pbuf

        rgb = None
        if run_pass1:
            out = np.empty((oh, ow, 4), dtype=np.uint8)
            self.gl.glBindFramebuffer(self.GL_FRAMEBUFFER, out_fbo)
            self.gl.glPixelStorei(self.GL_PACK_ALIGNMENT, 1)
            self.gl.glReadPixels(0, 0, ow, oh, self.GL_RGBA, self.GL_UNSIGNED_BYTE, ctypes.c_void_p(out.ctypes.data))
            rgb = out[:, :, :3]
        if return_passes:
            return rgb, pass_outputs
        return rgb

    def render_pipeline(
        self, progs: list[int], in_rgba, scale: int = 6,
        minc: float = 20.0, diag: float = 100.0, tol: float = 15.0, steep: float = 3.2, dom: float = 3.8,
        return_passes: bool = False,
    ):
        return self.render_pipeline_partial(
            progs, in_rgba, scale=scale, minc=minc, diag=diag, tol=tol, steep=steep, dom=dom,
            start_pass=0, cached_passes=None, run_pass1=True, return_passes=return_passes,
        )

    def render_pipeline_timed(
        self, progs: list[int], in_rgba, scale: int = 6,
        minc: float = 20.0, diag: float = 100.0, tol: float = 15.0, steep: float = 3.2, dom: float = 3.8,
        warmup: int = 2, iters: int = 7,
    ) -> tuple[list[float], float]:
        """Return (median_per_pass_ms, median_total_ms) using process_time() on pre-allocated exact (w,h) FBOs."""
        import statistics
        import time
        h, w, _ = in_rgba.shape
        ow, oh = w * scale, h * scale
        n = len(progs)
        ident = (ctypes.c_float * 16)(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)

        tex_orig = self._make_tex(w, h, ctypes.c_void_p(in_rgba.ctypes.data))
        tex_pass = (ctypes.c_uint * n)()
        fbos = (ctypes.c_uint * n)()
        self.gl.glGenFramebuffers(n, fbos)
        for i in range(n):
            pw, ph = (ow, oh) if i == n - 1 else (w, h)
            tex_pass[i] = self._make_tex(pw, ph, None).value
            self.gl.glBindFramebuffer(self.GL_FRAMEBUFFER, fbos[i])
            self.gl.glFramebufferTexture2D(self.GL_FRAMEBUFFER, self.GL_COLOR_ATTACHMENT0, self.GL_TEXTURE_2D, tex_pass[i], 0)

        self._set_quad_uv(1.0, 1.0)
        self.gl.glBindBuffer(self.GL_ARRAY_BUFFER, self.vbo)
        self.gl.glEnableVertexAttribArray(0)
        self.gl.glVertexAttribPointer(0, 4, self.GL_FLOAT, self.GL_FALSE, 32, ctypes.c_void_p(0))
        self.gl.glEnableVertexAttribArray(1)
        self.gl.glVertexAttribPointer(1, 4, self.GL_FLOAT, self.GL_FALSE, 32, ctypes.c_void_p(16))

        buf_1x = (ctypes.c_ubyte * (w * h * 4))()
        buf_6x = (ctypes.c_ubyte * (ow * oh * 4))()
        self.gl.glPixelStorei(self.GL_PACK_ALIGNMENT, 1)

        def _run(per_pass: bool):
            times = []
            if not per_pass:
                self.gl.glFinish()
                t_all0 = time.process_time()
            for i, p in enumerate(progs):
                pw, ph = (ow, oh) if i == n - 1 else (w, h)
                self.gl.glBindFramebuffer(self.GL_FRAMEBUFFER, fbos[i])
                self.gl.glViewport(0, 0, pw, ph)
                self._bind_pass_uniforms(p, i, n, w, h, pw, ph, tex_orig.value, tex_pass, ident, minc, diag, tol, steep, dom)
                if per_pass:
                    t0 = time.process_time()
                    self.gl.glDrawArrays(self.GL_TRIANGLE_STRIP, 0, 4)
                    self.gl.glReadPixels(0, 0, pw, ph, self.GL_RGBA, self.GL_UNSIGNED_BYTE, buf_6x if i == n - 1 else buf_1x)
                    times.append((time.process_time() - t0) * 1000.0)
                else:
                    self.gl.glDrawArrays(self.GL_TRIANGLE_STRIP, 0, 4)
            if not per_pass:
                self.gl.glReadPixels(0, 0, ow, oh, self.GL_RGBA, self.GL_UNSIGNED_BYTE, buf_6x)
                return (time.process_time() - t_all0) * 1000.0
            return times

        try:
            for _ in range(warmup):
                _run(False)
            pp_samples = [_run(True) for _ in range(iters)]
            tot_samples = [_run(False) for _ in range(iters)]
        finally:
            self.gl.glDeleteFramebuffers(n, fbos)
            self.gl.glDeleteTextures(n, tex_pass)
            self.gl.glDeleteTextures(1, ctypes.byref(tex_orig))

        med_pp = [statistics.median(s[i] for s in pp_samples) for i in range(n)]
        med_tot = statistics.median(tot_samples)
        return med_pp, med_tot

    def close(self) -> None:
        self._uloc_cache.clear()
        for tex_orig, tex_pass, fbos in self._pot_pool.values():
            f_arr = (ctypes.c_uint * len(fbos))(*fbos)
            t_arr = (ctypes.c_uint * len(tex_pass))(*tex_pass)
            self.gl.glDeleteFramebuffers(len(fbos), f_arr)
            self.gl.glDeleteTextures(len(tex_pass), t_arr)
            self.gl.glDeleteTextures(1, ctypes.byref(ctypes.c_uint(tex_orig)))
        self._pot_pool.clear()
        if self._out_fbo is not None:
            _, _, tex, fbo = self._out_fbo
            self.gl.glDeleteFramebuffers(1, ctypes.byref(ctypes.c_uint(fbo)))
            self.gl.glDeleteTextures(1, ctypes.byref(ctypes.c_uint(tex)))
            self._out_fbo = None
        self.gl.glDeleteBuffers(1, ctypes.byref(self.vbo))
        self.egl.eglMakeCurrent(self.dpy, None, None, None)
        self.egl.eglDestroyContext(self.dpy, self.ctx)
        self.egl.eglTerminate(self.dpy)


def _iter_balanced_calls(code: str, name_re: re.Pattern):
    """Yield (call_name, arg_str) for every call matching name_re with arbitrary nested parentheses."""
    for m in name_re.finditer(code):
        open_idx = m.end() - 1
        depth = 1
        i = open_idx + 1
        n = len(code)
        while i < n and depth > 0:
            ch = code[i]
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
            i += 1
        if depth == 0:
            yield m.group(1), code[open_idx + 1 : i - 1]


def _split_top_level_args(arg_str: str) -> list[str]:
    """Split a balanced argument list by top-level commas."""
    parts = []
    depth = 0
    start = 0
    for i, ch in enumerate(arg_str):
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        elif ch == "," and depth == 0:
            parts.append(arg_str[start:i].strip())
            start = i + 1
    parts.append(arg_str[start:].strip())
    return parts


def check_static_lint() -> None:
    bad_p = re.compile(r"\b(?:vec[234]|ivec[234]|bvec[234]|float|int|bool)\s+P\b")
    flag_call = re.compile(r"\b(FLAG)\s*\(")
    num_lit = re.compile(r"^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?[fFuU]?$")
    p0_call = re.compile(r"\b(p0(?:ActiveCut|CutNoWeak|DrawsLine|IsBlocked|IsTone|IsLine45))\s*\(")
    p0_allowed = re.compile(r"\b(?:w0|W0_RAW|W0_AT)\b")
    fn_macro_def = re.compile(r"^\s*#\s*define\s+([A-Za-z_][A-Za-z0-9_]*)\(")
    ubo_syms = ("XBRZ_TOL", "XBRZ_DOM", "XBRZ_STEEP", "XBRZ_MINC", "XBRZ_DIAG", "TOL_E", "DOM_E", "STEEP_E")
    fn_macros = set()
    inc_files = sorted(fn for fn in os.listdir(SRC_DIR) if fn.endswith(".inc"))
    for fn in inc_files:
        with open(os.path.join(SRC_DIR, fn), "r", encoding="utf-8") as f:
            for line in f:
                m = fn_macro_def.match(line)
                if m:
                    fn_macros.add(m.group(1))
    bad_ubo_arg = (
        re.compile(r"\b(?:" + "|".join(sorted(fn_macros)) + r")\s*\([^;\n]*\b(?:" + "|".join(ubo_syms) + r")\b")
        if fn_macros
        else None
    )
    for fn in inc_files:
        p = os.path.join(SRC_DIR, fn)
        with open(p, "r", encoding="utf-8") as f:
            for lineno, line in enumerate(f, 1):
                raw = re.sub(r"^//#plain ?", "", line)
                code = raw.split("//", 1)[0]
                if bad_p.search(code):
                    raise RuntimeError(f"Macro shadowing `P` variable/param in {fn}:{lineno}: {line.strip()}")
                if not code.lstrip().startswith("#"):
                    for _, arg_str in _iter_balanced_calls(code, flag_call):
                        args = _split_top_level_args(arg_str)
                        if len(args) >= 2 and num_lit.match(args[1]):
                            raise RuntimeError(f"Numeric FLAG literal in {fn}:{lineno}: {line.strip()}")
                    if fn.startswith("match"):
                        for _, arg_str in _iter_balanced_calls(code, p0_call):
                            if not p0_allowed.search(arg_str):
                                raise RuntimeError(
                                    f"pass0 schema helper p0* must receive w0/W0_RAW/W0_AT in {fn}:{lineno}: {line.strip()}"
                                )
                if bad_ubo_arg and not code.lstrip().startswith("#") and bad_ubo_arg.search(code):
                    raise RuntimeError(
                        f"UBO parameter macro passed to function-like macro in {fn}:{lineno} "
                        f"(breaks older RetroArch Vulkan glslang): {line.strip()}"
                    )


def check_single_source_sync() -> str:
    tmp = tempfile.mkdtemp(prefix="xbrz_verify_")
    out_sh = os.path.join(tmp, "shaders")
    out_mp = os.path.join(tmp, "multipass")
    subprocess.check_call([sys.executable, os.path.join(TOOLS_DIR, "build-shaders.py"), out_sh], stdout=subprocess.DEVNULL)
    for root, _, files in os.walk(out_sh):
        for fn in files:
            gen_p = os.path.join(root, fn)
            rel = os.path.relpath(gen_p, out_sh)
            repo_p = os.path.join(SHADERS_DIR, rel)
            if not os.path.isfile(repo_p):
                shutil.rmtree(tmp)
                raise RuntimeError(f"Missing generated shader in shaders/: {rel} (run tools/build-shaders.py)")
            with open(gen_p, "rb") as f1, open(repo_p, "rb") as f2:
                if f1.read() != f2.read():
                    shutil.rmtree(tmp)
                    raise RuntimeError(f"Out-of-sync generated shader: shaders/{rel} (run tools/build-shaders.py)")
    subprocess.check_call([sys.executable, os.path.join(TOOLS_DIR, "make-multipass.py"), out_mp], stdout=subprocess.DEVNULL)
    return tmp


def _slang_to_essl310(src: str) -> bytes:
    """Translate Vulkan-GLSL binding/push_constant decorators to plain ESSL 3.10 for Mesa validation."""
    src = re.sub(r"layout\s*\(\s*push_constant\s*\)\s*uniform\s+", "layout(std140) uniform ", src)
    src = re.sub(r"layout\s*\(\s*std140\s*,\s*set\s*=\s*\d+\s*,\s*binding\s*=\s*\d+\s*\)", "layout(std140)", src)
    src = re.sub(r"layout\s*\(\s*set\s*=\s*\d+\s*,\s*binding\s*=\s*\d+\s*\)\s*", "", src)
    return src.encode("utf-8")


def _load_spv_cache() -> dict[str, bool]:
    try:
        with open(SPV_CACHE_PATH, "r", encoding="utf-8") as f:
            data = json.load(f)
            if isinstance(data, dict):
                return data
    except Exception:
        pass
    return {}


def _save_spv_cache(cache: dict[str, bool]) -> None:
    try:
        os.makedirs(os.path.dirname(SPV_CACHE_PATH), exist_ok=True)
        # Cap cache size gently so it never grows unbounded
        if len(cache) > 512:
            keys = list(cache.keys())[-256:]
            cache = {k: cache[k] for k in keys}
        tmp = SPV_CACHE_PATH + f".{os.getpid()}.tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(cache, f)
        os.replace(tmp, SPV_CACHE_PATH)
    except Exception:
        pass


def check_slang_validator(slang_dir: str, gles: HeadlessGLES, use_cache: bool = True) -> tuple[int, int, int]:
    validator = shutil.which("glslangValidator")
    checked_spv = 0
    cached_spv = 0
    checked_es31 = 0
    spv_cache = _load_spv_cache() if (validator and use_cache) else {}
    spv_jobs: list[tuple[str, str, str, str]] = []  # (key, fn, ext, src)
    es31_jobs: list[tuple[str, int, str]] = []

    for fn in sorted(os.listdir(slang_dir)):
        if not fn.endswith(".slang"):
            continue
        with open(os.path.join(slang_dir, fn), "r", encoding="utf-8") as f:
            raw = f.read()
        clean_lines = [ln for ln in raw.splitlines() if not ln.startswith("#pragma parameter")]
        text = "\n".join(clean_lines)
        v_idx = text.index("#pragma stage vertex")
        f_idx = text.index("#pragma stage fragment")
        hdr = text[:v_idx]
        v_src = hdr + text[v_idx + len("#pragma stage vertex") : f_idx]
        f_src = hdr + text[f_idx + len("#pragma stage fragment") :]
        if validator:
            for ext, src in (("vert", v_src), ("frag", f_src)):
                h = hashlib.sha256(f"{validator}\0{ext}\0{src}".encode("utf-8")).hexdigest()[:24]
                if use_cache and spv_cache.get(h):
                    checked_spv += 1
                    cached_spv += 1
                else:
                    spv_jobs.append((h, fn, ext, src))
        es31_jobs.append((fn, gles.GL_VERTEX_SHADER, v_src))
        es31_jobs.append((fn, gles.GL_FRAGMENT_SHADER, f_src))

    if validator and spv_jobs:
        with tempfile.TemporaryDirectory(prefix="xbrz_slang_") as td:
            def _run_one(job: tuple[str, str, str, str]) -> str:
                h, fn, ext, src = job
                sp = os.path.join(td, f"{fn}.{ext}")
                spv = sp + ".spv"
                with open(sp, "w", encoding="utf-8") as out:
                    out.write(src)
                subprocess.check_call([validator, "-V", "-S", ext, sp, "-o", spv], stdout=subprocess.DEVNULL)
                return h

            n_w = min(4, max(1, os.cpu_count() or 2), len(spv_jobs))
            with concurrent.futures.ThreadPoolExecutor(max_workers=n_w) as ex:
                for h in ex.map(_run_one, spv_jobs):
                    spv_cache[h] = True
                    checked_spv += 1
        if use_cache:
            _save_spv_cache(spv_cache)

    for fn, stype, src in es31_jobs:
        sh = gles.gl.glCreateShader(stype)
        ptr = ctypes.c_char_p(_slang_to_essl310(src))
        gles.gl.glShaderSource(sh, 1, ctypes.byref(ptr), None)
        gles.gl.glCompileShader(sh)
        ok = ctypes.c_int(0)
        gles.gl.glGetShaderiv(sh, gles.GL_COMPILE_STATUS, ctypes.byref(ok))
        if not ok.value:
            buf = ctypes.create_string_buffer(4096)
            gles.gl.glGetShaderInfoLog(sh, 4096, None, buf)
            gles.gl.glDeleteShader(sh)
            raise RuntimeError(f"Slang ESSL 3.10 compile error in {fn}:\n{buf.value.decode('utf-8', 'replace')}")
        gles.gl.glDeleteShader(sh)
        checked_es31 += 1
    return checked_spv, checked_es31, cached_spv


def run_smoke_tests(
    gles: HeadlessGLES, crisp_glsl: str, mp_glsl: str,
    progs300: list[int] | None = None,
    progs100: list[int] | None = None,
    fast: bool = False,
) -> None:
    """Fast runtime smoke test on 2 representative scenes: ES 1.00/3.00 parity, Full D4, and Plain 4-pass."""
    import numpy as np
    from PIL import Image

    preferred = [
        os.path.join(DOCS_IMG_DIR, "gs_village-original.png"),
        os.path.join(DOCS_IMG_DIR, "dbz_title-original.png"),
    ]
    scenes = [p for p in preferred if os.path.isfile(p)]
    if len(scenes) < 2:
        scenes = sorted(glob.glob(os.path.join(DOCS_IMG_DIR, "*-original.png")))[:2]
    if not scenes:
        raise RuntimeError(f"No *-original.png scenes found in {DOCS_IMG_DIR} for --smoke")

    own300 = progs300 is None
    own100 = (not fast) and (progs100 is None)
    if own300:
        progs300 = [gles.compile_program(os.path.join(crisp_glsl, f"xbrz-crisp-{p}.glsl"), "#version 300 es", True) for p in ("point", "pass0", "resolve", "match", "pass1")]
    if own100:
        progs100 = [gles.compile_program(os.path.join(crisp_glsl, f"xbrz-crisp-{p}.glsl"), "#version 100", True) for p in ("point", "pass0", "resolve", "match", "pass1")]
    progs_mp = [gles.compile_program(os.path.join(mp_glsl, f"xbrz-freescale-{p}.glsl"), "#version 300 es", False) for p in ("point", "pass0", "resolve", "pass1")]
    try:
        max_es = 0
        max_d4 = 0
        for sp in scenes:
            sid = os.path.basename(sp).replace("-original.png", "")
            rgba = np.ascontiguousarray(np.array(Image.open(sp).convert("RGBA"), dtype=np.uint8))
            out300 = gles.render_pipeline(progs300, rgba, scale=6)
            if not fast:
                assert progs100 is not None
                out100 = gles.render_pipeline(progs100, rgba, scale=6)
                es_diff = int(np.max(np.abs(out300.astype(np.int16) - out100.astype(np.int16))))
                max_es = max(max_es, es_diff)
                if es_diff > 1:
                    raise RuntimeError(f"Smoke ES 1.00 vs ES 3.00 mismatch on {sid}: max_abs={es_diff}")

            for name, fn, inv in (
                ("rot90",  lambda a: np.ascontiguousarray(np.rot90(a, 1)), lambda a: np.rot90(a, 3)),
                ("rot180", lambda a: np.ascontiguousarray(np.rot90(a, 2)), lambda a: np.rot90(a, 2)),
                ("rot270", lambda a: np.ascontiguousarray(np.rot90(a, 3)), lambda a: np.rot90(a, 1)),
                ("flipH",  lambda a: np.ascontiguousarray(np.fliplr(a)),   lambda a: np.fliplr(a)),
            ):
                got = inv(gles.render_pipeline(progs300, fn(rgba), scale=6))
                d = int(np.max(np.abs(got.astype(np.int16) - out300.astype(np.int16))))
                max_d4 = max(max_d4, d)
                if d > 1:
                    raise RuntimeError(f"Smoke D4 {name} failure on {sid}: max_abs={d}")

            out_mp = gles.render_pipeline(progs_mp, rgba, scale=6)
            if out_mp.shape != out300.shape or int(out_mp.max()) == 0:
                raise RuntimeError(f"Smoke Plain 4-pass produced invalid/empty output on {sid}")

        es_note = "ES100 compile-only (--fast)" if fast else f"ES100/300 max_abs={max_es}"
        print(f"[verify] Runtime smoke OK ({len(scenes)} scenes: {es_note}, D4 0/0/0/0 max_abs={max_d4}, Plain 4-pass OK)")
    finally:
        for p in progs_mp:
            gles.delete_program(p)
        if own300 and progs300:
            for p in progs300:
                gles.delete_program(p)
        if own100 and progs100:
            for p in progs100:
                gles.delete_program(p)


def main() -> None:
    os.environ.setdefault("GALLIVM_PERF", "nopt")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--diff", action="store_true", help="Compare 12 GBA scenes against docs/img/*-crisp20.png")
    ap.add_argument("--save-baseline", metavar="DIR", help="Render 12 GBA scenes at 6x into DIR")
    ap.add_argument("--diff-baseline", metavar="DIR", help="Compare 12 GBA scenes at 6x against DIR")
    ap.add_argument("--smoke", action="store_true", help="Run fast runtime smoke checks (ES 1.00/3.00 parity, Full D4, Plain 4-pass on 2 scenes)")
    ap.add_argument("--fast", action="store_true", help="In --smoke, skip ES 1.00 runtime render (ES 1.00 still compiled)")
    ap.add_argument("--no-cache", action="store_true", help="Bypass SPIR-V validation receipt cache")
    ap.add_argument("--require-spirv", action="store_true", help="Fail if glslangValidator is not installed (no silent SPIR-V skip)")
    args = ap.parse_args()

    check_static_lint()
    print("[verify] Static lint OK (zero macro shadowing)")

    tmp = check_single_source_sync()
    try:
        print("[verify] Single-source sync & make-multipass OK")
        crisp_glsl = os.path.join(SHADERS_DIR, "shaders_glsl", "xbrz", "shaders", "xbrz-crisp")
        crisp_slang = os.path.join(SHADERS_DIR, "shaders_slang", "edge-smoothing", "xbrz", "shaders", "xbrz-crisp")
        mp_glsl = os.path.join(tmp, "multipass", "glsl-shaders", "xbrz", "shaders", "xbrz-freescale-multipass")
        mp_slang = os.path.join(tmp, "multipass", "slang-shaders", "edge-smoothing", "xbrz", "shaders", "xbrz-freescale-multipass")

        gles = HeadlessGLES()
        kept_300: list[int] = []
        kept_100: list[int] = []
        need_300 = bool(args.smoke or args.save_baseline or args.diff or args.diff_baseline)
        need_100 = bool(args.smoke and not args.fast)
        try:
            for hdr, puni in (("#version 100", True), ("#version 100", False), ("#version 300 es", True), ("#version 310 es", True)):
                for p in ("point", "pass0", "resolve", "match", "pass1"):
                    prog = gles.compile_program(os.path.join(crisp_glsl, f"xbrz-crisp-{p}.glsl"), hdr, puni)
                    if need_300 and hdr == "#version 300 es" and puni:
                        kept_300.append(prog)
                    elif need_100 and hdr == "#version 100" and puni:
                        kept_100.append(prog)
                    else:
                        gles.delete_program(prog)
                for p in ("point", "pass0", "resolve", "pass1"):
                    prog = gles.compile_program(os.path.join(mp_glsl, f"xbrz-freescale-{p}.glsl"), hdr, puni)
                    gles.delete_program(prog)
            print("[verify] GLSL compilation OK (#version 100 default/uniform + #version 300 es + #version 310 es, 5-pass Crisp & 4-pass Multipass)")

            use_cache = not args.no_cache
            n_spv1, n_es1, c_spv1 = check_slang_validator(crisp_slang, gles, use_cache=use_cache)
            n_spv2, n_es2, c_spv2 = check_slang_validator(mp_slang, gles, use_cache=use_cache)
            print(f"[verify] Slang ESSL 3.10 validation OK ({n_es1 + n_es2} stages across Crisp & Multipass)")
            if n_spv1 + n_spv2:
                c_tot = c_spv1 + c_spv2
                c_note = f", {c_tot} cached" if c_tot else ""
                print(f"[verify] Vulkan SPIR-V validation OK ({n_spv1 + n_spv2} stages via glslangValidator{c_note})")
            elif args.require_spirv:
                sys.exit("[verify] ERROR: --require-spirv set, but glslangValidator is not installed!")

            if args.smoke:
                run_smoke_tests(
                    gles, crisp_glsl, mp_glsl,
                    progs300=kept_300 or None,
                    progs100=kept_100 or None,
                    fast=args.fast,
                )

            if args.save_baseline or args.diff or args.diff_baseline:
                import numpy as np
                from PIL import Image

                progs = kept_300
                scenes = sorted(glob.glob(os.path.join(DOCS_IMG_DIR, "*-original.png")))
                if args.save_baseline:
                    os.makedirs(args.save_baseline, exist_ok=True)
                total_changed = 0
                compared = 0
                for sp in scenes:
                    sid = os.path.basename(sp).replace("-original.png", "")
                    inp = np.ascontiguousarray(np.array(Image.open(sp).convert("RGBA"), dtype=np.uint8))
                    rgb = gles.render_pipeline(progs, inp, scale=6, minc=20.0, diag=100.0, tol=15.0, steep=3.2, dom=3.8)
                    if args.save_baseline:
                        Image.fromarray(rgb, "RGB").save(os.path.join(args.save_baseline, f"{sid}.png"))
                    ref_path = None
                    if args.diff_baseline:
                        ref_path = os.path.join(args.diff_baseline, f"{sid}.png")
                    elif args.diff:
                        ref_path = os.path.join(DOCS_IMG_DIR, f"{sid}-crisp20.png")
                    if ref_path and os.path.isfile(ref_path):
                        compared += 1
                        ref = np.array(Image.open(ref_path).convert("RGB"), dtype=np.uint8)
                        diff = np.max(np.abs(rgb.astype(np.int16) - ref.astype(np.int16)), axis=2)
                        tol_lsb = 0 if args.diff_baseline else 1
                        ch = int(np.sum(diff > tol_lsb))
                        total_changed += ch
                        pct = ch / (rgb.shape[0] * rgb.shape[1]) * 100.0
                        print(f"  {sid:16s}: changed={ch:6d} px ({pct:6.3f}%), max_delta={int(np.max(diff)):3d}")
                if args.save_baseline:
                    print(f"[verify] Saved {len(scenes)} baseline 6x PNGs to {args.save_baseline}")
                if (args.diff or args.diff_baseline) and compared == 0:
                    print("[verify] No local reference PNGs found (run `python3 tools/render-docs.py` or `--save-baseline DIR` first).")
                if args.diff_baseline and total_changed > 0:
                    sys.exit(f"[verify] Baseline diff detected {total_changed} changed pixels!")
        finally:
            for prog in kept_300 + kept_100:
                gles.delete_program(prog)
            gles.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
