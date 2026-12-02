#!/usr/bin/env python3
"""Build a self-contained offline Studio v5 HTML comparator (Desktop + Mobile).

Key v5 optimizations (100% pixel-exact 6x lossless fidelity):
  - `new` layer encoded as bounding-box cropped RGBA lossless WebP patch over 6x
    nearest-neighbor `orig` whenever smaller than full RGB WebP (~27% smaller `new`).
  - All sparse diff layers (`newPatch`, `oldPatch`, `xbrzPatch`, `nextPatch`) cropped
    to their tight bounding box `[x, y, w, h, blob]` to save bytes and browser RAM.
  - Pure printable-ASCII Base85 (`w85:...`, RFC 1924 with `<` -> `'`) cuts binary
    encoding overhead from +33.3% (Base64) to +25.0% with zero JSON escaping.
  - JSON data emitted inside `<script type="application/json">` for fast C++ JSON.parse
    and instant `node --check` verification.
  - Declarative `tools/studio/scenes.json` + optional `--spots-file` overlay for
    zero-friction round updates without editing Python.

Usage examples (run from repo root):
  # Compare current working-tree shaders against git HEAD (default):
  python3 tools/studio/build_studio.py --out build/xbrz_crisp_studio.html

  # Build a diff-only comparator against a git tag with round-specific spots:
  python3 tools/studio/build_studio.py --baseline-ref 4.3 --preset desktop \\
      --baseline-label 4.3 --cand-label r18 --out build/v43_r18_desktop.html
"""
import argparse
import base64
from concurrent.futures import ThreadPoolExecutor
import glob
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

os.environ.setdefault("LP_NATIVE_VECTOR_WIDTH", "128")
os.environ.setdefault("GALLIVM_PERF", "nopt")

STUDIO_DIR = Path(__file__).resolve().parent
REPO_ROOT = STUDIO_DIR.parents[1]
TOOLS_DIR = REPO_ROOT / "tools"
TEMPLATE_PATH = STUDIO_DIR / "studio_template.html"
CSS_PATH = STUDIO_DIR / "studio.css"
JS_PATH = STUDIO_DIR / "studio_app.js"
DEFAULT_SCENES_PATH = STUDIO_DIR / "scenes.json"
DEFAULT_SUITE_DIR = Path(os.environ.get("XBRZ_SUITE_DIR", str(Path.home() / ".cache" / "xbrz-crisp" / "suite50")))
DEFAULT_XBRZ_CACHE_DIR = Path(os.environ.get("XBRZ_PLAIN_CACHE_DIR", str(Path.home() / ".cache" / "xbrz-crisp" / "xbrz19")))

sys.path.insert(0, str(TOOLS_DIR))
import numpy as np
from PIL import Image
import lab
from verify import HeadlessGLES

SHADER_REL_PATHS = [
    "shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-point.glsl",
    "shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-pass0.glsl",
    "shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-resolve.glsl",
    "shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-match.glsl",
    "shaders/shaders_glsl/xbrz/shaders/xbrz-crisp/xbrz-crisp-pass1.glsl",
]

CSS_PLACEHOLDER = "/*__STUDIO_CSS__*/"
JS_PLACEHOLDER = "/*__STUDIO_JS__*/"
DATA_PLACEHOLDER = "/*__STUDIO_DATA__*/"
META_PLACEHOLDER = "/*__STUDIO_META__*/"

# Safe 85-char printable ASCII alphabet (RFC 1924 with '<' mapped to "'"):
# zero '"', '\\', '<', spaces, newlines, or control chars — safe unescaped in JSON & <script>.
B85_SAFE = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz!#$%&()*+-;'=>?@^_`{|}~"
_B85_ALPH_ARR = np.frombuffer(B85_SAFE, dtype=np.uint8)


def b85_encode_fast(data: bytes) -> str:
    n = len(data)
    if n == 0:
        return ""
    rem = n & 3
    pad = (4 - rem) & 3
    buf = data + (b"\x00" * pad) if pad else data
    words = np.frombuffer(buf, dtype=">u4").astype(np.uint64)
    d4 = words % 85
    words //= 85
    d3 = words % 85
    words //= 85
    d2 = words % 85
    words //= 85
    d1 = words % 85
    words //= 85
    d0 = words
    digits = np.empty((len(words), 5), dtype=np.uint8)
    digits[:, 0] = _B85_ALPH_ARR[d0]
    digits[:, 1] = _B85_ALPH_ARR[d1]
    digits[:, 2] = _B85_ALPH_ARR[d2]
    digits[:, 3] = _B85_ALPH_ARR[d3]
    digits[:, 4] = _B85_ALPH_ARR[d4]
    raw = digits.tobytes()
    if pad:
        raw = raw[:-pad]
    return raw.decode("ascii")


def wrap_webp_blob(raw: bytes, encoding: str) -> str:
    if encoding == "b64":
        return "data:image/webp;base64," + base64.b64encode(raw).decode("ascii")
    return "w85:" + b85_encode_fast(raw)


def load_scene_catalog(scenes_path: Path, spots_path: Path | None = None) -> list[dict]:
    items = json.loads(scenes_path.read_text(encoding="utf-8"))
    if not isinstance(items, list):
        raise ValueError(f"Expected JSON array in {scenes_path}")
    # Normalize defaults
    norm: list[dict] = []
    for raw in items:
        it = dict(raw)
        it.setdefault("box", None)
        it.setdefault("autoSpots", [])
        it.setdefault("priority", False)
        it.setdefault("badge", "")
        it.setdefault("note", "")
        norm.append(it)

    if spots_path is not None:
        overlay = json.loads(spots_path.read_text(encoding="utf-8"))
        by_id = {it["id"]: it for it in norm}
        by_sid = {it["sceneId"]: it for it in norm}
        if isinstance(overlay, dict):
            for key, val in overlay.items():
                target = by_id.get(key) or by_sid.get(key)
                if target is None:
                    if isinstance(val, dict) and "sceneId" in val:
                        it = dict(val)
                        it.setdefault("id", key)
                        it.setdefault("cat", "other")
                        it.setdefault("title", key)
                        it.setdefault("badge", "")
                        it.setdefault("note", "")
                        it.setdefault("box", None)
                        it.setdefault("autoSpots", [])
                        it.setdefault("priority", False)
                        norm.append(it)
                        by_id[it["id"]] = it
                        by_sid[it["sceneId"]] = it
                    continue
                if isinstance(val, list):
                    target["autoSpots"] = val
                elif isinstance(val, dict):
                    for fld in ("autoSpots", "note", "title", "badge", "priority", "cat", "box"):
                        if fld in val:
                            target[fld] = val[fld]
        elif isinstance(overlay, list):
            for entry in overlay:
                if not isinstance(entry, dict):
                    continue
                target = by_id.get(entry.get("id", "")) or by_sid.get(entry.get("sceneId", ""))
                if target is not None:
                    target.update(entry)
                else:
                    it = dict(entry)
                    it.setdefault("box", None)
                    it.setdefault("autoSpots", [])
                    it.setdefault("priority", False)
                    norm.append(it)
    return norm


