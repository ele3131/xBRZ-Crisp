// xBRZ freescale, multipass: xBRZ at any scale factor, in four passes.
// See xbrz-freescale-pass0 / xbrz-crisp-pass0 for the full numbered rule catalog.
/*
   Hyllian's xBR-vertex code and texel mapping
   Copyright (C) 2011/2016 Hyllian - sergiogdb@gmail.com
   Permission is hereby granted, free of charge, to any person obtaining a copy
   of this software and associated documentation files (the "Software"), to deal
   in the Software without restriction, including without limitation the rights
   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
   copies of the Software, and to permit persons to whom the Software is
   furnished to do so, subject to the following conditions:
   The above copyright notice and this permission notice shall be included in
   all copies or substantial portions of the Software.
   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
   THE SOFTWARE.
*/
// This shader also uses code and/or concepts from xBRZ as it appears
// in the Desmume source code. The license for which is as follows:
// ****************************************************************************
// * This file is part of the HqMAME project. It is distributed under         *
// * GNU General Public License: http://www.gnu.org/licenses/gpl-3.0          *
// * Copyright (C) Zenju (zenju AT gmx DOT de) - All Rights Reserved          *
// *                                                                          *
// * Additionally and as a special exception, the author gives permission     *
// * to link the code of this program with the MAME library (or with modified *
// * versions of MAME that use the same license as MAME), and distribute      *
// * linked combinations including the two. You must obey the GNU General     *
// * Public License in all respects for all of the code used other than MAME. *
// * If you modify this file, you may extend this exception to your version   *
// * of the file, but you are not obligated to do so. If you do not wish to   *
// * do so, delete this exception statement from your version.                *
// ****************************************************************************
// Pass 1 of xbrz-freescale-multipass (OpenGL / GLES)

#if defined(VERTEX)

#if __VERSION__ >= 130
#define COMPAT_VARYING out
#define COMPAT_ATTRIBUTE in
#define COMPAT_TEXTURE texture
#else
#define COMPAT_VARYING varying
#define COMPAT_ATTRIBUTE attribute
#define COMPAT_TEXTURE texture2D
#endif

#ifdef GL_ES
precision highp float;
#define COMPAT_PRECISION highp
#else
#define COMPAT_PRECISION
#endif

COMPAT_ATTRIBUTE vec4 VertexCoord;
COMPAT_ATTRIBUTE vec4 TexCoord;
COMPAT_VARYING vec4 TEX0;
COMPAT_VARYING vec4 TEX1;
#if __VERSION__ < 300
COMPAT_VARYING vec4 TEX2;
COMPAT_VARYING vec4 TEX3;
#endif

uniform mat4 MVPMatrix;
uniform COMPAT_PRECISION vec2 OutputSize;
uniform COMPAT_PRECISION vec2 TextureSize;
uniform COMPAT_PRECISION vec2 PassPrev3TextureSize;
uniform COMPAT_PRECISION vec2 PassPrev3InputSize;

void main()
{
    gl_Position = MVPMatrix * VertexCoord;
    vec2 origTex = PassPrev3TextureSize;
    vec2 origIn = PassPrev3InputSize;
    vec2 sc = OutputSize / origIn;
    float scArea = (sc.x * sc.y) * 0.7071067811865475;
    float sx2 = sc.x * sc.x, sy2 = sc.y * sc.y;
    TEX0 = vec4(TexCoord.xy * TextureSize, sc);
#if __VERSION__ < 300
    vec2 srcInv = 1.0 / TextureSize;
    vec2 origInv = 1.0 / origTex;
    TEX2 = vec4(srcInv, origInv);
    TEX3 = vec4(origIn - vec2(1.0), (origIn - 0.5) * origInv);
#endif
    TEX1 = vec4(scArea * inversesqrt(vec3(sx2 + sy2, 4.0 * sx2 + sy2, sx2 + 4.0 * sy2)), scArea);
}

#elif defined(FRAGMENT)

#ifdef GL_ES
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#define COMPAT_PRECISION highp
#else
precision mediump float;
#define COMPAT_PRECISION mediump
#endif
#else
#define COMPAT_PRECISION
#endif

#if __VERSION__ >= 130
#define COMPAT_VARYING in
#define COMPAT_TEXTURE texture
out COMPAT_PRECISION vec4 FragColor;
#else
#define COMPAT_VARYING varying
#define FragColor gl_FragColor
#define COMPAT_TEXTURE texture2D
#endif
#if defined(GL_ES) && __VERSION__ >= 300
precision highp int;
#endif

uniform sampler2D Texture;
COMPAT_VARYING vec4 TEX0;
COMPAT_VARYING vec4 TEX1;
#if __VERSION__ < 300
COMPAT_VARYING vec4 TEX2;
COMPAT_VARYING vec4 TEX3;
#endif
#define vTexCoord TEX0.xy
#define FRAG_OUT FragColor

