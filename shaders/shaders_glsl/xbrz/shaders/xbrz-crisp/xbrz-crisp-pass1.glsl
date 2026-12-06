//#crisp{
// xBRZ crisp: xBRZ freescale that only rounds corners between clearly different colors.
// See xbrz-crisp-pass0 for the full numbered rule catalog and pipeline overview.
//#crisp}
//#plain // xBRZ freescale, multipass: xBRZ at any scale factor, in four passes.
//#plain // See xbrz-freescale-pass0 / xbrz-crisp-pass0 for the full numbered rule catalog.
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
//#crisp{
// Pass 1 of xbrz-crisp (OpenGL / GLES)
//#crisp}
//#plain // Pass 1 of xbrz-freescale-multipass (OpenGL / GLES)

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
//#crisp{
uniform COMPAT_PRECISION vec2 PassPrev4TextureSize;
uniform COMPAT_PRECISION vec2 PassPrev4InputSize;
//#crisp}
//#plain uniform COMPAT_PRECISION vec2 PassPrev3TextureSize;
//#plain uniform COMPAT_PRECISION vec2 PassPrev3InputSize;

void main()
{
    gl_Position = MVPMatrix * VertexCoord;
//#crisp{
    vec2 origTex = PassPrev4TextureSize;
    vec2 origIn = PassPrev4InputSize;
//#crisp}
//#plain     vec2 origTex = PassPrev3TextureSize;
//#plain     vec2 origIn = PassPrev3InputSize;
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
//#crisp{
// the point pass (four passes back: pass 0, the resolve pass and the match pass come between), whose color is xBRZ's input: the original image unless other shaders run before xBRZ
uniform sampler2D PassPrev4Texture;
#if __VERSION__ >= 300
uniform COMPAT_PRECISION vec2 PassPrev4InputSize;
#define ORIG_INPUT_SIZE PassPrev4InputSize
#endif
//#crisp}
//#plain // the point pass (three passes back: pass 0 and the resolve pass come between), whose color is xBRZ's input: the original image unless other shaders run before xBRZ
//#plain uniform sampler2D PassPrev3Texture;
//#plain #if __VERSION__ >= 300
//#plain uniform COMPAT_PRECISION vec2 PassPrev3InputSize;
//#plain #define ORIG_INPUT_SIZE PassPrev3InputSize
//#plain #endif
// the first pass's texture and the original's can have different sizes (RetroArch rounds each one
// up to a power of two on its own, e.g. 256 and 512 with snes9x), so each one is read with its own
#if __VERSION__ >= 300
//#crisp{
#define P_CENTER texelFetch(PassPrev4Texture, ipx, 0).rgb
#define P(x,y) texelFetch(PassPrev4Texture, clamp(ipx + ivec2(int(x), int(y)), ivec2(0), maxOrig), 0).rgb
//#crisp}
//#plain #define P_CENTER texelFetch(PassPrev3Texture, ipx, 0).rgb
//#plain #define P(x,y) texelFetch(PassPrev3Texture, clamp(ipx + ivec2(int(x), int(y)), ivec2(0), maxOrig), 0).rgb
#define INFO_CENTER texelFetch(Texture, ipx, 0)
#else
#define CLAMP_ORIG(uv) min((uv), origMax)
//#crisp{
#define P_CENTER COMPAT_TEXTURE(PassPrev4Texture, CLAMP_ORIG(ocoord)).rgb
#define P(x,y) COMPAT_TEXTURE(PassPrev4Texture, CLAMP_ORIG(ocoord + origInv * vec2(x, y))).rgb
//#crisp}
//#plain #define P_CENTER COMPAT_TEXTURE(PassPrev3Texture, CLAMP_ORIG(ocoord)).rgb
//#plain #define P(x,y) COMPAT_TEXTURE(PassPrev3Texture, CLAMP_ORIG(ocoord + origInv * vec2(x, y))).rgb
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
//#crisp{
#define XBRZ_TIPK 0.1  // 23. a loose pixel's tip: the cut line moves out by this

// Exact C1 signed distance to the corner chip outside a quarter-circle of radius r
// centered at (c, c) where c = 0.5 - r, tangent to y = 0.5 at (c, 0.5) and x = 0.5 at (0.5, c).
// Branchless single-sqrt algebraic identity: exact D4-symmetric in (cpx, cpy) with zero AA bleed along flat walls.
float sdCornerArc(float cpx, float cpy, float r)
{
  float c = 0.5 - r;
  float dx = cpx - c, dy = cpy - c;
  float u = min(dx, dy);
  float p = step(0.0, u);
  float vy = max(cpx, cpy) - mix(0.5, c, p);
  return (2.0 * p - 1.0) * sqrt(u * u + vy * vy) - p * r;
}

// Exact C1 strictly convex parabola y(t) = 0.5 * (1 - t^2) for flat (m=0) -> 2:1 -> 45-deg (m=-1).
float sdParab21(float cpx, float cpy, vec2 sc, float scA)
{
  float tv = clamp(cpx + 0.5, 0.0, 1.0);
  float yc = 0.5 * (1.0 - tv * tv);
  return (cpy - yc) * scA * inversesqrt((tv * sc.y) * (tv * sc.y) + sc.x * sc.x);
}
//#crisp}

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

  vec2 scale = TEX0.zw;
  vec3 scK = TEX1.xyz;
  float scArea = TEX1.w;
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
//#crisp{
    if (dot(t45, vec4(1.0)) <= 0.0057)
//#crisp}
//#plain     if (dot(t45, vec4(1.0)) <= 1e-4)
    {
      FRAG_OUT = vec4(P_CENTER, 1.0);
      return;
    }
//#crisp{
    // Pure 45-deg line fast path (~40% of non-zero pixels): skips tip, sh/st, longL, and all C1 curves
#if __VERSION__ >= 300
    uvec4 iw45 = uvec4(rawInfo * 255.0 + 0.5);
    bool isPure45 = all(equal(iw45 & uvec4(4u), uvec4(notEqual(iw45, uvec4(0u))) * 4u));
#else
    vec4 info45 = floor(rawInfo * 255.0 + 0.5);
    bool isPure45 = dot(isC * (1.0 - FLAG(info45, BIT_LINE)), vec4(1.0)) < 0.5;
#endif
    if (isPure45)
    {
      MP vec4 ratios = t45 * t45 * (3.0 - 2.0 * t45);
      MP float sumR = dot(ratios, vec4(1.0));
      if (sumR <= 1e-4)
      {
        FRAG_OUT = vec4(P_CENTER, 1.0);
        return;
      }
      vec4 d = d45;
      MP vec4 isCut = isC;
#if __VERSION__ >= 300
      MP vec4 secondPix = vec4((iw45 >> 3u) & 1u);
#else
      MP vec4 secondPix = FLAG(info45, BIT_SEC);
#endif
  {
    MP vec4 om = 1.0 - ratios;
    MP float keepE = (om.x * om.y) * (om.z * om.w);
    MP float maxR = max(max(ratios.x, ratios.y), max(ratios.z, ratios.w));
    MP vec4 w = ratios;
    MP float sumW = sumR;
    if (sumR > maxR + 1e-4)
    {
      // Depth-sensitive weighting when 2+ corners overlap at the same output subpixel:
      // prefer the deeper half-plane (larger signed distance d) to prevent AA fringe bleed.
#if __VERSION__ >= 300
      vec4 dAct = mix(vec4(-1e4), d, greaterThan(isCut, vec4(0.5)));
#else
      vec4 dAct = vec4(isCut.x > 0.5 ? d.x : -1e4, isCut.y > 0.5 ? d.y : -1e4, isCut.z > 0.5 ? d.z : -1e4, isCut.w > 0.5 ? d.w : -1e4);
#endif
      float dMax = max(max(dAct.x, dAct.y), max(dAct.z, dAct.w));
      MP vec4 dw = clamp(1.0 - (dMax - d), 0.0, 1.0);
      w = ratios * (dw * dw);
      sumW = dot(w, vec4(1.0));
    }
    MP float wF = w.z * (1.0 - secondPix.z) + w.y * secondPix.y;
    MP float wH = w.z * secondPix.z         + w.w * (1.0 - secondPix.w);
    MP float wB = w.y * (1.0 - secondPix.y) + w.x * secondPix.x;
    MP float wD = w.x * (1.0 - secondPix.x) + w.w * secondPix.w;
    MP vec4 posW = vec4(greaterThan(vec4(wF, wH, wB, wD), vec4(0.0)));
    MP vec3 res;
    if (dot(posW, vec4(1.0)) < 1.5)
    {
#if __VERSION__ >= 300
      ivec2 off = ivec2(int(wF > 0.0) - int(wD > 0.0), int(wH > 0.0) - int(wB > 0.0));
      res = P(off.x, off.y);
#else
      vec2 off = vec2(posW.x - posW.w, posW.y - posW.z);
      res = P(off.x, off.y);
#endif
    }
    else
    {
      MP vec3 accCol = vec3(0.0);
      if (wF > 0.0) accCol += wF * P( 1., 0.);
      if (wH > 0.0) accCol += wH * P( 0., 1.);
      if (wB > 0.0) accCol += wB * P( 0.,-1.);
      if (wD > 0.0) accCol += wD * P(-1., 0.);
      res = accCol / sumW;
    }
    if (keepE > 1e-4) res = mix(P_CENTER, res, 1.0 - keepE);
    FRAG_OUT = vec4(res, 1.0);
    return;
  }
    }
//#crisp}
  }

  // info Mapping: x|y|
  //               w|z|