def resolve_extra_dir(extra_dir: str | None, no_extra: bool = False) -> str | None:
    if no_extra:
        return None
    if extra_dir:
        return extra_dir
    if DEFAULT_SUITE_DIR.is_dir():
        return str(DEFAULT_SUITE_DIR)
    return None


def discover_scenes(extra_dir: str | None) -> dict[str, Path]:
    scenes: dict[str, Path] = {}
    for p in sorted(glob.glob(str(REPO_ROOT / "docs/img/*-original.png"))):
        name = "docs_" + Path(p).name.replace("-original.png", "")
        scenes[name] = Path(p)
    for p in sorted(glob.glob(str(REPO_ROOT / "tools/assets/micro/*-original.png"))):
        name = "micro_" + Path(p).name.replace("-original.png", "")
        scenes[name] = Path(p)
    if extra_dir:
        for p in sorted(glob.glob(str(Path(extra_dir) / "*.png"))):
            name = "s50_" + Path(p).stem
            scenes[name] = Path(p)
    return scenes


def shader_sources_hash(sources: list[str], salt: str = "crisp20") -> str:
    h = hashlib.sha256(salt.encode("utf-8"))
    for s in sources:
        h.update(b"\0")
        h.update(s.encode("utf-8"))
    return h.hexdigest()[:12]


def get_plain_sources_and_hash() -> tuple[list[str], str]:
    """Generate stripped plain 4-pass xBRZ 1.9 GLSL shaders and hash ONLY their stripped output.

    Because //#crisp{...//#crisp} blocks are stripped before hashing, Crisp rule edits NEVER
    invalidate cached xBRZ 1.9 renders in ~/.cache/xbrz-crisp/xbrz19/.
    """
    with tempfile.TemporaryDirectory(prefix="xbrz_mp_") as td:
        mp_dir = Path(td) / "mp"
        subprocess.check_call([sys.executable, str(TOOLS_DIR / "make-multipass.py"), str(mp_dir)], stdout=subprocess.DEVNULL)
        mp_glsl = mp_dir / "glsl-shaders" / "xbrz" / "shaders" / "xbrz-freescale-multipass"
        srcs = [(mp_glsl / f"xbrz-freescale-{p}.glsl").read_text(encoding="utf-8") for p in ("point", "pass0", "resolve", "pass1")]
    return srcs, "plain_" + shader_sources_hash(srcs, "xbrz19_v3")


def encode_webp_bytes(
    arr: np.ndarray, mode: str, webp_cache_dir: Path | None, quality: int, method: int
) -> bytes:
    arr_c = np.ascontiguousarray(arr)
    blob_path: Path | None = None
    if webp_cache_dir is not None:
        h = hashlib.blake2b(memoryview(arr_c), digest_size=8).hexdigest()
        h1, w1 = arr_c.shape[:2]
        blob_path = webp_cache_dir / f"{mode.lower()}_q{quality}m{method}_{h1}x{w1}_{h}.webp"
        if blob_path.is_file():
            return blob_path.read_bytes()
    buf = io.BytesIO()
    Image.fromarray(arr_c, mode).save(buf, format="WEBP", lossless=True, quality=quality, method=method)
    raw = buf.getvalue()
    if blob_path is not None:
        webp_cache_dir.mkdir(parents=True, exist_ok=True)
        tmp = blob_path.with_name(f".{blob_path.name}.{os.getpid()}.tmp")
        tmp.write_bytes(raw)
        tmp.replace(blob_path)
    return raw


def render_crisp(gles: HeadlessGLES, progs, rgba: np.ndarray) -> np.ndarray:
    return gles.render_pipeline(progs, np.ascontiguousarray(rgba), scale=6, minc=20.0, diag=100.0, tol=15.0, steep=3.2, dom=3.8)


def render_xbrz(gles: HeadlessGLES, progs, rgba: np.ndarray) -> np.ndarray:
    return gles.render_pipeline(progs, np.ascontiguousarray(rgba), scale=6, minc=0.0, diag=0.0, tol=30.0, steep=2.4, dom=3.6)