#define MP
// the point pass (three passes back: pass 0 and the resolve pass come between), whose color is xBRZ's input: the original image unless other shaders run before xBRZ
uniform sampler2D PassPrev3Texture;
#if __VERSION__ >= 300
uniform COMPAT_PRECISION vec2 PassPrev3InputSize;
#define ORIG_INPUT_SIZE PassPrev3InputSize
#endif
// the first pass's texture and the original's can have different sizes (RetroArch rounds each one
// up to a power of two on its own, e.g. 256 and 512 with snes9x), so each one is read with its own
#if __VERSION__ >= 300
#define P_CENTER texelFetch(PassPrev3Texture, ipx, 0).rgb
#define P(x,y) texelFetch(PassPrev3Texture, clamp(ipx + ivec2(int(x), int(y)), ivec2(0), maxOrig), 0).rgb
#define INFO_CENTER texelFetch(Texture, ipx, 0)
#else
#define CLAMP_ORIG(uv) min((uv), origMax)
#define P_CENTER COMPAT_TEXTURE(PassPrev3Texture, CLAMP_ORIG(ocoord)).rgb
#define P(x,y) COMPAT_TEXTURE(PassPrev3Texture, CLAMP_ORIG(ocoord + origInv * vec2(x, y))).rgb
#define INFO(uv) COMPAT_TEXTURE(Texture, uv)
#define INFO_CENTER INFO(coord)
#endif

const float INV_SQRT2 = 0.7071067811865475;

#if __VERSION__ < 300
// Decision-word bit layout (0..255 per corner: x = TL, y = TR, z = BR, w = BL):
//   bits 0..1 (BLEND): 0 = none, 1 = normal, 2 = dominant (pass0) / thin sliver R14 (resolve+), 3 = weak (pass0) / small tip R23/R40 (resolve+)
//   bit  2 (  4.0): BIT_LINE    - line blend (45-deg unless BIT_SHALLOW or BIT_STEEP is also set)
//   bit  3 (  8.0): BIT_SEC     - blend with second candidate neighbor (B, F, H, D instead of D, B, F, H)
//   bit  4 ( 16.0): BIT_SHALLOW - shallow 2:1 (or 3:1 / 4:1 when paired with BIT_LONG3 / BIT_LONG4)
//   bit  5 ( 32.0): BIT_TONE    - pass0: hue-weighted-only line (rule 9); resolve+: BIT_LONG3 (3:1 slope) or BIT_ARC45 (isolated flat-wall 45-deg arc, match->pass1)
//   bit  6 ( 64.0): BIT_STEEP   - steep 2:1 (or 3:1 / 4:1 when paired with BIT_LONG3 / BIT_LONG4)
//   bit  7 (128.0): BIT_BLOCKED - pass0: diagonal-limit blocked (rule 2); resolve+: BIT_LONG4 (4:1 slope); BIT_LONG3+BIT_LONG4 (160) on 2:1 = BIT_ARC21 (C1 flat->2:1->45-deg curve)
#define BIT_LINE    4.0
#define BIT_SEC     8.0
#define BIT_SHALLOW 16.0
#define BIT_TONE    32.0
#define BIT_LONG3   32.0
#define BIT_ARC45   32.0
#define BIT_ARC21   160.0
#define BIT_STEEP   64.0
#define BIT_BLOCKED 128.0
#define BIT_LONG4   128.0

#define BLEND(r)   mod(r, 4.0)
#define FLAG(r, f) mod(floor((r) / (f)), 2.0)
#endif