#if __VERSION__ >= 300
  uvec4 iw = uvec4(rawInfo * 255.0 + 0.5);
  uvec4 blU = iw & 3u;
  MP vec4 isCut = vec4(notEqual(blU, uvec4(0u)));
  MP vec4 doLineBlend = vec4((iw >> 2u) & 1u);
//#crisp{
  MP vec4 isTip = vec4(equal(blU, uvec4(3u)));
//#crisp}
#else
  vec4 info = floor(rawInfo * 255.0 + 0.5);
  vec4 blendResult = BLEND(info);
  vec4 isCut = vec4(greaterThan(blendResult, vec4(0.0)));
  vec4 doLineBlend = FLAG(info, BIT_LINE);
//#crisp{
  vec4 isTip = vec4(equal(blendResult, vec4(3.0)));
//#crisp}
#endif

//#crisp{
  vec4 dPlain = mix(vec4(INV_SQRT2), vec4(INV_SQRT2 * (1.0 + XBRZ_TIPK)), isTip);
  vec4 d = (pSum - mix(dPlain, vec4(0.5), doLineBlend)) * scK.x;
//#crisp}
//#plain   vec4 d = (pSum - mix(vec4(INV_SQRT2), vec4(0.5), doLineBlend)) * scK.x;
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
//#crisp{
#if __VERSION__ >= 300
      if (any(notEqual((iw >> 5u) & 1u, (iw >> 7u) & 1u)))
      {
        MP vec4 longL = vec4(((iw >> 5u) & 1u) | (((iw >> 7u) & 1u) << 1u));
        MP vec4 blendResult = vec4(blU);
#else
      if (any(greaterThan(info, vec4(31.5))))
      {
        vec4 longL = FLAG(info, BIT_LONG3) + 2.0 * FLAG(info, BIT_LONG4);
#endif
        MP vec4 isLong = isCut * doLineBlend * min(haveShallowLine + haveSteepLine, vec4(1.0))
                       * vec4(greaterThan(longL, vec4(0.0))) * vec4(lessThan(longL, vec4(2.5)));
        if (dot(isLong, vec4(1.0)) > 0.0)
        {
          float sx2 = scale.x * scale.x, sy2 = scale.y * scale.y;
          vec4 shiftA = vec4(equal(blendResult, vec4(2.0)));
          vec4 ox = (0.5 + shiftA) * haveShallowLine;
          vec4 oy = (0.5 + shiftA) * (1.0 - haveShallowLine);
          vec4 dx = 1.0 + haveShallowLine * (1.0 + longL);
          vec4 dy = 1.0 + haveSteepLine * (1.0 + longL);
          vec4 scX2 = vec4(sx2, sy2, sx2, sy2);
          vec4 scY2 = vec4(sy2, sx2, sy2, sx2);
          vec4 dLong = scArea * ((px - ox) * dy + (py - oy) * dx) * inversesqrt(dx * dx * scX2 + dy * dy * scY2);
          d = mix(d, dLong, isLong);
        }
      }
//#crisp}
    }
  }

  // Exact smoothstep(-INV_SQRT2, INV_SQRT2, d_raw): d is already multiplied by INV_SQRT2.
  MP vec4 t = isCut * clamp(d + 0.5, 0.0, 1.0);