def _render_batch_worker(payload_args: tuple) -> dict[tuple[str, str], np.ndarray | None]:
    """Compile only needed GLSL stages (deduplicated across shader groups) and render assigned jobs."""
    shader_groups, jobs, lp_threads = payload_args
    os.environ["LP_NATIVE_VECTOR_WIDTH"] = "128"
    os.environ.setdefault("GALLIVM_PERF", "nopt")
    if lp_threads is not None:
        os.environ["LP_NUM_THREADS"] = str(lp_threads)
    gles = HeadlessGLES()
    prog_by_src: dict[tuple[str, bool], int] = {}
    group_progs: dict[str, list[int]] = {}
    rgba_cache: dict[str, np.ndarray] = {}
    results: dict[tuple[str, str], np.ndarray | None] = {}
    try:
        with tempfile.TemporaryDirectory(prefix="xbrz_w_") as td:
            td_p = Path(td)
            needed_groups = sorted({gkey for (gkey, _, _, _, _) in jobs})
            for gkey in needed_groups:
                srcs, param_uniform, _ = shader_groups[gkey]
                progs = []
                for idx, src in enumerate(srcs):
                    s_hash = hashlib.sha256(src.encode("utf-8")).hexdigest()[:12]
                    pkey = (s_hash, param_uniform)
                    if pkey not in prog_by_src:
                        sp = td_p / f"{s_hash}_{int(param_uniform)}_{idx}.glsl"
                        sp.write_text(src, encoding="utf-8")
                        prog_by_src[pkey] = gles.compile_program(str(sp), "#version 300 es", param_uniform)
                    progs.append(prog_by_src[pkey])
                group_progs[gkey] = progs

            for gkey, hash_key, scene_id, scene_path, dest_dir_str in jobs:
                if scene_path not in rgba_cache:
                    rgba_cache[scene_path] = np.ascontiguousarray(
                        np.array(Image.open(scene_path).convert("RGBA"), dtype=np.uint8)
                    )
                rgba = rgba_cache[scene_path]
                _, _, mode = shader_groups[gkey]
                if mode == "xbrz":
                    rgb = render_xbrz(gles, group_progs[gkey], rgba)
                else:
                    rgb = render_crisp(gles, group_progs[gkey], rgba)
                if dest_dir_str:
                    cp = Path(dest_dir_str) / f"{scene_id}.png"
                    cp.parent.mkdir(parents=True, exist_ok=True)
                    tmp_cp = cp.with_name(f".{scene_id}.{os.getpid()}.tmp.png")
                    Image.fromarray(rgb, "RGB").save(tmp_cp, compress_level=1)
                    tmp_cp.replace(cp)
                    results[(hash_key, scene_id)] = None
                else:
                    results[(hash_key, scene_id)] = rgb
    finally:
        for p in prog_by_src.values():
            gles.delete_program(p)
        gles.close()
    return results


def validate_html_scripts(html_text: str) -> None:
    """Validate JSON script blocks via json.loads and JS script blocks via node --check."""
    scripts = re.findall(r"<script([^>]*)>(.*?)</script>", html_text, flags=re.S | re.I)
    js_blocks: list[str] = []
    for attrs, body in scripts:
        if re.search(r'type\s*=\s*["\']application/json["\']', attrs, flags=re.I):
            json.loads(body)
        else:
            js_blocks.append(body)
    if js_blocks and shutil.which("node"):
        with tempfile.TemporaryDirectory() as td:
            for idx, body in enumerate(js_blocks):
                js_path = Path(td) / f"script_{idx}.js"
                js_path.write_text(body, encoding="utf-8")
                subprocess.run(["node", "--check", str(js_path)], check=True)


def _safe_json_for_script(obj) -> str:
    """Compact JSON safe to embed inside <script type='application/json'>."""
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=False).replace("</", "<\\/")


def assemble_html(
    template_path: Path, payload: list[dict], meta: dict, out_path: Path, budget_kb: int | None = None
) -> tuple[str, list[dict]]:
    tpl = template_path.read_text(encoding="utf-8")
    if CSS_PLACEHOLDER in tpl:
        tpl = tpl.replace(CSS_PLACEHOLDER, CSS_PATH.read_text(encoding="utf-8"), 1)
    if JS_PLACEHOLDER in tpl:
        tpl = tpl.replace(JS_PLACEHOLDER, JS_PATH.read_text(encoding="utf-8"), 1)
    if DATA_PLACEHOLDER not in tpl:
        raise RuntimeError(f"Placeholder {DATA_PLACEHOLDER!r} not found in template")
    meta_json = _safe_json_for_script(meta)
    tpl_with_meta = tpl.replace(META_PLACEHOLDER, meta_json, 1) if META_PLACEHOLDER in tpl else tpl
    base_bytes = len(tpl_with_meta.replace(DATA_PLACEHOLDER, "[\n\n]", 1).encode("utf-8"))

    # Serialize each item ONCE for O(N) budget trimming instead of re-serializing on every drop
    entries = []
    for it in payload:
        clean = {k: v for k, v in it.items() if not k.startswith("_")}
        js = _safe_json_for_script(clean)
        entries.append((it, js, len(js.encode("utf-8"))))

    total_bytes = base_bytes + sum(e[2] for e in entries) + max(0, len(entries) - 1) * 2
    if budget_kb and budget_kb > 0:
        limit = budget_kb * 1024

        def drop_rank(entry: tuple[dict, str, int]) -> tuple[int, int, int]:
            it = entry[0]
            if it["id"].startswith("auto_"):
                tier = 0
            elif it["id"].endswith("_full"):
                tier = 1
            elif it.get("_priority"):
                tier = 4
            elif it["cat"] != "gs":
                tier = 2
            else:
                tier = 3
            return (tier, it["dpx"], -it["w1"] * it["h1"])

        while total_bytes > limit and len(entries) > 1:
            victim = min(entries, key=drop_rank)
            entries.remove(victim)
            total_bytes -= victim[2] + 2
            print(f"  [budget] dropped {victim[0]['id']:18s} (diff={victim[0]['dpx']} px) to fit <= {budget_kb} KB")

    data_json = "[\n" + ",\n".join(e[1] for e in entries) + "\n]"
    html = tpl_with_meta.replace(DATA_PLACEHOLDER, data_json, 1)
    validate_html_scripts(html)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(html, encoding="utf-8")
    return html, [e[0] for e in entries]


def _build_bbox_patch(
    arr: np.ndarray, mask: np.ndarray, webp_cache_dir: Path | None, quality: int, method: int
) -> tuple[int, int, int, int, bytes] | None:
    ys, xs = np.where(mask)
    if len(ys) == 0:
        return None
    y0, y1 = int(ys.min()), int(ys.max()) + 1
    x0, x1 = int(xs.min()), int(xs.max()) + 1
    sub_m = mask[y0:y1, x0:x1]
    patch = np.zeros((y1 - y0, x1 - x0, 4), dtype=np.uint8)
    patch[sub_m, :3] = arr[y0:y1, x0:x1][sub_m]
    patch[sub_m, 3] = 255
    raw = encode_webp_bytes(patch, "RGBA", webp_cache_dir, quality, method)
    return (x0, y0, x1 - x0, y1 - y0, raw)