void main()
{
  //---------------------------------------
  // Input Pixel Mapping: -|B|-
  //                      D|E|F
  //                      -|H|-

#if __VERSION__ >= 300
  ivec2 maxOrig = ivec2(ORIG_INPUT_SIZE) - ivec2(1);
  ivec2 ipx = clamp(ivec2(floor(vTexCoord)), ivec2(0), maxOrig);
#else
  vec2 srcInv = TEX2.xy;
  vec2 origInv = TEX2.zw;
  vec2 origMax = TEX3.zw;
  vec2 ipxF = clamp(floor(vTexCoord), vec2(0.0), TEX3.xy);
  vec2 coord = (ipxF + vec2(0.5)) * srcInv;
  vec2 ocoord = (ipxF + vec2(0.5)) * origInv;
#endif

  vec4 rawInfo = INFO_CENTER;

  // most output pixels have no corner to blend, and only need these two reads
  if (dot(rawInfo, vec4(1.0)) < 0.5 / 255.0)
  {
    FRAG_OUT = vec4(P_CENTER, 1.0);
    return;
  }

  vec3 scK = TEX1.xyz;
#if __VERSION__ >= 300
  vec2 pos = clamp(vTexCoord - vec2(ipx), vec2(0.0), vec2(1.0)) - vec2(0.5);
#else
  vec2 pos = clamp(vTexCoord - ipxF, vec2(0.0), vec2(1.0)) - vec2(0.5);
#endif
  // Vectorized exact signed distance (pre-scaled by INV_SQRT2) for all 4 corners in canonical BR frame
  vec4 px = vec4(-pos.x, -pos.y,  pos.x,  pos.y);
  vec4 py = vec4(-pos.y,  pos.x,  pos.y, -pos.x);
  vec4 pSum = px + py;

  // Coherent early-out for plain/45-deg pixels (all channels < 16): no 2:1/3:1/4:1/arc45/arc21 possible
  bool hasHiFlags = any(greaterThan(rawInfo, vec4(15.5 / 255.0)));
  if (!hasHiFlags)
  {
    vec4 d45 = (pSum - 0.5) * scK.x;
    MP vec4 isC = vec4(greaterThan(rawInfo, vec4(0.0)));
    MP vec4 t45 = isC * clamp(d45 + 0.5, 0.0, 1.0);
    if (dot(t45, vec4(1.0)) <= 1e-4)
    {
      FRAG_OUT = vec4(P_CENTER, 1.0);
      return;
    }
  }

  // info Mapping: x|y|
  //               w|z|
#if __VERSION__ >= 300
  uvec4 iw = uvec4(rawInfo * 255.0 + 0.5);
  uvec4 blU = iw & 3u;
  MP vec4 isCut = vec4(notEqual(blU, uvec4(0u)));
  MP vec4 doLineBlend = vec4((iw >> 2u) & 1u);
#else
  vec4 info = floor(rawInfo * 255.0 + 0.5);
  vec4 blendResult = BLEND(info);
  vec4 isCut = vec4(greaterThan(blendResult, vec4(0.0)));
  vec4 doLineBlend = FLAG(info, BIT_LINE);
#endif

  vec4 d = (pSum - mix(vec4(INV_SQRT2), vec4(0.5), doLineBlend)) * scK.x;
  MP vec4 haveShallowLine = vec4(0.0);
  MP vec4 haveSteepLine = vec4(0.0);
#if __VERSION__ >= 300
  if (hasHiFlags && any(notEqual(iw & uvec4(80u), uvec4(0u))))
  {
    haveShallowLine = vec4((iw >> 4u) & 1u);
    haveSteepLine = vec4((iw >> 6u) & 1u);
#else
  if (hasHiFlags)
  {
    haveShallowLine = FLAG(info, BIT_SHALLOW);
    haveSteepLine = FLAG(info, BIT_STEEP);
    if (dot(doLineBlend * (haveShallowLine + haveSteepLine), vec4(1.0)) > 0.0)
#endif
    {
      vec4 dSh = (px + 2.0 * py - 0.5) * scK.yzyz;
      vec4 dSt = (2.0 * px + py - 0.5) * scK.zyzy;
      vec4 dLine = mix(mix(d, dSh, haveShallowLine),
                       mix(dSt, max(dSh, dSt), haveShallowLine),
                       haveSteepLine);
      d = mix(d, dLine, doLineBlend);
    }
  }

  // Exact smoothstep(-INV_SQRT2, INV_SQRT2, d_raw): d is already multiplied by INV_SQRT2.
  MP vec4 t = isCut * clamp(d + 0.5, 0.0, 1.0);
  if (dot(t, vec4(1.0)) <= 1e-4)
  {
    FRAG_OUT = vec4(P_CENTER, 1.0);
    return;
  }


  MP vec4 ratios = t * t * (3.0 - 2.0 * t);

  // ============================================================================================
  // xBRZ: drawing the corners (0, 90, 180, 270 degrees); neighbor color is fetched only when ratio > 0
  // ============================================================================================
#if __VERSION__ >= 300
  MP vec4 secondPix = vec4((iw >> 3u) & 1u);
#else
  MP vec4 secondPix = FLAG(info, BIT_SEC);
#endif
  MP vec3 res = P_CENTER;
  if (ratios.z > 0.0) { vec2 bo = secondPix.z > 0.0 ? vec2( 0., 1.) : vec2( 1., 0.); res = mix(res, P(bo.x, bo.y), ratios.z); }
  if (ratios.y > 0.0) { vec2 bo = secondPix.y > 0.0 ? vec2( 1., 0.) : vec2( 0.,-1.); res = mix(res, P(bo.x, bo.y), ratios.y); }
  if (ratios.x > 0.0) { vec2 bo = secondPix.x > 0.0 ? vec2( 0.,-1.) : vec2(-1., 0.); res = mix(res, P(bo.x, bo.y), ratios.x); }
  if (ratios.w > 0.0) { vec2 bo = secondPix.w > 0.0 ? vec2(-1., 0.) : vec2( 0., 1.); res = mix(res, P(bo.x, bo.y), ratios.w); }
  FRAG_OUT = vec4(res, 1.0);
}

#endif