//#crisp{
  // sdCornerArc * scArc <= d_lin always; for BIT_ARC21 (word >= 181 > 159.5), dp > -0.5 implies d_lin > -1.0.
  bool mayArc21 = hasHiFlags && any(greaterThan(rawInfo, vec4(159.5 / 255.0)));
  if (dot(t, vec4(1.0)) <= 0.0057)
  {
    if (!mayArc21)
    {
      FRAG_OUT = vec4(P_CENTER, 1.0);
      return;
    }
#if __VERSION__ >= 300
    MP vec4 a21Pre = vec4(equal(iw & uvec4(164u), uvec4(164u))) * vec4(greaterThan(d, vec4(-1.0)));
#else
    MP vec4 a21Pre = doLineBlend * FLAG(info, BIT_LONG3) * FLAG(info, BIT_LONG4) * vec4(greaterThan(d, vec4(-1.0)));
#endif
    if (dot(a21Pre, vec4(1.0)) < 0.5)
    {
      FRAG_OUT = vec4(P_CENTER, 1.0);
      return;
    }
  }
//#crisp}
//#plain   if (dot(t, vec4(1.0)) <= 1e-4)
//#plain   {
//#plain     FRAG_OUT = vec4(P_CENTER, 1.0);
//#plain     return;
//#plain   }