def _encode_layer_opt(
    arr: np.ndarray,
    mask: np.ndarray,
    target_key: str,
    patch_key: str,
    webp_cache_dir: Path | None,
    quality: int,
    method: int,
    encoding: str,
    always_check_ratio: float = 0.12,
) -> tuple[str, object, int] | None:
    """Pick the strictly smallest 100% lossless representation (bbox RGBA patch vs full RGB WebP)."""
    n_diff = int(mask.sum())
    if n_diff == 0:
        return None
    area = arr.shape[0] * arr.shape[1]
    diff_ratio = n_diff / float(area)
    if diff_ratio >= 0.50:
        raw = encode_webp_bytes(arr, "RGB", webp_cache_dir, quality, method)
        return (target_key, wrap_webp_blob(raw, encoding), len(raw))

    bb = _build_bbox_patch(arr, mask, webp_cache_dir, quality, method)
    assert bb is not None
    x0, y0, pw, ph, patch_raw = bb
    if diff_ratio < always_check_ratio:
        return (patch_key, [x0, y0, pw, ph, wrap_webp_blob(patch_raw, encoding)], len(patch_raw))

    full_raw = encode_webp_bytes(arr, "RGB", webp_cache_dir, quality, method)
    if len(patch_raw) + 20 < len(full_raw):
        return (patch_key, [x0, y0, pw, ph, wrap_webp_blob(patch_raw, encoding)], len(patch_raw))
    return (target_key, wrap_webp_blob(full_raw, encoding), len(full_raw))


def _encode_item_payload(spec: dict) -> dict:
    orig_crop = spec["orig_crop"]
    oc = spec["oc"]
    nc = spec["nc"]
    xc = spec["xc"]
    nxc = spec["nxc"]
    new_orig_mask = spec["new_orig_mask"]
    diff_mask = spec["diff_mask"]
    xbrz_mask = spec["xbrz_mask"]
    next_mask = spec["next_mask"]
    wdir = spec["webp_cache_dir"]
    wq = spec["webp_q"]
    wm = spec["webp_m"]
    enc = spec["encoding"]

    item_obj = dict(spec["meta"])
    orig_raw = encode_webp_bytes(orig_crop, "RGB", wdir, wq, wm)
    item_obj["orig"] = wrap_webp_blob(orig_raw, enc)
    raw_stats = {"orig": len(orig_raw)}

    # `new` over 6x nearest-neighbor `orig` (huge ~27% lossless win on crisp scenes!)
    res_new = _encode_layer_opt(nc, new_orig_mask, "new", "newPatch", wdir, wq, wm, enc, always_check_ratio=0.10)
    if res_new is not None:
        item_obj[res_new[0]] = res_new[1]
        raw_stats[res_new[0]] = res_new[2]

    for arr, mask, tk, pk in (
        (oc, diff_mask, "old", "oldPatch"),
        (xc, xbrz_mask, "xbrz", "xbrzPatch"),
    ):
        res = _encode_layer_opt(arr, mask, tk, pk, wdir, wq, wm, enc, always_check_ratio=0.18)
        if res is not None:
            item_obj[res[0]] = res[1]
            raw_stats[res[0]] = res[2]

    if nxc is not None and next_mask is not None:
        res = _encode_layer_opt(nxc, next_mask, "next", "nextPatch", wdir, wq, wm, enc, always_check_ratio=0.18)
        if res is not None:
            item_obj[res[0]] = res[1]
            raw_stats[res[0]] = res[2]

    item_obj["_rawBytes"] = raw_stats
    return item_obj