//#crisp{
  // Zero-neighbor-fetch C1 curves on surviving corners only:
  // plain bevels (doLineBlend == 0), isolated flat-wall 45-deg corners (BIT_ARC45),
  // and strictly convex flat -> 2:1 -> 45-deg curves (BIT_ARC21).
  MP vec4 isSurv = vec4(greaterThan(t, vec4(0.0)));
  MP vec4 act45 = vec4(0.0);
  if (hasHiFlags)
  {
#if __VERSION__ >= 300
    act45 = isSurv * vec4(equal(iw & uvec4(244u), uvec4(36u)));
#else
    if (any(greaterThan(info, vec4(31.5))))
      act45 = isSurv * doLineBlend * (1.0 - haveShallowLine) * (1.0 - haveSteepLine) * FLAG(info, BIT_ARC45) * (1.0 - FLAG(info, BIT_LONG4));
#endif
  }
  MP vec4 actArc = isSurv * (1.0 - doLineBlend) + act45;
  MP float nArc = dot(actArc, vec4(1.0));
  if (nArc > 0.0)
  {
    float scArc = scK.x * 1.4142135623730951;
    MP vec4 rArc = mix(mix(vec4(1.0 - INV_SQRT2), vec4(1.0 - INV_SQRT2 * (1.0 + XBRZ_TIPK)), isTip), vec4(0.5), act45);
    if (nArc < 1.5)
    {
      float d1 = sdCornerArc(dot(px, actArc), dot(py, actArc), dot(rArc, actArc)) * scArc;
      d = mix(d, vec4(d1), actArc);
    }
    else
    {
      if (actArc.x > 0.5) d.x = sdCornerArc(px.x, py.x, rArc.x) * scArc;
      if (actArc.y > 0.5) d.y = sdCornerArc(px.y, py.y, rArc.y) * scArc;
      if (actArc.z > 0.5) d.z = sdCornerArc(px.z, py.z, rArc.z) * scArc;
      if (actArc.w > 0.5) d.w = sdCornerArc(px.w, py.w, rArc.w) * scArc;
    }
    t = isCut * clamp(d + 0.5, 0.0, 1.0);
  }
  if (mayArc21)
  {
#if __VERSION__ >= 300
    MP vec4 act21 = vec4(equal(iw & uvec4(164u), uvec4(164u))) * vec4(greaterThan(d, vec4(-1.0)));
#else
    MP vec4 act21 = doLineBlend * FLAG(info, BIT_LONG3) * FLAG(info, BIT_LONG4) * vec4(greaterThan(d, vec4(-1.0)));
#endif
    MP float n21 = dot(act21, vec4(1.0));
    if (n21 > 0.0)
    {
      if (n21 < 1.5)
      {
        bool isSh = dot(haveShallowLine, act21) > 0.5;
        float cpx = dot(isSh ? px : py, act21);
        float cpy = dot(isSh ? py : px, act21);
        bool isH = dot(vec4(1.0, 0.0, 1.0, 0.0), act21) > 0.5;
        vec2 sc = (isH == isSh) ? scale : scale.yx;
        float d1 = sdParab21(cpx, cpy, sc, scArea);
        d = mix(d, vec4(d1), act21);
      }
      else
      {
        vec2 sc_x = scale, sc_y = scale.yx;
        if (act21.x > 0.5) d.x = haveShallowLine.x > 0.5 ? sdParab21(px.x, py.x, sc_x, scArea) : sdParab21(py.x, px.x, sc_y, scArea);
        if (act21.y > 0.5) d.y = haveShallowLine.y > 0.5 ? sdParab21(px.y, py.y, sc_y, scArea) : sdParab21(py.y, px.y, sc_x, scArea);
        if (act21.z > 0.5) d.z = haveShallowLine.z > 0.5 ? sdParab21(px.z, py.z, sc_x, scArea) : sdParab21(py.z, px.z, sc_y, scArea);
        if (act21.w > 0.5) d.w = haveShallowLine.w > 0.5 ? sdParab21(px.w, py.w, sc_y, scArea) : sdParab21(py.w, px.w, sc_x, scArea);
      }
      t = isCut * clamp(d + 0.5, 0.0, 1.0);
    }
  }