def main() -> None:
    t_start = time.perf_counter()
    ap = argparse.ArgumentParser(description="Build offline Studio v5 HTML comparator.")
    ap.add_argument("--baseline-ref", default="HEAD", help="Git ref for 'Antes' baseline shaders (default: HEAD)")
    ap.add_argument("--baseline-dir", default=None, help="Optional directory of cached 6x baseline PNGs (<sceneId>.png)")
    ap.add_argument("--baseline-label", default=None, help="Short label for baseline layer (default: baseline-ref or 'Antes')")
    ap.add_argument("--cand-label", default="Novo", help="Short label for candidate layer (default: 'Novo')")
    ap.add_argument("--cand2-shaders-root", default=None, help="Optional second candidate repo/proto root containing shaders/shaders_glsl/...")
    ap.add_argument("--cand2-dir", default=None, help="Optional directory of cached 6x PNGs for second candidate (<sceneId>.png)")
    ap.add_argument("--cand2-label", default=None, help="Short label for optional second candidate layer (e.g. '4.3')")
    ap.add_argument("--title", default=None, help="Custom page & header title")
    ap.add_argument("--scenes-file", default=str(DEFAULT_SCENES_PATH), help="Declarative JSON catalog of curated scenes (default: tools/studio/scenes.json)")
    ap.add_argument("--spots-file", default=None, help="Optional JSON overlay for round-specific autoSpots / notes")
    ap.add_argument("--extra-dir", default=None, help="Optional directory of extra native 1x PNG scenes (auto-uses ~/.cache/xbrz-crisp/suite50 if present)")
    ap.add_argument("--extra-scene", action="append", default=[], help="Optional extra single 1x PNG scene path (registered as s50_<stem>)")
    ap.add_argument("--no-extra", action="store_true", help="Disable auto-discovery of extra suite50 scenes")
    ap.add_argument("--cache-dir", default=str(REPO_ROOT / "build" / "cache"), help="Content-addressed 6x PNG render cache directory ('' to disable)")
    ap.add_argument("--xbrz-cache-dir", default=str(DEFAULT_XBRZ_CACHE_DIR), help="Persistent cache dir for Plain xBRZ 1.9 renders (default: ~/.cache/xbrz-crisp/xbrz19)")
    ap.add_argument("--warm-xbrz", action="store_true", help="Pre-render and permanently cache Plain xBRZ 1.9 for all discovered scenes, then exit")
    ap.add_argument("--fast-webp", action="store_true", help="Use fast lossless WebP (q=0, m=0) for rapid previews")
    ap.add_argument("--encoding", choices=("b85", "b64"), default="b85", help="Embedded WebP text encoding: b85 (default, smaller) or b64 (data URIs)")
    ap.add_argument("--template", default=str(TEMPLATE_PATH), help="Path to studio_template.html")
    ap.add_argument("--data-out", default=None, help="Optional path to save raw JSON data payload")
    ap.add_argument("--preset", choices=("compact", "desktop", "full"), default=None, help="Shortcut presets: desktop (--only-diffs), compact, full")
    ap.add_argument("--only-diffs", action="store_true", help="Hide 0-px items and replace with other scenes that have diffs")
    ap.add_argument("--auto-fill", type=int, default=4, help="Max extra diff-bearing scenes to auto-add with --only-diffs (default: 4)")
    ap.add_argument("--compact", action="store_true", default=False, help="Legacy flag (kept for CLI compatibility; full scenes are always used)")
    ap.add_argument("--full-frames", action="store_true", default=True, help="Keep full native scenes without cropping (default: on)")
    ap.add_argument("--desktop-budget", type=int, default=None, help="Enforce max output HTML size in KB")
    ap.add_argument("--workers", type=int, default=min(4, os.cpu_count() or 2), help="Parallel worker count for PNG loading & WebP encoding")
    ap.add_argument("--out", default=str(REPO_ROOT / "build/xbrz_crisp_studio.html"), help="Output HTML path")
    args = ap.parse_args()

    workers = max(1, int(args.workers))
    if args.preset == "desktop":
        args.only_diffs = True
    args.compact = False
    args.full_frames = True

    extra_dir = resolve_extra_dir(args.extra_dir, no_extra=args.no_extra)
    scenes = discover_scenes(extra_dir)
    for ep in args.extra_scene:
        ep_p = Path(ep)
        if ep_p.is_file():
            scenes["s50_" + ep_p.stem] = ep_p

    cache_root = Path(args.cache_dir) if args.cache_dir else None
    xbrz_cache_root = Path(args.xbrz_cache_dir) if args.xbrz_cache_dir else cache_root
    webp_cache_dir = (cache_root / "webp") if cache_root else None
    webp_q = 0 if args.fast_webp else 75
    webp_m = 0 if args.fast_webp else 4

    plain_srcs, p_hash = get_plain_sources_and_hash()
    xbrz_dir = (xbrz_cache_root / p_hash) if xbrz_cache_root else None

    xbrzcpp_memo: dict[str, Path | None] = {}

    def has_xbrzcpp(scene_id: str) -> Path | None:
        if scene_id in xbrzcpp_memo:
            return xbrzcpp_memo[scene_id]
        src_p = scenes[scene_id]
        res: Path | None = None
        if src_p.name.endswith("-original.png"):
            cpp_p = src_p.with_name(src_p.name.replace("-original.png", "-xbrzcpp.png"))
            if cpp_p.is_file():
                with Image.open(src_p) as s_im, Image.open(cpp_p) as c_im:
                    if c_im.size == (s_im.size[0] * 6, s_im.size[1] * 6):
                        res = cpp_p
        xbrzcpp_memo[scene_id] = res
        return res

    if args.warm_xbrz:
        assert xbrz_dir is not None
        xbrz_dir.mkdir(parents=True, exist_ok=True)
        jobs = [
            ("plain", p_hash, sid, str(sp), str(xbrz_dir))
            for sid, sp in sorted(scenes.items())
            if has_xbrzcpp(sid) is None and not (xbrz_dir / f"{sid}.png").is_file()
        ]
        if jobs:
            _render_batch_worker(({"plain": (plain_srcs, True, "xbrz")}, jobs, None))
        dt = time.perf_counter() - t_start
        print(f"[studio warm-xbrz] Cached {len(jobs)} new Plain xBRZ 1.9 renders ({len(scenes)} total scenes) in {xbrz_dir} ({dt:.2f}s)")
        return

    catalog = load_scene_catalog(Path(args.scenes_file), Path(args.spots_file) if args.spots_file else None)
    active_items = [it for it in catalog if it["sceneId"] in scenes]
    if not active_items:
        raise RuntimeError("No matching scenes found.")

    new_srcs = [(REPO_ROOT / rel).read_text(encoding="utf-8") for rel in SHADER_REL_PATHS]
    new_hash = shader_sources_hash(new_srcs, "crisp20")

    old_srcs = None
    old_hash = None
    if not args.baseline_dir:
        old_srcs = [
            subprocess.check_output(["git", "show", f"{args.baseline_ref}:{rel}"], cwd=str(REPO_ROOT)).decode("utf-8")
            for rel in SHADER_REL_PATHS
        ]
        old_hash = shader_sources_hash(old_srcs, "crisp20")

    has_next = bool(args.cand2_shaders_root or args.cand2_dir)
    next_srcs = None
    next_hash = None
    if args.cand2_shaders_root:
        c2_root = Path(args.cand2_shaders_root)
        next_srcs = [(c2_root / rel).read_text(encoding="utf-8") for rel in SHADER_REL_PATHS]
        next_hash = shader_sources_hash(next_srcs, "crisp20")

    def cache_path_for(hash_key: str, scene_id: str) -> Path | None:
        if hash_key == p_hash:
            return (xbrz_dir / f"{scene_id}.png") if xbrz_dir else None
        return (cache_root / hash_key / f"{scene_id}.png") if cache_root else None

    def is_cached(hash_key: str | None, scene_id: str) -> bool:
        if not hash_key:
            return False
        cp = cache_path_for(hash_key, scene_id)
        return bool(cp and cp.is_file())

    mem_renders: dict[tuple[str, str], np.ndarray] = {}

    def prefetch_renders(scene_ids: list[str], need_xbrz: bool) -> None:
        """Render all cache misses (reusing lab.py 1x pass cache + permanent xbrz19 cache)."""
        if not scene_ids:
            return
        sub_scenes = {sid: scenes[sid] for sid in scene_ids}

        if cache_root is not None:
            old_link = None
            if not args.baseline_dir and old_srcs is not None and old_hash is not None:
                _, old_pdirs, _ = lab.ensure_cached_passes(args.baseline_ref, sub_scenes, cache_root=cache_root, srcs=old_srcs)
                _, old_cdir = lab.ensure_cached_renders(
                    args.baseline_ref, sub_scenes, workers=1, cache_root=cache_root, srcs=old_srcs, pdirs=old_pdirs,
                )
                old_link = (old_srcs, old_pdirs, old_cdir)
            _, new_pdirs, _ = lab.ensure_cached_passes(None, sub_scenes, cache_root=cache_root, srcs=new_srcs)
            lab.ensure_cached_renders(
                None, sub_scenes, workers=1, cache_root=cache_root, srcs=new_srcs, pdirs=new_pdirs, ref_link=old_link,
            )
            if args.cand2_shaders_root and next_srcs is not None and next_hash is not None:
                _, nxt_pdirs, _ = lab.ensure_cached_passes(None, sub_scenes, cache_root=cache_root, srcs=next_srcs)
                lab.ensure_cached_renders(
                    None, sub_scenes, workers=1, cache_root=cache_root, srcs=next_srcs, pdirs=nxt_pdirs, ref_link=old_link,
                )
            if need_xbrz:
                plain_jobs = [
                    ("plain", p_hash, sid, str(scenes[sid]), str(xbrz_dir) if xbrz_dir else "")
                    for sid in scene_ids
                    if has_xbrzcpp(sid) is None and (p_hash, sid) not in mem_renders and not is_cached(p_hash, sid)
                ]
                if plain_jobs:
                    res = _render_batch_worker(({"plain": (plain_srcs, True, "xbrz")}, plain_jobs, None))
                    for k, v in res.items():
                        if v is not None:
                            mem_renders[k] = v
        else:
            jobs: list[tuple[str, str, str, str, str]] = []
            shader_groups: dict[str, tuple[list[str], bool, str]] = {}
            seen_jobs: set[tuple[str, str]] = set()

            def enqueue(gkey: str, hash_key: str, sid: str, srcs: list[str], param_uniform: bool, mode: str, dest: str = "") -> None:
                if (hash_key, sid) in seen_jobs or (hash_key, sid) in mem_renders or is_cached(hash_key, sid):
                    return
                seen_jobs.add((hash_key, sid))
                if gkey not in shader_groups:
                    shader_groups[gkey] = (srcs, param_uniform, mode)
                jobs.append((gkey, hash_key, sid, str(scenes[sid]), dest))

            for sid in scene_ids:
                enqueue("new", new_hash, sid, new_srcs, True, "crisp")
                if not args.baseline_dir and old_srcs is not None and old_hash is not None:
                    enqueue("old", old_hash, sid, old_srcs, True, "crisp")
                if args.cand2_shaders_root and next_srcs is not None and next_hash is not None:
                    enqueue("next", next_hash, sid, next_srcs, True, "crisp")
                if need_xbrz and has_xbrzcpp(sid) is None:
                    enqueue("plain", p_hash, sid, plain_srcs, True, "xbrz", str(xbrz_dir) if xbrz_dir else "")
            if jobs:
                res = _render_batch_worker((shader_groups, jobs, None))
                for k, v in res.items():
                    if v is not None:
                        mem_renders[k] = v

        # Parallel-decode all needed cached PNGs from disk across threads (PIL/zlib releases GIL)
        if workers > 1:
            to_load: list[tuple[str, str, Path]] = []
            seen_load: set[tuple[str, str]] = set()
            for sid in scene_ids:
                keys = [new_hash]
                if not args.baseline_dir and old_hash:
                    keys.append(old_hash)
                if args.cand2_shaders_root and next_hash:
                    keys.append(next_hash)
                if need_xbrz and has_xbrzcpp(sid) is None:
                    keys.append(p_hash)
                for hk in keys:
                    if (hk, sid) not in mem_renders and (hk, sid) not in seen_load:
                        cp = cache_path_for(hk, sid)
                        if cp and cp.is_file():
                            seen_load.add((hk, sid))
                            to_load.append((hk, sid, cp))
            if to_load:
                def _load_one(item: tuple[str, str, Path]):
                    hk, sid, cp = item
                    return (hk, sid), np.array(Image.open(cp).convert("RGB"), dtype=np.uint8)
                with ThreadPoolExecutor(max_workers=workers) as ex:
                    for k, arr in ex.map(_load_one, to_load):
                        mem_renders[k] = arr

    def load_cached(hash_key: str, scene_id: str) -> np.ndarray:
        if (hash_key, scene_id) in mem_renders:
            return mem_renders[(hash_key, scene_id)]
        cp = cache_path_for(hash_key, scene_id)
        assert cp is not None
        return np.array(Image.open(cp).convert("RGB"), dtype=np.uint8)

    orig_cache: dict[str, np.ndarray] = {}
    scene_renders: dict[str, tuple[np.ndarray, np.ndarray | None, np.ndarray, np.ndarray, np.ndarray | None]] = {}

    def get_renders(scene_id: str, need_xbrz: bool = True):
        if scene_id not in scene_renders:
            if scene_id not in orig_cache:
                orig_cache[scene_id] = np.array(Image.open(scenes[scene_id]).convert("RGB"), dtype=np.uint8)
            orig = orig_cache[scene_id]
            h1, w1 = orig.shape[:2]
            new_c = load_cached(new_hash, scene_id)
            if args.baseline_dir:
                old_c = np.array(Image.open(Path(args.baseline_dir) / f"{scene_id}.png").convert("RGB"), dtype=np.uint8)
            else:
                assert old_hash is not None
                old_c = load_cached(old_hash, scene_id)
            next_c = None
            if args.cand2_dir:
                next_c = np.array(Image.open(Path(args.cand2_dir) / f"{scene_id}.png").convert("RGB"), dtype=np.uint8)
            elif args.cand2_shaders_root:
                assert next_hash is not None
                next_c = load_cached(next_hash, scene_id)
            xbrz = None
            if need_xbrz:
                cpp_p = has_xbrzcpp(scene_id)
                if cpp_p is not None:
                    arr = np.array(Image.open(cpp_p).convert("RGB"), dtype=np.uint8)
                    if arr.shape == (h1 * 6, w1 * 6, 3):
                        xbrz = arr
                if xbrz is None:
                    xbrz = load_cached(p_hash, scene_id)
            scene_renders[scene_id] = (orig, xbrz, old_c, new_c, next_c)
        elif need_xbrz and scene_renders[scene_id][1] is None:
            orig, _, old_c, new_c, next_c = scene_renders[scene_id]
            h1, w1 = orig.shape[:2]
            xbrz = None
            cpp_p = has_xbrzcpp(scene_id)
            if cpp_p is not None:
                arr = np.array(Image.open(cpp_p).convert("RGB"), dtype=np.uint8)
                if arr.shape == (h1 * 6, w1 * 6, 3):
                    xbrz = arr
            if xbrz is None:
                xbrz = load_cached(p_hash, scene_id)
            scene_renders[scene_id] = (orig, xbrz, old_c, new_c, next_c)
        return scene_renders[scene_id]

    t_render_start = time.perf_counter()
    active_scene_ids = list(dict.fromkeys(it["sceneId"] for it in active_items))
    prefetch_renders(active_scene_ids, need_xbrz=True)

    encode_specs: list[dict] = []
    shown_scenes: set[str] = set()

    def prepare_item(it: dict) -> dict | None:
        orig, xbrz, old_c, new_c, next_c = get_renders(it["sceneId"], need_xbrz=True)
        assert xbrz is not None
        h1, w1 = orig.shape[:2]
        badge = it["badge"]
        if it["box"] is None:
            x0, y0, x1, y1 = 0, 0, w1, h1
        else:
            x0, y0, x1, y1 = max(0, it["box"][0]), max(0, it["box"][1]), min(w1, it["box"][2]), min(h1, it["box"][3])

        oc = old_c[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6]
        nc = new_c[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6]
        xc = xbrz[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6]
        diff_mask = np.any(oc != nc, axis=2)
        dpx = int(diff_mask.sum())
        dpx_next = 0
        next_mask = None
        nxc = None
        if next_c is not None:
            nxc = next_c[y0 * 6 : y1 * 6, x0 * 6 : x1 * 6]
            next_mask = np.any(nxc != nc, axis=2)
            dpx_next = int(next_mask.sum())
        if args.only_diffs and dpx == 0 and dpx_next == 0:
            print(f"  [skip ] {it['id']:18s} ({x1-x0:3d}x{y1-y0:3d}) diff=    0 px")
            return None

        xbrz_mask = np.any(xc != nc, axis=2)
        orig_crop = orig[y0:y1, x0:x1]
        ch1, cw1 = orig_crop.shape[:2]
        # Zero-copy broadcast comparison vs 6x nearest-neighbor `orig` (no 6x RGB array alloc!)
        new_orig_mask = np.any(
            nc.reshape(ch1, 6, cw1, 6, 3) != orig_crop[:, None, :, None, :],
            axis=4,
        ).reshape(ch1 * 6, cw1 * 6)

        dpx_pairs = {
            "old_new": dpx,
            "xbrz_new": int(xbrz_mask.sum()),
            "orig_new": int(new_orig_mask.sum()),
        }
        if nxc is not None and next_mask is not None:
            dpx_pairs["new_next"] = dpx_next
            dpx_pairs["old_next"] = int(np.any(oc != nxc, axis=2).sum())
            dpx_pairs["xbrz_next"] = int(np.any(xc != nxc, axis=2).sum())
        spots = [s for s in it["autoSpots"] if x0 <= s["x"] < x1 and y0 <= s["y"] < y1]
        extra_str = f" next={dpx_next:4d} px" if next_c is not None else ""
        print(f"  [{it['cat']:5s}] {it['id']:18s} ({cw1:3d}x{ch1:3d}) diff={dpx:5d} px{extra_str}")
        return {
            "orig_crop": orig_crop,
            "oc": oc,
            "nc": nc,
            "xc": xc,
            "nxc": nxc,
            "new_orig_mask": new_orig_mask,
            "diff_mask": diff_mask,
            "xbrz_mask": xbrz_mask,
            "next_mask": next_mask,
            "webp_cache_dir": webp_cache_dir,
            "webp_q": webp_q,
            "webp_m": webp_m,
            "encoding": args.encoding,
            "meta": {
                "id": it["id"],
                "cat": it["cat"],
                "sceneId": it["sceneId"],
                "title": it["title"],
                "badge": badge,
                "note": it["note"],
                "ox": x0,
                "oy": y0,
                "w1": cw1,
                "h1": ch1,
                "dpx": dpx,
                "dpxPairs": dpx_pairs,
                "autoSpots": spots,
                "_priority": bool(it.get("priority")),
            },
        }

    for it in active_items:
        spec = prepare_item(it)
        if spec is not None:
            encode_specs.append(spec)
            shown_scenes.add(it["sceneId"])

    if args.only_diffs and args.auto_fill > 0:
        remaining_sids = [sid for sid in sorted(scenes.keys()) if sid not in shown_scenes]
        # Fast 1x pass-cache pre-filter AND 1x tile-count pre-ranking:
        # skips loading 50+ giant 6x PNGs for low-diff/unchanged scenes!
        if (
            cache_root is not None
            and not args.baseline_dir
            and not args.cand2_dir
            and old_srcs is not None
            and new_srcs[-1] == old_srcs[-1]
            and (next_srcs is None or next_srcs[-1] == new_srcs[-1])
        ):
            rem_map = {sid: scenes[sid] for sid in remaining_sids}
            o_h, o_pdirs, _ = lab.ensure_cached_passes(args.baseline_ref, rem_map, cache_root=cache_root, srcs=old_srcs)
            n_h, n_pdirs, _ = lab.ensure_cached_passes(None, rem_map, cache_root=cache_root, srcs=new_srcs)
            nx_pdirs = None
            nx_h = None
            if next_srcs is not None:
                nx_h, nx_pdirs, _ = lab.ensure_cached_passes(None, rem_map, cache_root=cache_root, srcs=next_srcs)
            scored_sids: list[tuple[int, str]] = []
            for sid in remaining_sids:
                tmask = None
                if o_h[0] != n_h[0]:
                    dm = np.any(np.load(o_pdirs[0] / f"{sid}.npy") != np.load(n_pdirs[0] / f"{sid}.npy"), axis=2)
                    tmask = dm if tmask is None else (tmask | dm)
                if o_h[3] != n_h[3]:
                    dm = np.any(np.load(o_pdirs[3] / f"{sid}.npy") != np.load(n_pdirs[3] / f"{sid}.npy"), axis=2)
                    tmask = dm if tmask is None else (tmask | dm)
                if nx_pdirs is not None and nx_h is not None:
                    if nx_h[0] != n_h[0]:
                        dm = np.any(np.load(nx_pdirs[0] / f"{sid}.npy") != np.load(n_pdirs[0] / f"{sid}.npy"), axis=2)
                        tmask = dm if tmask is None else (tmask | dm)
                    if nx_h[3] != n_h[3]:
                        dm = np.any(np.load(nx_pdirs[3] / f"{sid}.npy") != np.load(n_pdirs[3] / f"{sid}.npy"), axis=2)
                        tmask = dm if tmask is None else (tmask | dm)
                ntiles = int(tmask.sum()) if tmask is not None else 0
                if ntiles > 0:
                    scored_sids.append((ntiles, sid))
            scored_sids.sort(key=lambda t: (-t[0], t[1]))
            # Keep generous top shortlist (2x auto_fill + 4) so exact 6x pixel sort is accurate
            shortlist_n = max(args.auto_fill * 2 + 4, 8)
            remaining_sids = [sid for _, sid in scored_sids[:shortlist_n]]

        prefetch_renders(remaining_sids, need_xbrz=False)
        extra_cands = []
        for sid in remaining_sids:
            orig, _, old_c, new_c, next_c = get_renders(sid, need_xbrz=False)
            diff6 = np.any(old_c != new_c, axis=2)
            if next_c is not None:
                diff6 = diff6 | np.any(new_c != next_c, axis=2)
            if not np.any(diff6):
                continue
            h1, w1 = orig.shape[:2]
            diff1 = diff6.reshape(h1, 6, w1, 6).any(axis=(1, 3))
            ys, xs = np.where(diff1)
            box_dpx = int(diff6.sum())
            auto_spots = []
            for tx, ty in zip(xs.tolist(), ys.tolist()):
                if all(abs(tx - s["x"]) + abs(ty - s["y"]) > 12 for s in auto_spots):
                    auto_spots.append({"x": int(tx), "y": int(ty), "label": f"Diff ({tx},{ty})"})
                    if len(auto_spots) >= 4:
                        break
            extra_cands.append((box_dpx, sid, None, auto_spots))

        extra_cands.sort(key=lambda t: (-t[0], t[1]))
        chosen_auto = extra_cands[: args.auto_fill]
        if chosen_auto:
            prefetch_renders([t[1] for t in chosen_auto], need_xbrz=True)
            for _, sid, box, auto_spots in chosen_auto:
                pretty = sid.replace("s50_", "").replace("docs_", "").replace("micro_", "").replace("_", " ").title()
                cat = "gs" if ("gs1" in sid or "gs2" in sid or "gs_" in sid) else "other"
                spec = prepare_item(dict(
                    id=f"auto_{sid}",
                    cat=cat,
                    sceneId=sid,
                    title=pretty,
                    badge="Auto Diff",
                    note=f"Cena completa com diffs detectados em {sid}.",
                    box=box,
                    autoSpots=auto_spots,
                ))
                if spec is not None:
                    encode_specs.append(spec)
                    shown_scenes.add(sid)

    t_render_done = time.perf_counter()

    # Parallel lossless WebP + Base85/64 encoding (libwebp & numpy release the GIL)
    if workers > 1 and len(encode_specs) > 1:
        with ThreadPoolExecutor(max_workers=workers) as ex:
            payload = list(ex.map(_encode_item_payload, encode_specs))
    else:
        payload = [_encode_item_payload(sp) for sp in encode_specs]

    t_encode_done = time.perf_counter()

    old_short = args.baseline_label or (args.baseline_ref if not args.baseline_dir else "Antes")
    new_short = args.cand_label
    next_short = args.cand2_label or ("4.3" if has_next else None)
    default_title = (
        f"xBRZ Crisp Studio ({old_short} vs {new_short} vs {next_short})"
        if has_next else f"xBRZ Crisp Studio ({old_short} → {new_short})"
    )
    meta = {
        "title": args.title or default_title,
        "oldShort": old_short,
        "oldLabel": f"Crisp ({old_short})",
        "newShort": new_short,
        "newLabel": f"Crisp ({new_short})",
        "xbrzShort": "xBRZ 1.9",
        "xbrzLabel": "xBRZ 1.9",
    }
    if has_next and next_short:
        meta["nextShort"] = next_short
        meta["nextLabel"] = f"Crisp ({next_short})"

    out_path = Path(args.out)
    _, kept = assemble_html(Path(args.template), payload, meta, out_path, budget_kb=args.desktop_budget)
    if args.data_out:
        clean_kept = [{k: v for k, v in it.items() if not k.startswith("_")} for it in kept]
        data_json = "[\n" + ",\n".join(json.dumps(it, separators=(",", ":"), ensure_ascii=False) for it in clean_kept) + "\n]"
        Path(args.data_out).write_text(data_json, encoding="utf-8")

    # Compact per-layer raw WebP summary
    raw_totals: dict[str, int] = {}
    for it in kept:
        for k, v in it.get("_rawBytes", {}).items():
            raw_totals[k] = raw_totals.get(k, 0) + v
    layer_summary = " ".join(f"{k}={v/1024:.0f}K" for k, v in sorted(raw_totals.items()))
    t_end = time.perf_counter()
    size_kb = out_path.stat().st_size / 1024
    print(
        f"Wrote {out_path} ({size_kb:.1f} KB / {size_kb/1024:.2f} MiB, {len(kept)} items, enc={args.encoding}) — node --check OK! "
        f"[render/load {t_render_done - t_render_start:.2f}s | webp {t_encode_done - t_render_done:.2f}s | total {t_end - t_start:.2f}s]"
    )
    if layer_summary:
        print(f"  [raw webp] {layer_summary}")


if __name__ == "__main__":
    main()