//#crisp}

  MP vec4 ratios = t * t * (3.0 - 2.0 * t);

  // ============================================================================================
  // xBRZ: drawing the corners (0, 90, 180, 270 degrees); neighbor color is fetched only when ratio > 0
  // ============================================================================================
//#crisp{
  MP float sumR = dot(ratios, vec4(1.0));
  if (sumR <= 1e-4)
  {
    FRAG_OUT = vec4(P_CENTER, 1.0);
    return;
  }
#if __VERSION__ >= 300
  MP vec4 secondPix = vec4((iw >> 3u) & 1u);
#else
  MP vec4 secondPix = FLAG(info, BIT_SEC);
#endif
  {
    MP vec4 om = 1.0 - ratios;
    MP float keepE = (om.x * om.y) * (om.z * om.w);
    MP float maxR = max(max(ratios.x, ratios.y), max(ratios.z, ratios.w));
    MP vec4 w = ratios;
    MP float sumW = sumR;
    if (sumR > maxR + 1e-4)
    {
      // Depth-sensitive weighting when 2+ corners overlap at the same output subpixel:
      // prefer the deeper half-plane (larger signed distance d) to prevent AA fringe bleed.
#if __VERSION__ >= 300
      vec4 dAct = mix(vec4(-1e4), d, greaterThan(isCut, vec4(0.5)));
#else
      vec4 dAct = vec4(isCut.x > 0.5 ? d.x : -1e4, isCut.y > 0.5 ? d.y : -1e4, isCut.z > 0.5 ? d.z : -1e4, isCut.w > 0.5 ? d.w : -1e4);
#endif
      float dMax = max(max(dAct.x, dAct.y), max(dAct.z, dAct.w));
      MP vec4 dw = clamp(1.0 - (dMax - d), 0.0, 1.0);
      w = ratios * (dw * dw);
      sumW = dot(w, vec4(1.0));
    }
    MP float wF = w.z * (1.0 - secondPix.z) + w.y * secondPix.y;
    MP float wH = w.z * secondPix.z         + w.w * (1.0 - secondPix.w);
    MP float wB = w.y * (1.0 - secondPix.y) + w.x * secondPix.x;
    MP float wD = w.x * (1.0 - secondPix.x) + w.w * secondPix.w;
    MP vec4 posW = vec4(greaterThan(vec4(wF, wH, wB, wD), vec4(0.0)));
    MP vec3 res;
    if (dot(posW, vec4(1.0)) < 1.5)
    {
#if __VERSION__ >= 300
      ivec2 off = ivec2(int(wF > 0.0) - int(wD > 0.0), int(wH > 0.0) - int(wB > 0.0));
      res = P(off.x, off.y);
#else
      vec2 off = vec2(posW.x - posW.w, posW.y - posW.z);
      res = P(off.x, off.y);
#endif
    }
    else
    {
      MP vec3 accCol = vec3(0.0);
      if (wF > 0.0) accCol += wF * P( 1., 0.);
      if (wH > 0.0) accCol += wH * P( 0., 1.);
      if (wB > 0.0) accCol += wB * P( 0.,-1.);
      if (wD > 0.0) accCol += wD * P(-1., 0.);
      res = accCol / sumW;
    }
    if (keepE > 1e-4) res = mix(P_CENTER, res, 1.0 - keepE);
    FRAG_OUT = vec4(res, 1.0);
    return;
  }
//#crisp}
//#plain #if __VERSION__ >= 300
//#plain   MP vec4 secondPix = vec4((iw >> 3u) & 1u);
//#plain #else
//#plain   MP vec4 secondPix = FLAG(info, BIT_SEC);
//#plain #endif
//#plain   MP vec3 res = P_CENTER;
//#plain   if (ratios.z > 0.0) { vec2 bo = secondPix.z > 0.0 ? vec2( 0., 1.) : vec2( 1., 0.); res = mix(res, P(bo.x, bo.y), ratios.z); }
//#plain   if (ratios.y > 0.0) { vec2 bo = secondPix.y > 0.0 ? vec2( 1., 0.) : vec2( 0.,-1.); res = mix(res, P(bo.x, bo.y), ratios.y); }
//#plain   if (ratios.x > 0.0) { vec2 bo = secondPix.x > 0.0 ? vec2( 0.,-1.) : vec2(-1., 0.); res = mix(res, P(bo.x, bo.y), ratios.x); }
//#plain   if (ratios.w > 0.0) { vec2 bo = secondPix.w > 0.0 ? vec2(-1., 0.) : vec2( 0., 1.); res = mix(res, P(bo.x, bo.y), ratios.w); }
//#plain   FRAG_OUT = vec4(res, 1.0);
}

#endif
