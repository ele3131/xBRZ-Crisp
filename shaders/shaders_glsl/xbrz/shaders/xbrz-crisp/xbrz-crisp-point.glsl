// xBRZ crisp, point pass (OpenGL / GLES): xBRZ's decision at each point where 4 pixels meet, made once.
//
// xBRZ decides each point where 4 pixels meet once (its preprocessing) and the 4 pixels around the point
// use that decision. This pass does the same: each pixel decides the point at its bottom-right corner and
// writes the blend type of the 4 pixels there in the alpha channel, next to its own color, so pass 0 reads
// the decisions of the 4 points around a pixel with the colors it reads anyway.
// The crisp rules that decide a point (31, 36 and 46) run here too.
// Every later pass reads the image from this pass's color.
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
#pragma parameter XBRZ_DOM "xBRZ: dominant direction threshold" 3.8 1 8 0.05
#pragma parameter XBRZ_MINC "xBRZ: minimum contrast to round a corner (x/255, 0 = off)" 20 0 80 2
#pragma parameter XBRZ_DIAG "xBRZ: max color distance on the diagonal (0 = off)" 100 0 160 4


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

uniform mat4 MVPMatrix;

void main()
{
    gl_Position = MVPMatrix * VertexCoord;
    TEX0.xy = TexCoord.xy;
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

uniform COMPAT_PRECISION vec2 OutputSize;
uniform COMPAT_PRECISION vec2 TextureSize;
uniform COMPAT_PRECISION vec2 InputSize;
uniform sampler2D Texture;
COMPAT_VARYING vec4 TEX0;
#define vTexCoord TEX0.xy
#define FRAG_OUT FragColor
#ifdef PARAMETER_UNIFORM
uniform COMPAT_PRECISION float XBRZ_DOM;
uniform COMPAT_PRECISION float XBRZ_MINC;
uniform COMPAT_PRECISION float XBRZ_DIAG;
#else
#define XBRZ_DOM 3.8
#define XBRZ_MINC 20.0
#define XBRZ_DIAG 100.0
#endif

vec2 gSrcInv = vec2(0.0), gSrcMax = vec2(0.0);
#define SRC_SIZE vec4(TextureSize, gSrcInv)
// Clamp right/bottom edge to InputSize so POT-padded GL/GLES FBOs never sample padding (left/top handled by GL_CLAMP_TO_EDGE)
#define CLAMP_SRC(uv) min((uv), gSrcMax)
#define P(x,y) COMPAT_TEXTURE(Texture, CLAMP_SRC(coord + gSrcInv * vec2(x, y))).rgb

#define BLEND_NONE 0
#define BLEND_NORMAL 1
#define BLEND_DOMINANT 2
#ifndef DOM_E
#define DOM_E XBRZ_DOM
#endif
#define eq(a,b)  ((a) == (b))
#define neq(a,b) ((a) != (b))
// small epsilon on jg vs fk so exact floating-point ties don't break arbitrarily due to FMA/reassociation
const float POINT_TIE_EPS = 1e-4;

// Rec. 2020 luma weights and chroma difference scales, shared across passes
const vec3 LUMA_W = vec3(0.2627, 0.6780, 0.0593);
const float SCALE_B = 0.5 / (1.0 - 0.0593);
const float SCALE_R = 0.5 / (1.0 - 0.2627);

// Linear RGB -> YCbCr conversion so cached neighborhood texels convert once and
// subsequent squared distances reduce to dot(d, d) (6 ops vs 13 ops), luma to c.x.
vec3 toYCbCr(vec3 c)
{
  float Y = dot(c, LUMA_W);
  return vec3(Y, SCALE_B * (c.b - Y), SCALE_R * (c.r - Y));
}

float distSqY(vec3 a, vec3 b)
{
  vec3 d = a - b;
  return dot(d, d);
}

// Squared threshold in [0..255] YCbCr units, kept in [0..1.5] so GLSL ES mediump never overflows.
// Implemented as a function (not a macro) so older glslang preprocessors (RetroArch Vulkan/Slang)
// never double-expand self-referential `#define XBRZ_* global.XBRZ_*` arguments into `global.global.*`.
float SQ255(float x)
{
  float t = x / 255.0;
  return t * t;
}
// FP16-safe division guard (> 6.1e-5 smallest FP16 normal) so FTZ GPUs never produce NaN
const float SAFE_EPS = 1e-4;
// FP16-safe tie epsilon under !GL_FRAGMENT_PRECISION_HIGH (1e-5 flushes to 0 in FP16 FTZ;
// keeping 1e-5 in FP32 preserves exact parity on 183 active cut boundaries across the 55-scene suite).
#if defined(GL_ES) && !defined(GL_FRAGMENT_PRECISION_HIGH)
const float TIE_EPS = 1e-4;
float tieEps(float d) { return max(TIE_EPS, 1e-3 * d); }
#else
const float TIE_EPS = 1e-5;
float tieEps(float d) { return TIE_EPS; }
#endif

// Canonical 4-tier perceptual distance scale (YCbCr /255 units), shared across all decision passes
#define XBRZ_TIER_SAME     15.0  // indistinguishable / same flat color
#define XBRZ_TIER_TONE     20.0  // gentle shade / same tonal ramp
#define XBRZ_TIER_DISTINCT 40.0  // distinct edge / material boundary
#define XBRZ_TIER_STRONG   64.0  // high-contrast silhouette / hard outline

bool withinY255(vec3 a, vec3 b, float lim)
{
  return distSqY(a, b) < SQ255(lim);
}

bool withinEqY255(vec3 a, vec3 b, float lim)
{
  return distSqY(a, b) <= SQ255(lim);
}

// Unified geometric AA-ramp test from squared pairwise color distances (a2, b2, c2):
// returns 1.0 when the middle color projects strictly onto the segment of length sqrt(c2)
// and its exact perpendicular distance sits within min(relLim * sqrt(c2), absLim255/255).
// Exact D4-symmetric in (a2, b2) and sqrt-free (reuses squared distances already in registers).
vec4 geomRamp4(vec4 a2, vec4 b2, vec4 c2, float relLim, float absLim255)
{
  vec4 diff2 = a2 - b2;
  vec4 safeC2 = max(c2, vec4(SAFE_EPS));
  vec4 mono = vec4(lessThan(abs(diff2), c2));
  vec4 perpSq = max(vec4(0.0), 0.5 * (a2 + b2) - 0.25 * c2 - 0.25 * diff2 * (diff2 / safeC2));
  vec4 limSq = min(vec4(SQ255(absLim255)), (relLim * relLim) * c2);
  return mono * vec4(lessThanEqual(perpSq, limSq));
}
#define PY(x,y) toYCbCr(P(x, y))


// ============================================================================================
// 31. Exact ties
// ============================================================================================
// At the 2x2 around E's bottom-right point (tl = kf at (0,0), tr = kg at (1,0), bl = kj at (0,1), br = kk at (1,1)),
// all 8 side neighbors outside the 2x2 are already in registers kb..ko; only the 4 diagonal corners (-1,-1), (2,-1),
// (-1,2) and (2,2) need texture reads.
vec2 tieCont(vec3 tl, vec3 tr, vec3 kb, vec3 kc, vec3 ke, vec3 kh, vec3 ki, vec3 kl, vec3 kn, vec3 ko,
             vec3 cTL, vec3 cTR, vec3 cBL, vec3 cBR)
{
  float s1 = float(eq(cTL, tl) && neq(ke, tl) && neq(kb, tl)) + float(eq(cBR, tl) && neq(kl, tl) && neq(ko, tl));
  float s2 = float(eq(cTR, tr) && neq(kh, tr) && neq(kc, tr)) + float(eq(cBL, tr) && neq(ki, tr) && neq(kn, tr));
  return vec2(s1, s2);
}
vec2 tieHeld(vec3 tl, vec3 tr, vec3 kb, vec3 kc, vec3 ke, vec3 kh, vec3 ki, vec3 kl, vec3 kn, vec3 ko,
             vec3 cTL, vec3 cTR, vec3 cBL, vec3 cBR)
{
  float h1 = float((eq(ke, tl) || eq(kb, tl) || eq(cTL, tl)) && (eq(kl, tl) || eq(ko, tl) || eq(cBR, tl)));
  float h2 = float((eq(kh, tr) || eq(kc, tr) || eq(cTR, tr)) && (eq(ki, tr) || eq(kn, tr) || eq(cBL, tr)));
  return vec2(h1, h2);
}
vec2 tieCnt(vec3 c, vec3 tl, vec3 tr) { return vec2(float(eq(c, tl)), float(eq(c, tr))); }
// Local 4x4 color count (zero extra texture fetches beyond the 4 outer corners)
vec2 tieCount4x4(vec3 tl, vec3 tr, vec3 kb, vec3 kc, vec3 ke, vec3 kh, vec3 ki, vec3 kl, vec3 kn, vec3 ko,
                 vec3 cTL, vec3 cTR, vec3 cBL, vec3 cBR)
{
  // inner 2x2 is a checker (kf == kk == tl, kg == kj == tr, tl != tr), contributing 2 of each
  return vec2(2.0)
       + tieCnt(cTL, tl, tr) + tieCnt(kb, tl, tr) + tieCnt(kc, tl, tr) + tieCnt(cTR, tl, tr)
       + tieCnt(ke,  tl, tr) + tieCnt(kh, tl, tr) + tieCnt(ki, tl, tr) + tieCnt(kl,  tl, tr)
       + tieCnt(cBL, tl, tr) + tieCnt(kn, tl, tr) + tieCnt(ko, tl, tr) + tieCnt(cBR, tl, tr);
}

// ============================================================================================
// 36. Crossing strokes
// ============================================================================================
// Each 2x2 pixel has 2 cardinal outer neighbors (s1, s2) and 3 other outer neighbors (a1, a2 in registers kb..ko,
// plus 1 outer diagonal corner at offset diagOff).
// - thin: exactly 1 of the 5 outer neighbors matches (within lim of c1 or c2), and it is one of the 2 cardinal ones
// - mass: at least 2 of the 5 outer neighbors match c (exact), and at least 1 is one of the 2 cardinal ones
bool shadeInSq(vec3 q, vec3 c1, vec3 c2, float limSq)
{
  return min(distSqY(q, c1), distSqY(q, c2)) < limSq;
}
bool thinOuter(vec2 coord, vec3 s1, vec3 s2, vec3 a1, vec3 a2, vec2 diagOff, bool haveDiag, vec3 diagIn, vec3 c1, vec3 c2, float limSq)
{
  if (shadeInSq(s1, c1, c2, limSq) == shadeInSq(s2, c1, c2, limSq)) return false;
  if (shadeInSq(a1, c1, c2, limSq) || shadeInSq(a2, c1, c2, limSq)) return false;
  return !shadeInSq(haveDiag ? diagIn : PY(diagOff.x, diagOff.y), c1, c2, limSq);
}
bool massOuter(vec2 coord, vec3 s1, vec3 s2, vec3 a1, vec3 a2, vec2 diagOff, vec3 c)
{
  bool ms1 = eq(s1, c), ms2 = eq(s2, c);
  if (!ms1 && !ms2) return false;
  if (ms1 && ms2) return true;
  if (eq(a1, c) || eq(a2, c)) return true;
  return eq(PY(diagOff.x, diagOff.y), c);
}
#define XBRZ_X36_DARK 0.15
#define XBRZ_X36_DULL 0.6
bool crossWinCore(vec3 bg, vec3 st1, vec3 st2, float dStrokeSq)
{
  float farSq = min(distSqY(bg, st1), distSqY(bg, st2));
  if (farSq < SQ255(64.0) || dStrokeSq >= 0.25 * farSq) return false;
  // a dark outline next to a dull stroke separates two areas: it stays joined
  return !(bg.x < XBRZ_X36_DARK && max(st1.x, st2.x) < XBRZ_X36_DULL);
}

// ============================================================================================
// 46. A checkerboard keeps its squares
// ============================================================================================
// Soft parity match: q is within tolSq of same and strictly at least 2x closer to same than to opp.
bool chkSoftEq(vec3 q, vec3 same, vec3 opp, float tolSq)
{
  float ds = distSqY(q, same);
  return ds <= tolSq && ds < 0.25 * distSqY(q, opp);
}
// a) 2D interior checkerboards: 3+ of the four 2x2 blocks beside (0, 0) are in-phase checkers of c1 and c2,
//    or 2 orthogonal 2x2 blocks plus the diagonal 2x2 corner between them form a solid 4x4 exact checkerboard.
// b) 1D 2-pixel-wide checker strips: full 6-pixel axial run (bU && bD or bL && bR) bounded laterally by
//    axis-aligned walls (rejecting shifted 45-degree diagonal stripes).
bool chkQuad46(vec2 coord, float ox, float oy, vec3 c1, vec3 c2)
{
  return eq(PY(ox, oy), c1) && eq(PY(ox + 1.0, oy), c2)
      && eq(PY(ox, oy + 1.0), c2) && eq(PY(ox + 1.0, oy + 1.0), c1);
}
bool chkWallBreak46(vec2 coord, vec3 c1, vec3 c2, vec3 w, vec3 o1, vec3 o2,
                    vec2 wE1, vec2 wE2, vec2 oE1, vec2 oE2)
{
  if (!(eq(w, c1) || eq(w, c2))) return false;
  vec3 opp = eq(w, c1) ? c2 : c1;
  bool s1 = eq(o1, opp) && neq(o2, c1) && neq(o2, c2);
  bool s2 = eq(o2, opp) && neq(o1, c1) && neq(o1, c2);
  if (!s1 && !s2) return false;
  if (!eq(PY(wE1.x, wE1.y), w) || !eq(PY(wE2.x, wE2.y), w)) return false;
  vec2 oe = s1 ? oE1 : oE2;
  return eq(PY(oe.x, oe.y), opp);
}
bool chkStrip46(vec2 coord, vec3 c1, vec3 c2, bool hA, bool hB, bool hS1, bool hS2,
                bool wA, bool wB, bool wS1, bool wS2, vec3 cA, vec3 cB, vec3 s1a, vec3 s1b, vec3 s2a, vec3 s2b,
                vec2 pA0, vec2 pA1, vec2 pB0, vec2 pB1, vec2 cTL, vec2 cBL, vec2 cTR, vec2 cBR,
                out bool gotA, out bool outA, out bool gotB, out bool outB)
{
  gotA = false; outA = false; gotB = false; outB = false;
  bool sWall = (wS1 && wS2) || (wS2 && (eq(s2a, c1) || eq(s2a, c2)) && hS1) || (wS1 && (eq(s1a, c1) || eq(s1a, c2)) && hS2);
  if (hA && hB)
  {
    if (sWall
        || (wS1 && chkWallBreak46(coord, c1, c2, s1a, s2a, s2b, cTL, cBL, cTR, cBR))
        || (wS2 && chkWallBreak46(coord, c1, c2, s2a, s1a, s1b, cTR, cBR, cTL, cBL)))
    {
      vec3 a0 = PY(pA0.x, pA0.y), a1 = PY(pA1.x, pA1.y);
      bool bA2 = eq(a0, c1) && eq(a1, c2);
      gotA = true; outA = bA2;
      if (!sWall && !bA2) return false;
      vec3 b0 = PY(pB0.x, pB0.y), b1 = PY(pB1.x, pB1.y);
      bool bB2 = eq(b0, c2) && eq(b1, c1);
      gotB = true; outB = bB2;
      if (bA2 && bB2) return true;
      if (sWall && ((bA2 && eq(b0, b1) && neq(b0, c1) && neq(b0, c2))
                 || (bB2 && eq(a0, a1) && neq(a0, c1) && neq(a0, c2))))
        return true;
    }
    return false;
  }
  if (!sWall) return false;
  bool useA = hA && wB && neq(cB, c1) && neq(cB, c2);
  bool useB = !useA && hB && wA && neq(cA, c1) && neq(cA, c2);
  if (!useA && !useB) return false;
  vec3 cEnd = useA ? cB : cA;
  vec2 e0 = useA ? cBL : cTL, e1 = useA ? cBR : cTR;
  vec2 q0 = useA ? pA0 : pB0, q1 = useA ? pA1 : pB1;
  return eq(PY(e0.x, e0.y), cEnd) && eq(PY(e1.x, e1.y), cEnd)
      && eq(PY(q0.x, q0.y), useA ? c1 : c2) && eq(PY(q1.x, q1.y), useA ? c2 : c1);
}
bool checker46(vec2 coord, vec3 c1, vec3 c2, vec3 kb, vec3 kc, vec3 ke, vec3 kh, vec3 ki, vec3 kl, vec3 kn, vec3 ko)
{
  bool hL = eq(ke, c2) && eq(ki, c1);
  bool hR = eq(kh, c1) && eq(kl, c2);
  bool hU = eq(kb, c2) && eq(kc, c1);
  bool hD = eq(kn, c1) && eq(ko, c2);
  if (!(hL || hR || hU || hD)) return false;
  bool wL = eq(ke, ki), wR = eq(kh, kl), wU = eq(kb, kc), wD = eq(kn, ko);
  bool gotU = false, cU = false, gotD = false, cD = false;
  if ((hU || hD) && chkStrip46(coord, c1, c2, hU, hD, hL, hR, wU, wD, wL, wR, kb, kn, ke, ki, kh, kl,
                               vec2(0.0, -2.0), vec2(1.0, -2.0), vec2(0.0, 3.0), vec2(1.0, 3.0),
                               vec2(-1.0, -1.0), vec2(-1.0, 2.0), vec2(2.0, -1.0), vec2(2.0, 2.0),
                               gotU, cU, gotD, cD))
    return true;
  bool gotL = false, cL = false, gotR = false, cR = false;
  if ((hL || hR) && chkStrip46(coord, c1, c2, hL, hR, hU, hD, wL, wR, wU, wD, ke, kh, kb, kc, kn, ko,
                               vec2(-2.0, 0.0), vec2(-2.0, 1.0), vec2(3.0, 0.0), vec2(3.0, 1.0),
                               vec2(-1.0, -1.0), vec2(2.0, -1.0), vec2(-1.0, 2.0), vec2(2.0, 2.0),
                               gotL, cL, gotR, cR))
    return true;
  if (!((hU || hD) && (hL || hR))) return false;
  bool bL = gotL ? cL : (hL && eq(PY(-2.0, 0.0), c1) && eq(PY(-2.0, 1.0), c2));
  bool bR = gotR ? cR : (hR && eq(PY( 3.0, 0.0), c2) && eq(PY( 3.0, 1.0), c1));
  if (!bL && !bR) return false;
  bool bU = gotU ? cU : (hU && eq(PY( 0.0,-2.0), c1) && eq(PY( 1.0,-2.0), c2));
  bool bD = gotD ? cD : (hD && eq(PY( 0.0, 3.0), c2) && eq(PY( 1.0, 3.0), c1));
  if (!bU && !bD) return false;
  if (int(bL) + int(bR) + int(bU) + int(bD) >= 3) return true;
  // Exactly 2 orthogonal 2x2 blocks match: accept if the diagonal 2x2 between them completes an exact 4x4 checker
  return chkQuad46(coord, bL ? -2.0 : 2.0, bU ? -2.0 : 2.0, c1, c2);
}
vec2 meshTolGap(float edgeSq) { float t = min(SQ255(26.0), 0.08 * edgeSq); return vec2(t, max(SQ255(72.0), 4.0 * t)); }
bool meshPair46(vec3 m, vec3 o, vec3 pM, float tolSq, float gapSq) { return distSqY(m, pM) <= tolSq && distSqY(o, pM) >= gapSq; }
bool meshWall46(vec3 w0, vec3 w1, vec3 pM, vec3 oA, vec3 oB, float tolSq, float gapSq)
{
  if (!eq(w0, w1)) return false;
  float dw = distSqY(w0, pM);
  return dw <= tolSq || (dw >= gapSq && neq(w0, oA) && neq(w0, oB));
}
void meshStep46(vec2 coord, bool h, vec2 pm, vec2 po, vec3 pM, vec3 oA, vec3 oB, float tolSq, float gapSq, out bool b, out bool e)
{
  b = false; e = false;
  if (!h) return;
  vec3 qm = PY(pm.x, pm.y), qo = PY(po.x, po.y);
  b = meshPair46(qm, qo, pM, tolSq, gapSq);
  e = b || meshWall46(qm, qo, pM, oA, oB, tolSq, gapSq);
}
bool meshFlankStroke46(vec2 coord, vec3 oS, vec3 oOpp, vec3 oD1, vec3 oD2, vec3 oN1, vec3 oN2, vec2 pcFar, inout vec3 qFar, inout bool haveFar, float tolSq)
{
  if (distSqY(oD1, oS) > tolSq || distSqY(oD2, oS) > tolSq) return false;
  if (min(min(distSqY(oOpp, oS), distSqY(oN1, oS)), distSqY(oN2, oS)) < SQ255(54.0)) return false;
  if (!haveFar) { qFar = PY(pcFar.x, pcFar.y); haveFar = true; }
  if (distSqY(qFar, oS) < SQ255(54.0)) return false;
  vec2 pS = step(vec2(0.5), pcFar);
  vec2 dS = 2.0 * (pcFar - pS);
  vec2 pe1 = pS + vec2(-dS.y, dS.x), pe2 = pS - vec2(-dS.y, dS.x);
  return distSqY(PY(pe1.x, pe1.y), oS) <= tolSq || distSqY(PY(pe2.x, pe2.y), oS) <= tolSq;
}
bool meshQuad46(vec2 coord, float ox, float oy, vec3 pM, float tolSq, float gapSq, bool flip)
{
  vec3 q00 = PY(ox, oy), q10 = PY(ox + 1.0, oy), q01 = PY(ox, oy + 1.0), q11 = PY(ox + 1.0, oy + 1.0);
  if (!flip) return meshPair46(q00, q10, pM, tolSq, gapSq) && meshPair46(q11, q01, pM, tolSq, gapSq);
  return meshPair46(q10, q00, pM, tolSq, gapSq) && meshPair46(q01, q11, pM, tolSq, gapSq);
}
bool meshCornerOk46(vec2 coord, vec2 p, bool hA, bool hB, bool wA, bool wB, vec3 mA, vec3 mB, vec3 pM, float tolSq, float gapSq, bool isMeshSlot, bool strictNonMesh, inout vec3 qOut, inout bool haveOut)
{
  if (hA && hB)
  {
    if (!isMeshSlot && !strictNonMesh) return true;
    qOut = PY(p.x, p.y); haveOut = true;
    return isMeshSlot ? (distSqY(qOut, pM) <= tolSq) : (distSqY(qOut, pM) >= gapSq);
  }
  if (wA && hB) { qOut = PY(p.x, p.y); haveOut = true; return eq(qOut, mA); }
  if (wB && hA) { qOut = PY(p.x, p.y); haveOut = true; return eq(qOut, mB); }
  if (wA && wB && eq(mA, mB)) { qOut = PY(p.x, p.y); haveOut = true; return eq(qOut, mA); }
  return true;
}
bool meshParity46(vec2 coord, vec3 cA, vec3 cB, vec3 oA, vec3 oB, float tolSq, float gapSq,
                  vec3 mH1, vec3 oH1, vec3 mH2, vec3 oH2, vec3 mV1, vec3 oV1, vec3 mV2, vec3 oV2,
                  vec2 pmH1, vec2 poH1, vec2 pmH2, vec2 poH2, vec2 pmV1, vec2 poV1, vec2 pmV2, vec2 poV2,
                  vec2 pcA, vec2 pcB)
{
  vec3 pM = 0.5 * (cA + cB);
  bool hH1 = meshPair46(mH1, oH1, pM, tolSq, gapSq), hH2 = meshPair46(mH2, oH2, pM, tolSq, gapSq);
  if (!hH1 && !hH2) return false;
  bool hV1 = meshPair46(mV1, oV1, pM, tolSq, gapSq), hV2 = meshPair46(mV2, oV2, pM, tolSq, gapSq);
  if (!hV1 && !hV2) return false;
  // Zero-fetch early-out: every side must be either mesh (h*) or a solid wall (w*).
  bool wH1 = !hH1 && meshWall46(mH1, oH1, pM, oA, oB, tolSq, gapSq);
  bool wH2 = !hH2 && meshWall46(mH2, oH2, pM, oA, oB, tolSq, gapSq);
  if (!(hH1 || wH1) || !(hH2 || wH2)) return false;
  bool wV1 = !hV1 && meshWall46(mV1, oV1, pM, oA, oB, tolSq, gapSq);
  bool wV2 = !hV2 && meshWall46(mV2, oV2, pM, oA, oB, tolSq, gapSq);
  if (!(hV1 || wV1) || !(hV2 || wV2)) return false;
  bool bH1, bH2, bV1, bV2, eH1, eH2, eV1, eV2;
  meshStep46(coord, hH1, pmH1, poH1, pM, oA, oB, tolSq, gapSq, bH1, eH1);
  meshStep46(coord, hH2, pmH2, poH2, pM, oA, oB, tolSq, gapSq, bH2, eH2);
  if (!((eH1 && eH2) || (bH1 && wH2) || (bH2 && wH1))) return false;
  meshStep46(coord, hV1, pmV1, poV1, pM, oA, oB, tolSq, gapSq, bV1, eV1);
  meshStep46(coord, hV2, pmV2, poV2, pM, oA, oB, tolSq, gapSq, bV2, eV2);
  if (!((eV1 && eV2) || (bV1 && wV2) || (bV2 && wV1))) return false;
  bool wide = (bH1 && bH2) || (bV1 && bV2);
  if (!wide)
  {
    if (!((bH1 || bH2) && (bV1 || bV2))) return false;
    float qx = bH1 ? (pmH1.x < 0.0 ? -2.0 : 2.0) : (pmH2.x < 0.0 ? -2.0 : 2.0);
    if (!meshQuad46(coord, qx, bV1 ? -2.0 : 2.0, pM, tolSq, gapSq, pmH1.x > 0.0)) return false;
  }
  vec2 pm11 = vec2(pmH1.x > 0.0 ? 2.0 : -1.0, -1.0), pm22 = vec2(pmH2.x > 0.0 ? 2.0 : -1.0, 2.0);
  vec3 qTmp = vec3(0.0), qA = vec3(0.0), qB = vec3(0.0);
  bool haveTmp = false, haveA = false, haveB = false;
  if (!meshCornerOk46(coord, pm11, hH1, hV1, wH1, wV1, mH1, mV1, pM, tolSq, gapSq, true,  !wide, qTmp, haveTmp)
   || !meshCornerOk46(coord, pm22, hH2, hV2, wH2, wV2, mH2, mV2, pM, tolSq, gapSq, true,  !wide, qTmp, haveTmp)
   || !meshCornerOk46(coord, pcA,  hH2, hV1, wH2, wV1, mH2, mV1, pM, tolSq, gapSq, false, !wide, qA,   haveA)
   || !meshCornerOk46(coord, pcB,  hH1, hV2, wH1, wV2, mH1, mV2, pM, tolSq, gapSq, false, !wide, qB,   haveB))
    return false;
  if (distSqY(oA, oB) <= tolSq)
  {
    vec3 pO = 0.5 * (oA + oB);
    if (min(min(distSqY(oH1, pO), distSqY(oH2, pO)), min(distSqY(oV1, pO), distSqY(oV2, pO))) >= SQ255(54.0))
    {
      if (!haveA) { qA = PY(pcA.x, pcA.y); haveA = true; }
      if (distSqY(qA, pO) <= tolSq) return false;
      if (!haveB) { qB = PY(pcB.x, pcB.y); haveB = true; }
      if (distSqY(qB, pO) <= tolSq) return false;
    }
  }
  return !(meshFlankStroke46(coord, oA, oB, oH2, oV1, oH1, oV2, pcA, qA, haveA, tolSq)
        || meshFlankStroke46(coord, oB, oA, oH1, oV2, oH2, oV1, pcB, qB, haveB, tolSq));
}
// d) Shaded / gradient 2D checkerboards and high-contrast 1-parity 50% mesh-transparency overlays.
bool checkerShaded46(vec2 coord, vec3 kf, vec3 kg, vec3 kj, vec3 kk, float d0, float d1, float dFG, float dFJ,
                     vec3 kb, vec3 kc, vec3 ke, vec3 kh, vec3 ki, vec3 kl, vec3 kn, vec3 ko)
{
  float minEdgeSq = min(min(dFG, dFJ), min(distSqY(kk, kg), distSqY(kk, kj)));
  if (minEdgeSq < SQ255(30.0) || min(d0, d1) >= 0.18 * minEdgeSq) return false;
  if (max(d0, d1) < 0.18 * minEdgeSq)
  {
    vec3 p0 = 0.5 * (kf + kk), p1 = 0.5 * (kg + kj);
    float tolSq = 0.18 * distSqY(p0, p1);
    bool hL = chkSoftEq(ke, p1, p0, tolSq) && chkSoftEq(ki, p0, p1, tolSq);
    bool hR = chkSoftEq(kh, p0, p1, tolSq) && chkSoftEq(kl, p1, p0, tolSq);
    bool hU = chkSoftEq(kb, p1, p0, tolSq) && chkSoftEq(kc, p0, p1, tolSq);
    bool hD = chkSoftEq(kn, p0, p1, tolSq) && chkSoftEq(ko, p1, p0, tolSq);
    int rem = int(hL) + int(hR) + int(hU) + int(hD);
    if (rem >= 3)
    {
      int ok = 0;
      if (hL) { if (chkSoftEq(PY(-2.0, 0.0), p0, p1, tolSq) && chkSoftEq(PY(-2.0, 1.0), p1, p0, tolSq)) ok++; rem--; }
      if (ok + rem >= 3 && hR) { if (chkSoftEq(PY( 3.0, 0.0), p1, p0, tolSq) && chkSoftEq(PY( 3.0, 1.0), p0, p1, tolSq)) ok++; rem--; }
      if (ok + rem >= 3 && hU) { if (chkSoftEq(PY( 0.0,-2.0), p0, p1, tolSq) && chkSoftEq(PY( 1.0,-2.0), p1, p0, tolSq)) ok++; rem--; }
      if (ok >= 3) return true;
      if (ok + rem >= 3 && hD && chkSoftEq(PY( 0.0, 3.0), p1, p0, tolSq) && chkSoftEq(PY( 1.0, 3.0), p0, p1, tolSq)) ok++;
      if (ok >= 3) return true;
    }
  }
  if (minEdgeSq < SQ255(72.0)) return false;
  vec2 tg = meshTolGap(minEdgeSq);
  if (min(d0, d1) > tg.x) return false;
  if (d0 <= tg.x && meshParity46(coord, kf, kk, kg, kj, tg.x, tg.y,
                                 ki, ke, kh, kl, kc, kb, kn, ko,
                                 vec2(-2.0, 0.0), vec2(-2.0, 1.0), vec2(3.0, 1.0), vec2(3.0, 0.0),
                                 vec2(0.0, -2.0), vec2(1.0, -2.0), vec2(1.0, 3.0), vec2(0.0, 3.0),
                                 vec2(2.0, -1.0), vec2(-1.0, 2.0)))
    return true;
  if (d1 <= tg.x && meshParity46(coord, kg, kj, kf, kk, tg.x, tg.y,
                                 kl, kh, ke, ki, kb, kc, ko, kn,
                                 vec2(3.0, 0.0), vec2(3.0, 1.0), vec2(-2.0, 1.0), vec2(-2.0, 0.0),
                                 vec2(1.0, -2.0), vec2(0.0, -2.0), vec2(0.0, 3.0), vec2(1.0, 3.0),
                                 vec2(-1.0, -1.0), vec2(2.0, 2.0)))
    return true;
  return false;
}
// e) Shaded / gradient 1D periodic checkerboard strips (period-2 within each row/column, anti-phase between
//    the two adjacent rows/columns, so a perpendicular gradient across rows never breaks the checkerboard).
bool chkInPhase46(vec3 a0, vec3 a1, vec3 v, float dV)
{
  float dA = distSqY(a0, a1);
  if (dA < SQ255(14.0)) return false;
  float dp = dot(a0 - a1, v);
  return dp > 0.0 && dp * dp > 0.35 * dA * dV;
}
bool antiPhase1D(vec3 v0, vec3 v1, float d0, float d1)
{
  float dp = dot(v0, v1);
  if (dp < 0.0 && dp * dp > 0.35 * d0 * d1) return true;
  float dpc = dot(v0.yz, v1.yz);
  if (dpc >= 0.0) return false;
  float c0 = dot(v0.yz, v0.yz), c1 = dot(v1.yz, v1.yz);
  return min(c0, c1) >= SQ255(12.0) && dpc * dpc > 0.70 * c0 * c1;
}
bool chkStrip1DDir46(vec2 coord, vec3 r0m1, vec3 r00, vec3 r01, vec3 r02,
                     vec3 r1m1, vec3 r10, vec3 r11, vec3 r12,
                     vec3 o00, vec3 o01, vec3 o10, vec3 o11,
                     vec3 v0, vec3 v1, float d0, float d1, vec2 p0L, vec2 p0R, vec2 p1L, vec2 p1R, vec2 axis)
{
  // Check in-register left (-1) and right (+2) period-2 steps first (zero fetches, rejects ~95%+ non-periodic pixels)
  float c0L = distSqY(r0m1, r00), c1L = distSqY(r1m1, r10);
  float c0R = distSqY(r01, r02),  c1R = distSqY(r11, r12);
  float d0O = distSqY(r0m1, r01), d1O = distSqY(r1m1, r11);
  float d0E = distSqY(r00, r02),  d1E = distSqY(r10, r12);
  bool okL = min(c0L, c1L) >= SQ255(14.0)
          && d0O <= min(SQ255(18.0), 0.36 * min(d0, c0L))
          && d1O <= min(SQ255(18.0), 0.36 * min(d1, c1L));
  bool okR = min(c0R, c1R) >= SQ255(14.0)
          && d0E <= min(SQ255(18.0), 0.36 * min(d0, c0R))
          && d1E <= min(SQ255(18.0), 0.36 * min(d1, c1R));
  float minStep4 = min(min(c0L, c1L), min(c0R, c1R));
  bool c4ok = minStep4 >= SQ255(14.0);
  bool mA4 = c4ok && d0E <= SQ255(6.0) && d1O <= SQ255(6.0);
  bool mB4 = c4ok && d0O <= SQ255(6.0) && d1E <= SQ255(6.0);
  if (!okL && !okR && !mA4 && !mB4) return false;
  bool p1A4 = false, p1B4 = false;
  bool oA0m = false, oA1m = false, oB0m = false, oB1m = false;
  bool oA0e = false, oA1e = false, oB0e = false, oB1e = false;
  bool p1A4_hc = false, p1B4_hc = false, p1A4_ex = false, p1B4_ex = false;
  if (mA4 || mB4)
  {
    bool aM = mA4 && distSqY(r00, r11) <= SQ255(36.0);
    bool bM = mB4 && distSqY(r01, r10) <= SQ255(36.0);
    p1A4 = aM && max(d0O, d1E) <= SQ255(32.0);
    p1B4 = bM && max(d0E, d1O) <= SQ255(32.0);
    // Tier 2 high-contrast 1-parity 50% mesh (>=54/255) or exact-color 2D 1-parity mesh (eq(m,M), max>=72/255)
    if (aM || bM)
    {
      if (min(min(d0, d1), minStep4) >= SQ255(54.0))
      {
        float dp1b = dot(v0, v1);
        if (dp1b < 0.0 && dp1b * dp1b > 0.35 * d0 * d1)
        {
          if (aM)
          {
            oA0m = distSqY(o01, r00) <= SQ255(36.0) && distSqY(o00, r00) >= SQ255(14.0);
            oA1m = distSqY(o10, r11) <= SQ255(36.0) && distSqY(o11, r11) >= SQ255(14.0);
            p1A4_hc = (oA0m || oA1m) && (oA0m || (eq(o00, o01) && distSqY(o00, r00) >= SQ255(18.0)))
                                     && (oA1m || (eq(o10, o11) && distSqY(o10, r11) >= SQ255(18.0)));
          }
          if (bM)
          {
            oB0m = distSqY(o00, r01) <= SQ255(36.0) && distSqY(o01, r01) >= SQ255(14.0);
            oB1m = distSqY(o11, r10) <= SQ255(36.0) && distSqY(o10, r10) >= SQ255(14.0);
            p1B4_hc = (oB0m || oB1m) && (oB0m || (eq(o00, o01) && distSqY(o00, r01) >= SQ255(18.0)))
                                     && (oB1m || (eq(o10, o11) && distSqY(o10, r10) >= SQ255(18.0)));
          }
        }
      }
      if (max(d0, d1) >= SQ255(72.0))
      {
        if (aM && eq(r00, r11) && eq(r00, r02) && eq(r00, r1m1))
        {
          oA0e = eq(o01, r00) && distSqY(o00, r00) >= SQ255(14.0);
          oA1e = eq(o10, r00) && distSqY(o11, r00) >= SQ255(14.0);
          bool wA0 = eq(o00, o01) && min(distSqY(o00, r00), min(distSqY(o00, r01), distSqY(o00, r10))) >= SQ255(18.0);
          bool wA1 = eq(o10, o11) && min(distSqY(o10, r00), min(distSqY(o10, r01), distSqY(o10, r10))) >= SQ255(18.0);
          p1A4_ex = (oA0e || oA1e) && (oA0e || wA0) && (oA1e || wA1);
        }
        if (bM && eq(r01, r10) && eq(r01, r0m1) && eq(r01, r12))
        {
          oB0e = eq(o00, r01) && distSqY(o01, r01) >= SQ255(14.0);
          oB1e = eq(o11, r01) && distSqY(o10, r01) >= SQ255(14.0);
          bool wB0 = eq(o00, o01) && min(distSqY(o00, r01), min(distSqY(o00, r00), distSqY(o00, r11))) >= SQ255(18.0);
          bool wB1 = eq(o10, o11) && min(distSqY(o10, r01), min(distSqY(o10, r00), distSqY(o10, r11))) >= SQ255(18.0);
          p1B4_ex = (oB0e || oB1e) && (oB0e || wB0) && (oB1e || wB1);
        }
      }
    }
  }
  if (!okL && !okR && !p1A4 && !p1B4 && !p1A4_hc && !p1B4_hc && !p1A4_ex && !p1B4_ex) return false;
  if (chkInPhase46(o00, o01, v0, d0) || chkInPhase46(o10, o11, v1, d1)) return false;
  // Reject 3-color zig-zag waves (solid region A beside A/B row + solid region C beside B/C row)
  if (eq(o00, o01) && eq(o10, o11) && (eq(o00, r00) || eq(o00, r01)) && (eq(o10, r10) || eq(o10, r11)))
    return false;
  bool haveQL = false, haveQR = false;
  vec3 q0L = vec3(0.0), q1L = vec3(0.0), q0R = vec3(0.0), q1R = vec3(0.0);
  float c0LL = 0.0, c1LL = 0.0, c0RR = 0.0, c1RR = 0.0;
  if (okL && okR)
  {
    float c0 = min(d0, min(c0L, c0R)), c1 = min(d1, min(c1L, c1R));
    if (max(c0, c1) >= SQ255(20.0))
    {
      q0L = PY(p0L.x, p0L.y); q1L = PY(p1L.x, p1L.y); haveQL = true;
      c0LL = distSqY(q0L, r0m1); c1LL = distSqY(q1L, r1m1);
      bool okLL = min(c0LL, c1LL) >= SQ255(14.0)
               && distSqY(q0L, r00) <= min(SQ255(18.0), 0.36 * min(c0, c0LL))
               && distSqY(q1L, r10) <= min(SQ255(18.0), 0.36 * min(c1, c1LL));
      bool wallLL = !okLL && eq(q0L, q1L) && min(c0LL, c1LL) >= SQ255(14.0);
      if (okLL || wallLL)
      {
        q0R = PY(p0R.x, p0R.y); q1R = PY(p1R.x, p1R.y); haveQR = true;
        c0RR = distSqY(r02, q0R); c1RR = distSqY(r12, q1R);
        bool okRR = min(c0RR, c1RR) >= SQ255(14.0)
                 && distSqY(r01, q0R) <= min(SQ255(18.0), 0.36 * min(c0, c0RR))
                 && distSqY(r11, q1R) <= min(SQ255(18.0), 0.36 * min(c1, c1RR));
        bool wallRR = !okRR && eq(q0R, q1R) && min(c0RR, c1RR) >= SQ255(14.0);
        if (okLL && okRR) return true;
        // Wall-capped 5-column strip: wall at -2 (or +3) with 5 confirmed period-2 columns to the other side
        if (wallLL && okRR) return true;
        if (wallRR && okLL) return true;
      }
    }
  }
  // 1-parity shaded 50% mesh over smooth drifting background (P1A) or high-contrast/exact-M 2D-coherent background (P1B)
  if (p1A4 || p1B4 || p1A4_hc || p1B4_hc || p1A4_ex || p1B4_ex)
  {
    if (!haveQL) { q0L = PY(p0L.x, p0L.y); q1L = PY(p1L.x, p1L.y); haveQL = true; c0LL = distSqY(q0L, r0m1); c1LL = distSqY(q1L, r1m1); }
    if (min(c0LL, c1LL) >= SQ255(14.0))
    {
      if (!haveQR) { q0R = PY(p0R.x, p0R.y); q1R = PY(p1R.x, p1R.y); haveQR = true; c0RR = distSqY(r02, q0R); c1RR = distSqY(r12, q1R); }
      if (min(c0RR, c1RR) >= SQ255(14.0))
      {
        float dL0 = distSqY(q0L, r00), dL1 = distSqY(q1L, r10);
        float dR0 = distSqY(r01, q0R), dR1 = distSqY(r11, q1R);
        if (p1A4 && dL0 <= SQ255(6.0) && dR1 <= SQ255(6.0) && max(dR0, dL1) <= SQ255(32.0)) return true;
        if (p1B4 && dR0 <= SQ255(6.0) && dL1 <= SQ255(6.0) && max(dL0, dR1) <= SQ255(32.0)) return true;
        bool wLL = eq(q0L, q1L), wRR = eq(q0R, q1R);
        bool hcEnd = (p1A4_hc || p1B4_hc) && min(min(c0LL, c1LL), min(c0RR, c1RR)) >= SQ255(54.0);
        bool hitA = hcEnd && p1A4_hc && ((dL0 <= SQ255(6.0) && dR1 <= SQ255(6.0))
                                      || (wLL && dR1 <= SQ255(6.0)) || (wRR && dL0 <= SQ255(6.0)));
        bool hitB = hcEnd && p1B4_hc && ((dR0 <= SQ255(6.0) && dL1 <= SQ255(6.0))
                                      || (wLL && dR0 <= SQ255(6.0)) || (wRR && dL1 <= SQ255(6.0)));
        bool hitA_ex = false, hitB_ex = false;
        if (p1A4_ex)
        {
          bool lM = eq(q0L, r00) && distSqY(q1L, r00) >= SQ255(14.0);
          bool rM = eq(q1R, r00) && distSqY(q0R, r00) >= SQ255(14.0);
          bool lW = !lM && wLL && min(distSqY(q0L, r00), min(distSqY(q0L, r01), distSqY(q0L, r10))) >= SQ255(18.0);
          bool rW = !rM && wRR && min(distSqY(q0R, r00), min(distSqY(q0R, r01), distSqY(q0R, r10))) >= SQ255(18.0);
          hitA_ex = (lM && rM) || (lM && rW) || (rM && lW);
        }
        if (p1B4_ex)
        {
          bool lM = eq(q1L, r01) && distSqY(q0L, r01) >= SQ255(14.0);
          bool rM = eq(q0R, r01) && distSqY(q1R, r01) >= SQ255(14.0);
          bool lW = !lM && wLL && min(distSqY(q0L, r01), min(distSqY(q0L, r00), distSqY(q0L, r11))) >= SQ255(18.0);
          bool rW = !rM && wRR && min(distSqY(q0R, r01), min(distSqY(q0R, r00), distSqY(q0R, r11))) >= SQ255(18.0);
          hitB_ex = (lM && rM) || (lM && rW) || (rM && lW);
        }
        if (hitA || hitB || hitA_ex || hitB_ex)
        {
          // Confirm 4-column lateral 2D mesh/wall coherence (rejects organic 2-col foliage like sf2_flowers)
          vec2 perp = vec2(axis.y, axis.x);
          vec2 pO0L = -axis - perp, pO0R = 2.0 * axis - perp;
          vec2 pO1L = -axis + 2.0 * perp, pO1R = 2.0 * axis + 2.0 * perp;
          vec3 o0m1 = PY(pO0L.x, pO0L.y), o02 = PY(pO0R.x, pO0R.y);
          vec3 o1m1 = PY(pO1L.x, pO1L.y), o12 = PY(pO1R.x, pO1R.y);
          if (hitA)
          {
            bool o0m4 = oA0m && distSqY(o0m1, r00) <= SQ255(36.0) && distSqY(o02, r00) >= SQ255(14.0);
            bool o0w4 = !oA0m && eq(o0m1, o00) && eq(o02, o00);
            bool o1m4 = oA1m && distSqY(o12, r11) <= SQ255(36.0) && distSqY(o1m1, r11) >= SQ255(14.0);
            bool o1w4 = !oA1m && eq(o1m1, o10) && eq(o12, o10);
            if ((o0m4 || o0w4) && (o1m4 || o1w4) && (o0m4 || o1m4)) return true;
          }
          if (hitB)
          {
            bool o0m4 = oB0m && distSqY(o02, r01) <= SQ255(36.0) && distSqY(o0m1, r01) >= SQ255(14.0);
            bool o0w4 = !oB0m && eq(o0m1, o00) && eq(o02, o00);
            bool o1m4 = oB1m && distSqY(o1m1, r10) <= SQ255(36.0) && distSqY(o12, r10) >= SQ255(14.0);
            bool o1w4 = !oB1m && eq(o1m1, o10) && eq(o12, o10);
            if ((o0m4 || o0w4) && (o1m4 || o1w4) && (o0m4 || o1m4)) return true;
          }
          if (hitA_ex)
          {
            bool o0m4 = oA0e && eq(o0m1, r00) && distSqY(o02, r00) >= SQ255(14.0);
            bool o0w4 = !oA0e && eq(o0m1, o00) && eq(o02, o00);
            bool o1m4 = oA1e && eq(o12, r00) && distSqY(o1m1, r00) >= SQ255(14.0);
            bool o1w4 = !oA1e && eq(o1m1, o10) && eq(o12, o10);
            if ((o0m4 || o0w4) && (o1m4 || o1w4) && (o0m4 || o1m4)) return true;
          }
          if (hitB_ex)
          {
            bool o0m4 = oB0e && eq(o02, r01) && distSqY(o0m1, r01) >= SQ255(14.0);
            bool o0w4 = !oB0e && eq(o0m1, o00) && eq(o02, o00);
            bool o1m4 = oB1e && eq(o1m1, r01) && distSqY(o12, r01) >= SQ255(14.0);
            bool o1w4 = !oB1e && eq(o1m1, o10) && eq(o12, o10);
            if ((o0m4 || o0w4) && (o1m4 || o1w4) && (o0m4 || o1m4)) return true;
          }
        }
      }
    }
  }
  // Wall immediately at -1 (eq(r0m1, r1m1)) or +2 (eq(r02, r12)): require 5 confirmed period-2 columns to the other side
  if (okR && !okL && eq(r0m1, r1m1) && min(c0L, c1L) >= SQ255(14.0))
  {
    float c0 = min(d0, c0R), c1 = min(d1, c1R);
    if (!haveQR) { q0R = PY(p0R.x, p0R.y); q1R = PY(p1R.x, p1R.y); c0RR = distSqY(r02, q0R); c1RR = distSqY(r12, q1R); }
    if (min(c0RR, c1RR) < SQ255(14.0)) return false;
    if (distSqY(r01, q0R) > min(SQ255(18.0), 0.36 * min(c0, c0RR))) return false;
    if (distSqY(r11, q1R) > min(SQ255(18.0), 0.36 * min(c1, c1RR))) return false;
    vec3 q0R2 = PY(p0R.x + axis.x, p0R.y + axis.y), q1R2 = PY(p1R.x + axis.x, p1R.y + axis.y);
    float c0R2 = distSqY(q0R, q0R2), c1R2 = distSqY(q1R, q1R2);
    if (min(c0R2, c1R2) < SQ255(14.0)) return false;
    return distSqY(r02, q0R2) <= min(SQ255(18.0), 0.36 * min(min(c0, c0RR), c0R2))
        && distSqY(r12, q1R2) <= min(SQ255(18.0), 0.36 * min(min(c1, c1RR), c1R2));
  }
  if (okL && !okR && eq(r02, r12) && min(c0R, c1R) >= SQ255(14.0))
  {
    float c0 = min(d0, c0L), c1 = min(d1, c1L);
    if (!haveQL) { q0L = PY(p0L.x, p0L.y); q1L = PY(p1L.x, p1L.y); c0LL = distSqY(q0L, r0m1); c1LL = distSqY(q1L, r1m1); }
    if (min(c0LL, c1LL) < SQ255(14.0)) return false;
    if (distSqY(q0L, r00) > min(SQ255(18.0), 0.36 * min(c0, c0LL))) return false;
    if (distSqY(q1L, r10) > min(SQ255(18.0), 0.36 * min(c1, c1LL))) return false;
    vec3 q0L2 = PY(p0L.x - axis.x, p0L.y - axis.y), q1L2 = PY(p1L.x - axis.x, p1L.y - axis.y);
    float c0L2 = distSqY(q0L2, q0L), c1L2 = distSqY(q1L2, q1L);
    if (min(c0L2, c1L2) < SQ255(14.0)) return false;
    return distSqY(q0L2, r0m1) <= min(SQ255(18.0), 0.36 * min(min(c0, c0LL), c0L2))
        && distSqY(q1L2, r1m1) <= min(SQ255(18.0), 0.36 * min(min(c1, c1LL), c1L2));
  }
  return false;
}
bool chkStrip1D46(vec2 coord, vec3 kb, vec3 kc, vec3 ke, vec3 kf, vec3 kg, vec3 kh,
                  vec3 ki, vec3 kj, vec3 kk, vec3 kl, vec3 kn, vec3 ko, float dFG, float dFJ)
{
  if (dFG >= SQ255(14.0))
  {
    float dJK = distSqY(kj, kk);
    if (dJK >= SQ255(14.0) && max(dFG, dJK) >= SQ255(20.0))
    {
      vec3 v0 = kf - kg, v1 = kj - kk;
      if (antiPhase1D(v0, v1, dFG, dJK)
          && chkStrip1DDir46(coord, ke, kf, kg, kh, ki, kj, kk, kl, kb, kc, kn, ko, v0, v1, dFG, dJK,
                             vec2(-2.0, 0.0), vec2(3.0, 0.0), vec2(-2.0, 1.0), vec2(3.0, 1.0), vec2(1.0, 0.0)))
        return true;
    }
  }
  if (dFJ >= SQ255(14.0))
  {
    float dGK = distSqY(kg, kk);
    if (dGK >= SQ255(14.0) && max(dFJ, dGK) >= SQ255(20.0))
    {
      vec3 v0 = kf - kj, v1 = kg - kk;
      if (antiPhase1D(v0, v1, dFJ, dGK)
          && chkStrip1DDir46(coord, kb, kf, kj, kn, kc, kg, kk, ko, ke, ki, kh, kl, v0, v1, dFJ, dGK,
                             vec2(0.0, -2.0), vec2(0.0, 3.0), vec2(1.0, -2.0), vec2(1.0, 3.0), vec2(0.0, 1.0)))
        return true;
    }
  }
  return false;
}
// Shaded 1D period-2 anti-phase checker strip (6x2, 5x2 wall-capped, or 1-parity smooth) bordering a 4px exact solid wall.
bool chkEdgeStrip1D46(vec2 coord, vec3 w, vec3 r0m1, vec3 r00, vec3 r01, vec3 r02,
                      vec3 r10, vec3 r11, vec2 p0L, vec2 p0R, vec2 p1L, vec2 p1R, vec2 axis, float d0)
{
  float d1 = distSqY(r10, r11);
  if (d1 < SQ255(14.0) || max(d0, d1) < SQ255(20.0)) return false;
  if (!antiPhase1D(r00 - r01, r10 - r11, d0, d1)) return false;
  float c0L = distSqY(r0m1, r00), c0R = distSqY(r01, r02);
  float d0O = distSqY(r0m1, r01), d0E = distSqY(r00, r02);
  bool ok0L = c0L >= SQ255(14.0) && d0O <= min(SQ255(18.0), 0.36 * min(d0, c0L));
  bool ok0R = c0R >= SQ255(14.0) && d0E <= min(SQ255(18.0), 0.36 * min(d0, c0R));
  bool c4ok = min(c0L, c0R) >= SQ255(14.0);
  bool mA4 = c4ok && d0E <= SQ255(6.0) && d0O <= SQ255(32.0);
  bool mB4 = c4ok && d0O <= SQ255(6.0) && d0E <= SQ255(32.0);
  if (!ok0L && !ok0R && !mA4 && !mB4) return false;
  bool p1A4 = false, p1B4 = false;
  if (mA4 || mB4)
  {
    bool wDist4 = min(min(distSqY(w, r0m1), distSqY(w, r00)), min(distSqY(w, r01), distSqY(w, r02))) >= SQ255(18.0);
    if (wDist4)
    {
      p1A4 = mA4 && distSqY(r00, r11) <= SQ255(36.0);
      p1B4 = mB4 && distSqY(r01, r10) <= SQ255(36.0);
    }
  }
  if (!ok0L && !ok0R && !p1A4 && !p1B4) return false;
  bool haveR1 = false, haveQ0 = false;
  vec3 r1m1 = vec3(0.0), r12 = vec3(0.0), q0L = vec3(0.0), q0R = vec3(0.0);
  if (ok0L && ok0R)
  {
    float c0 = min(d0, min(c0L, c0R));
    r1m1 = PY(p1L.x, p1L.y); r12 = PY(p1R.x, p1R.y); haveR1 = true;
    float c1 = min(d1, min(distSqY(r1m1, r10), distSqY(r11, r12)));
    if (min(c0, c1) >= SQ255(14.0) && max(c0, c1) >= SQ255(20.0)
        && max(distSqY(r1m1, r11), distSqY(r10, r12)) <= min(SQ255(18.0), 0.36 * c1))
    {
      q0L = PY(p0L.x, p0L.y); q0R = PY(p0R.x, p0R.y); haveQ0 = true;
      float c0LL = distSqY(q0L, r0m1), c0RR = distSqY(r02, q0R);
      bool okL = c0LL >= SQ255(14.0) && distSqY(q0L, r00) <= min(SQ255(18.0), 0.36 * min(c0, c0LL));
      bool okR = c0RR >= SQ255(14.0) && distSqY(r01, q0R) <= min(SQ255(18.0), 0.36 * min(c0, c0RR));
      if (okL && okR) return true;
      bool wL = !okL && c0LL >= SQ255(14.0) && (eq(q0L, w) || eq(q0L, PY(p1L.x - axis.x, p1L.y - axis.y)));
      bool wR = !okR && c0RR >= SQ255(14.0) && (eq(q0R, w) || eq(q0R, PY(p1R.x + axis.x, p1R.y + axis.y)));
      if ((okR && wL) || (okL && wR) || (wL && wR)) return true;
    }
  }
  if (p1A4 || p1B4)
  {
    if (!haveR1) { r1m1 = PY(p1L.x, p1L.y); r12 = PY(p1R.x, p1R.y); }
    if (min(distSqY(r1m1, r10), distSqY(r11, r12)) >= SQ255(14.0))
    {
      float d1O = distSqY(r1m1, r11), d1E = distSqY(r10, r12);
      bool okA1 = p1A4 && d1O <= SQ255(6.0) && d1E <= SQ255(32.0);
      bool okB1 = p1B4 && d1E <= SQ255(6.0) && d1O <= SQ255(32.0);
      if (okA1 || okB1)
      {
        if (!haveQ0) { q0L = PY(p0L.x, p0L.y); q0R = PY(p0R.x, p0R.y); }
        if (min(distSqY(w, q0L), distSqY(w, q0R)) >= SQ255(18.0)
            && min(distSqY(q0L, r0m1), distSqY(r02, q0R)) >= SQ255(14.0))
        {
          float dL0 = distSqY(q0L, r00), dR0 = distSqY(r01, q0R);
          if (okA1 && dL0 <= SQ255(6.0) && dR0 <= SQ255(32.0)) return true;
          if (okB1 && dR0 <= SQ255(6.0) && dL0 <= SQ255(32.0)) return true;
        }
      }
    }
  }
  // Inner frame corner: perpendicular solid wall immediately at -1 or +2 with 5 period-2 columns to the other side
  if (ok0R && !ok0L && c0L >= SQ255(14.0))
  {
    if (!haveR1) r1m1 = PY(p1L.x, p1L.y);
    if (!eq(r0m1, r1m1)) return false;
    if (!haveR1) r12 = PY(p1R.x, p1R.y);
    float c1R = distSqY(r11, r12);
    if (c1R < SQ255(14.0) || distSqY(r10, r12) > min(SQ255(18.0), 0.36 * min(d1, c1R))) return false;
    if (!haveQ0) q0R = PY(p0R.x, p0R.y);
    vec3 q0R2 = PY(p0R.x + axis.x, p0R.y + axis.y);
    float c0 = min(d0, c0R), c0RR = distSqY(r02, q0R), c0R2 = distSqY(q0R, q0R2);
    if (min(c0RR, c0R2) < SQ255(14.0)) return false;
    return distSqY(r01, q0R)  <= min(SQ255(18.0), 0.36 * min(c0, c0RR))
        && distSqY(r02, q0R2) <= min(SQ255(18.0), 0.36 * min(min(c0, c0RR), c0R2));
  }
  if (ok0L && !ok0R && c0R >= SQ255(14.0))
  {
    if (!haveR1) r12 = PY(p1R.x, p1R.y);
    if (!eq(r02, r12)) return false;
    if (!haveR1) r1m1 = PY(p1L.x, p1L.y);
    float c1L = distSqY(r1m1, r10);
    if (c1L < SQ255(14.0) || distSqY(r1m1, r11) > min(SQ255(18.0), 0.36 * min(d1, c1L))) return false;
    if (!haveQ0) q0L = PY(p0L.x, p0L.y);
    vec3 q0L2 = PY(p0L.x - axis.x, p0L.y - axis.y);
    float c0 = min(d0, c0L), c0LL = distSqY(q0L, r0m1), c0L2 = distSqY(q0L2, q0L);
    if (min(c0LL, c0L2) < SQ255(14.0)) return false;
    return distSqY(q0L, r00)   <= min(SQ255(18.0), 0.36 * min(c0, c0LL))
        && distSqY(q0L2, r0m1) <= min(SQ255(18.0), 0.36 * min(min(c0, c0LL), c0L2));
  }
  return false;
}
// Shaded 1D period-2 anti-phase checker strip (5x2) terminating perpendicularly against a 4px wall or 3px framed box corner.
bool chkEdgePerp1D46(vec2 coord, vec3 r00, vec3 r01, vec3 r10, vec3 r11,
                     vec3 o00, vec3 o10, vec2 p01, vec2 p11, vec2 po01, vec2 po11, vec2 axis)
{
  float d0 = distSqY(r00, r01), d1 = distSqY(r10, r11);
  if (min(d0, d1) < SQ255(14.0) || max(d0, d1) < SQ255(20.0)) return false;
  vec3 v0 = r00 - r01, v1 = r10 - r11;
  if (!antiPhase1D(v0, v1, d0, d1)) return false;
  vec3 o01 = PY(po01.x, po01.y), o11 = PY(po11.x, po11.y);
  if (chkInPhase46(o00, o01, v0, d0) || chkInPhase46(o10, o11, v1, d1)) return false;
  // Reject toothed/chevron edges attached to a same-color solid region (e.g. Wonder Boy III white/green grass)
  if ((eq(o00, o01) && (eq(o00, r00) || eq(o00, r01)))
   || (eq(o10, o11) && (eq(o10, r10) || eq(o10, r11))))
    return false;
  vec3 r02 = PY(p01.x + axis.x, p01.y + axis.y), r12 = PY(p11.x + axis.x, p11.y + axis.y);
  float c01 = distSqY(r01, r02), c11 = distSqY(r11, r12);
  if (min(c01, c11) < SQ255(14.0)) return false;
  float d0_02 = distSqY(r00, r02), d1_02 = distSqY(r10, r12);
  if (d0_02 > min(SQ255(18.0), 0.36 * min(d0, c01))) return false;
  if (d1_02 > min(SQ255(18.0), 0.36 * min(d1, c11))) return false;
  vec3 r03 = PY(p01.x + 2.0 * axis.x, p01.y + 2.0 * axis.y), r13 = PY(p11.x + 2.0 * axis.x, p11.y + 2.0 * axis.y);
  float c02 = distSqY(r02, r03), c12 = distSqY(r12, r13);
  if (min(c02, c12) < SQ255(14.0)) return false;
  float m0 = min(min(d0, c01), c02), m1 = min(min(d1, c11), c12);
  float d0_13 = distSqY(r01, r03), d1_13 = distSqY(r11, r13);
  if (d0_13 > min(SQ255(18.0), 0.36 * m0) || d1_13 > min(SQ255(18.0), 0.36 * m1)) return false;
  vec3 r04 = PY(p01.x + 3.0 * axis.x, p01.y + 3.0 * axis.y), r14 = PY(p11.x + 3.0 * axis.x, p11.y + 3.0 * axis.y);
  float c03 = distSqY(r03, r04), c13 = distSqY(r13, r14);
  if (min(c03, c13) < SQ255(14.0)) return false;
  m0 = min(m0, c03); m1 = min(m1, c13);
  return max(d0_02, max(distSqY(r02, r04), d0_13)) <= min(SQ255(18.0), 0.36 * m0)
      && max(d1_02, max(distSqY(r12, r14), d1_13)) <= min(SQ255(18.0), 0.36 * m1);
}
// 3-wall inner frame corner opening into a 5x2 shaded 1D checker strip (6px wall along strip, 4px wall perpendicular).
bool chkCornerStrip1DDir46(vec2 coord, vec3 W, vec3 r00, vec3 r01, vec2 p00, vec2 axis, vec2 perp)
{
  if (eq(r00, W) || eq(r01, W)) return false;
  float d0 = distSqY(r00, r01);
  if (d0 < SQ255(14.0)) return false;
  vec2 wP = p00 - axis + 2.0 * perp;
  if (!eq(PY(wP.x, wP.y), W)) return false;
  vec2 wA2 = p00 - perp + 2.0 * axis, wA3 = wA2 + axis, wA4 = wA3 + axis;
  if (!eq(PY(wA2.x, wA2.y), W) || !eq(PY(wA3.x, wA3.y), W) || !eq(PY(wA4.x, wA4.y), W)) return false;
  vec3 r10 = PY(p00.x + perp.x, p00.y + perp.y);
  vec3 r11 = PY(p00.x + perp.x + axis.x, p00.y + perp.y + axis.y);
  float d1 = distSqY(r10, r11);
  if (d1 < SQ255(14.0) || max(d0, d1) < SQ255(20.0)) return false;
  if (!antiPhase1D(r00 - r01, r10 - r11, d0, d1)) return false;
  vec3 r02 = PY(p00.x + 2.0 * axis.x, p00.y + 2.0 * axis.y);
  if (eq(r02, W)) return false;
  vec3 r12 = PY(p00.x + perp.x + 2.0 * axis.x, p00.y + perp.y + 2.0 * axis.y);
  float c01 = distSqY(r01, r02), c11 = distSqY(r11, r12);
  if (min(c01, c11) < SQ255(14.0)) return false;
  float d0_02 = distSqY(r00, r02), d1_02 = distSqY(r10, r12);
  if (d0_02 > min(SQ255(18.0), 0.36 * min(d0, c01)) || d1_02 > min(SQ255(18.0), 0.36 * min(d1, c11))) return false;
  vec3 r03 = PY(p00.x + 3.0 * axis.x, p00.y + 3.0 * axis.y);
  if (eq(r03, W)) return false;
  vec3 r13 = PY(p00.x + perp.x + 3.0 * axis.x, p00.y + perp.y + 3.0 * axis.y);
  float c02 = distSqY(r02, r03), c12 = distSqY(r12, r13);
  if (min(c02, c12) < SQ255(14.0)) return false;
  float m0 = min(min(d0, c01), c02), m1 = min(min(d1, c11), c12);
  float d0_13 = distSqY(r01, r03), d1_13 = distSqY(r11, r13);
  if (d0_13 > min(SQ255(18.0), 0.36 * m0) || d1_13 > min(SQ255(18.0), 0.36 * m1)) return false;
  vec3 r04 = PY(p00.x + 4.0 * axis.x, p00.y + 4.0 * axis.y);
  if (eq(r04, W)) return false;
  vec3 r14 = PY(p00.x + perp.x + 4.0 * axis.x, p00.y + perp.y + 4.0 * axis.y);
  float c03 = distSqY(r03, r04), c13 = distSqY(r13, r14);
  if (min(c03, c13) < SQ255(14.0)) return false;
  m0 = min(m0, c03); m1 = min(m1, c13);
  return max(d0_02, max(distSqY(r02, r04), d0_13)) <= min(SQ255(18.0), 0.36 * m0)
      && max(d1_02, max(distSqY(r12, r14), d1_13)) <= min(SQ255(18.0), 0.36 * m1);
}
bool chkCornerStrip1D46(vec2 coord, vec3 W, vec3 O, vec3 mH, vec3 mV, vec3 wH, vec3 wV, float sx, float sy, float dx, float dy)
{
  if (!eq(wH, W) || !eq(wV, W)) return false;
  vec2 p00 = vec2(sx, sy);
  return chkCornerStrip1DDir46(coord, W, O, mH, p00, vec2(dx, 0.0), vec2(0.0, dy))
      || chkCornerStrip1DDir46(coord, W, O, mV, p00, vec2(0.0, dy), vec2(dx, 0.0));
}
// Helper for 2x4 shaded or 3-row 1-parity 50% mesh checker strip beside an exact 1x4 solid wall (in-register checks first).
bool chkEdgeSoft2x4(vec2 coord, vec3 a0, vec3 b0, vec3 a1, vec3 b1, vec3 a2, vec3 b2, vec2 oA, vec2 oB, vec2 p3A, vec2 p3B, vec3 w,
                    float dA0B0Sq, float dA01Sq, float dB01Sq, bool haveO, vec3 qOA, vec3 qOB, bool have3, vec3 q3A, vec3 q3B)
{
  float minEdgeSq = min(min(dA0B0Sq, distSqY(a0, b1)), min(distSqY(a1, b0), distSqY(a1, b1)));
  if (minEdgeSq < SQ255(35.0) || min(dA01Sq, dB01Sq) >= 0.18 * minEdgeSq) return false;
  vec3 pA = 0.5 * (a0 + a1), pB = 0.5 * (b0 + b1);
  if (max(dA01Sq, dB01Sq) < 0.18 * minEdgeSq)
  {
    float tolSq = 0.18 * distSqY(pA, pB);
    if (chkSoftEq(a2, pA, pB, tolSq) && chkSoftEq(b2, pB, pA, tolSq))
    {
      if (!haveO) { qOA = PY(oA.x, oA.y); qOB = PY(oB.x, oB.y); haveO = true; }
      if (chkSoftEq(qOA, pA, pB, tolSq) && chkSoftEq(qOB, pB, pA, tolSq))
        return true;
    }
  }
  if (minEdgeSq < SQ255(72.0)) return false;
  vec2 tg = meshTolGap(minEdgeSq);
  float mTolSq = tg.x, mGapSq = tg.y;
  if (min(dA01Sq, dB01Sq) > mTolSq) return false;
  float dwA = distSqY(w, pA), dwB = distSqY(w, pB);
  bool baseA = dA01Sq <= mTolSq && (dwA <= mTolSq || (dwA >= mGapSq && neq(w, b0) && neq(w, b1)));
  bool baseB = dB01Sq <= mTolSq && (dwB <= mTolSq || (dwB >= mGapSq && neq(w, a0) && neq(w, a1)));
  if (!baseA && !baseB) return false;
  bool mA_P = distSqY(a2, pA) <= mTolSq, mA_M = distSqY(b2, pA) >= mGapSq;
  bool mB_M = distSqY(b2, pB) <= mTolSq, mB_P = distSqY(a2, pB) >= mGapSq;
  bool wM = eq(b2, w), wP = eq(a2, w);
  bool candA = baseA && ((mA_P && mA_M) || (wM && mA_P) || (wP && mA_M));
  bool candB = baseB && ((mB_M && mB_P) || (wM && mB_P) || (wP && mB_M));
  if (!candA && !candB) return false;
  if (!haveO) { qOA = PY(oA.x, oA.y); qOB = PY(oB.x, oB.y); }
  bool perpM = wM && eq(qOA, w), perpP = wP && eq(qOB, w);
  bool sideA_M = mA_M && distSqY(qOA, pA) <= mTolSq;
  bool sideA_P = mA_P && distSqY(qOB, pA) >= mGapSq && !(dwA >= mGapSq && eq(w, b2) && eq(w, qOB));
  bool sideB_M = mB_M && distSqY(qOA, pB) >= mGapSq && !(dwB >= mGapSq && eq(w, a2) && eq(w, qOA));
  bool sideB_P = mB_P && distSqY(qOB, pB) <= mTolSq;
  bool okA = baseA && sideA_M && sideA_P, okB = baseB && sideB_M && sideB_P;
  bool cA_M = !okA && baseA && perpM && sideA_P, cA_P = !okA && baseA && perpP && sideA_M;
  bool cB_M = !okB && baseB && perpM && sideB_P, cB_P = !okB && baseB && perpP && sideB_M;
  if (!(okA || okB || cA_M || cA_P || cB_M || cB_P)) return false;
  if (!have3) { q3A = PY(p3A.x, p3A.y); q3B = PY(p3B.x, p3B.y); }
  bool r3A = meshPair46(q3A, q3B, pA, mTolSq, mGapSq);
  bool r3B = meshPair46(q3B, q3A, pB, mTolSq, mGapSq);
  if ((okA && r3A) || (okB && r3B)) return true;
  vec2 t = p3B - p3A, n = p3A - (oA + t);
  if ((cA_M && r3A) || (cB_M && r3B))
  {
    vec2 e1 = oB - n + t, e2 = oB + t, e3 = p3B + t, e4 = p3B + 2.0 * t;
    vec3 q1 = PY(e1.x, e1.y), q2 = PY(e2.x, e2.y), q3 = PY(e3.x, e3.y), q4 = PY(e4.x, e4.y);
    if (cA_M && r3A && meshPair46(q2, q1, pA, mTolSq, mGapSq) && meshPair46(q3, q4, pA, mTolSq, mGapSq)) return true;
    if (cB_M && r3B && meshPair46(q1, q2, pB, mTolSq, mGapSq) && meshPair46(q4, q3, pB, mTolSq, mGapSq)) return true;
  }
  if ((cA_P && r3A) || (cB_P && r3B))
  {
    vec2 e1 = oA - n - t, e2 = oA - t, e3 = p3A - t, e4 = p3A - 2.0 * t;
    vec3 q1 = PY(e1.x, e1.y), q2 = PY(e2.x, e2.y), q3 = PY(e3.x, e3.y), q4 = PY(e4.x, e4.y);
    if (cA_P && r3A && meshPair46(q1, q2, pA, mTolSq, mGapSq) && meshPair46(q4, q3, pA, mTolSq, mGapSq)) return true;
    if (cB_P && r3B && meshPair46(q2, q1, pB, mTolSq, mGapSq) && meshPair46(q3, q4, pB, mTolSq, mGapSq)) return true;
  }
  return false;
}
// 3-wall inner corner of a framed 50% mesh (3 pixels equal wall W, 1 odd corner O opens into a 3x3 alternating mesh).
bool chkCornerMesh46(vec2 coord, vec3 W, float dOWSq, vec3 m1, vec3 m2, vec3 w1, vec3 w2, float sx, float sy, float dx, float dy)
{
  if (dOWSq < SQ255(72.0) || !eq(w1, W) || !eq(w2, W)) return false;
  vec2 tg = meshTolGap(dOWSq);
  if (distSqY(m1, W) > tg.x || distSqY(m2, W) > tg.x) return false;
  return distSqY(PY(sx + dx, sy + dy), W) >= tg.y
      && meshPair46(PY(sx + 2.0 * dx, sy + dy), PY(sx + 2.0 * dx, sy), W, tg.x, tg.y)
      && meshPair46(PY(sx + dx, sy + 2.0 * dy), PY(sx, sy + 2.0 * dy), W, tg.x, tg.y)
      && distSqY(PY(sx + 2.0 * dx, sy + 2.0 * dy), W) >= tg.y;
}
// c) A 4-pixel solid wall column/row immediately adjacent to a confirmed 2x4 checker strip (exact, shaded, or 3-row 50% mesh).
bool chkCapPerp46(vec2 coord, vec3 c1, vec3 c2, vec3 sA0, vec3 sB0, vec2 pA1, vec2 pB1, vec2 pf0, vec2 pf1,
                  inout bool haveO, inout vec3 qOA, inout vec3 qOB, inout bool have3, inout vec3 q3A, inout vec3 q3B)
{
  bool cA0 = eq(sA0, c2), cB0 = eq(sB0, c1);
  bool wA0 = eq(sA0, c1), wB0 = eq(sB0, c2);
  if (!((cA0 && (cB0 || wB0)) || (cB0 && wA0))) return false;
  q3A = PY(pf0.x, pf0.y); q3B = PY(pf1.x, pf1.y); have3 = true;
  if (!eq(q3A, c1) || !eq(q3B, c2)) return false;
  qOA = PY(pA1.x, pA1.y); qOB = PY(pB1.x, pB1.y); haveO = true;
  bool cA = cA0 && eq(qOA, c1), cB = cB0 && eq(qOB, c2);
  bool wA = (cA0 || wA0) && eq(sA0, qOA);
  bool wB = (cB0 || wB0) && eq(sB0, qOB);
  return (cA && (cB || wB)) || (cB && wA);
}
bool chkEdgeDir46(vec2 coord, vec3 c1, vec3 c2, vec3 w, bool sameWall, vec3 wA, vec3 wB, bool eqWA, bool eqWB,
                  vec3 a1, vec3 b1, vec3 a2, vec3 b2, vec2 oA, vec2 oB, vec2 p3A, vec2 p3B, float dC12Sq, float dA01Sq, float dB01Sq)
{
  bool cIn = eq(b1, c2) && eq(a1, c1);
  if (eqWA && eqWB)
  {
    bool haveO = false, have3 = false;
    vec3 qOA = vec3(0.0), qOB = vec3(0.0), q3A = vec3(0.0), q3B = vec3(0.0);
    if (cIn)
    {
      if (sameWall)
      {
        if (eq(b2, c2) && eq(a2, c1))
        {
          qOA = PY(oA.x, oA.y); qOB = PY(oB.x, oB.y); haveO = true;
          if (eq(qOA, c1) && eq(qOB, c2)) return true;
        }
      }
      else if (chkCapPerp46(coord, c1, c2, b2, a2, oA, oB, p3A, p3B, haveO, qOA, qOB, have3, q3A, q3B))
        return true;
    }
    return chkEdgeSoft2x4(coord, c1, c2, a1, b1, a2, b2, oA, oB, p3A, p3B, w, dC12Sq, dA01Sq, dB01Sq, haveO, qOA, qOB, have3, q3A, q3B);
  }
  if (!sameWall || !cIn) return false;
  vec3 wOth = eqWA ? wB : wA;
  if (!(eq(eqWA ? a2 : b2, wOth) && neq(wOth, c1) && neq(wOth, c2) && eq(eqWA ? b2 : a2, eqWA ? c2 : c1)))
    return false;
  vec2 t = p3B - p3A, n = (oA - p3A) + t;
  vec2 oS = eqWA ? oA : oB;
  vec2 s1 = oS + n + (eqWA ? -t : t);
  vec2 s2 = s1 + n;
  vec3 cExp = eqWA ? c1 : c2;
  return eq(PY(oS.x, oS.y), cExp) && eq(PY(s1.x, s1.y), cExp) && eq(PY(s2.x, s2.y), w);
}
bool checkerEdge46(vec2 coord, vec3 kb, vec3 kc, vec3 ke, vec3 kf, vec3 kg, vec3 kh, vec3 ki, vec3 kj, vec3 kk, vec3 kl, vec3 kn, vec3 ko,
                   bool eqFG, bool eqFJ, bool eqJK, bool eqGK, vec4 jgSq, vec4 fkSq, float dFkSq, float dJgSq)
{
  if (eqGK != eqFJ)
  {
    vec3 w = eqGK ? kg : kf, wA = eqGK ? kc : kb, wB = eqGK ? ko : kn;
    bool eqWA = eq(wA, w), eqWB = eq(wB, w);
    if (eqWA || eqWB)
    {
      float dA = eqGK ? jgSq.x : fkSq.w, dB = eqGK ? fkSq.x : jgSq.w;
      vec3 c1 = eqGK ? kf : kg, c2 = eqGK ? kj : kk;
      float dC12Sq = distSqY(c1, c2);
      if (min(dA, dB) <= 0.18 * dC12Sq
          && chkEdgeDir46(coord, c1, c2, w, eqFG || eqJK, wA, wB, eqWA, eqWB,
                          eqGK ? ki : kl, eqGK ? ke : kh, eqGK ? kn : ko, eqGK ? kb : kc,
                          eqGK ? vec2(-1.0, -1.0) : vec2(2.0, -1.0), eqGK ? vec2(-1.0, 2.0) : vec2(2.0, 2.0),
                          eqGK ? vec2(-2.0,  0.0) : vec2(3.0,  0.0), eqGK ? vec2(-2.0, 1.0) : vec2(3.0, 1.0),
                          dC12Sq, dA, dB))
        return true;
      if (!(eqFG || eqJK))
      {
        if (eqWA && eqWB && dC12Sq >= SQ255(14.0)
            && chkEdgeStrip1D46(coord, w, eqGK ? kb : kc, c1, c2, eqGK ? kn : ko,
                                eqGK ? ke : kh, eqGK ? ki : kl,
                                eqGK ? vec2(0.0, -2.0) : vec2(1.0, -2.0), eqGK ? vec2(0.0, 3.0) : vec2(1.0, 3.0),
                                eqGK ? vec2(-1.0, -1.0) : vec2(2.0, -1.0), eqGK ? vec2(-1.0, 2.0) : vec2(2.0, 2.0),
                                vec2(0.0, 1.0), dC12Sq))
          return true;
        if (((eqWA && eqWB) || (eqWA && eq(kn, ko)) || (eqWB && eq(kb, kc)))
            && chkEdgePerp1D46(coord, c1, eqGK ? ke : kh, c2, eqGK ? ki : kl,
                               eqGK ? kb : kc, eqGK ? kn : ko,
                               eqGK ? vec2(-1.0, 0.0) : vec2(2.0, 0.0), eqGK ? vec2(-1.0, 1.0) : vec2(2.0, 1.0),
                               eqGK ? vec2(-1.0, -1.0) : vec2(2.0, -1.0), eqGK ? vec2(-1.0, 2.0) : vec2(2.0, 2.0),
                               eqGK ? vec2(-1.0, 0.0) : vec2(1.0, 0.0)))
          return true;
      }
    }
  }
  if (eqJK != eqFG)
  {
    vec3 w = eqJK ? kj : kf, wA = eqJK ? ki : ke, wB = eqJK ? kl : kh;
    bool eqWA = eq(wA, w), eqWB = eq(wB, w);
    if (eqWA || eqWB)
    {
      float dA = eqJK ? jgSq.y : fkSq.y, dB = eqJK ? fkSq.z : jgSq.z;
      vec3 c1 = eqJK ? kf : kj, c2 = eqJK ? kg : kk;
      float dC12Sq = distSqY(c1, c2);
      if (min(dA, dB) <= 0.18 * dC12Sq
          && chkEdgeDir46(coord, c1, c2, w, eqFJ || eqGK, wA, wB, eqWA, eqWB,
                          eqJK ? kc : ko, eqJK ? kb : kn, eqJK ? kh : kl, eqJK ? ke : ki,
                          eqJK ? vec2(-1.0, -1.0) : vec2(-1.0, 2.0), eqJK ? vec2(2.0, -1.0) : vec2(2.0, 2.0),
                          eqJK ? vec2( 0.0, -2.0) : vec2( 0.0, 3.0), eqJK ? vec2(1.0, -2.0) : vec2(1.0, 3.0),
                          dC12Sq, dA, dB))
        return true;
      if (!(eqFJ || eqGK))
      {
        if (eqWA && eqWB && dC12Sq >= SQ255(14.0)
            && chkEdgeStrip1D46(coord, w, eqJK ? ke : ki, c1, c2, eqJK ? kh : kl,
                                eqJK ? kb : kn, eqJK ? kc : ko,
                                eqJK ? vec2(-2.0, 0.0) : vec2(-2.0, 1.0), eqJK ? vec2(3.0, 0.0) : vec2(3.0, 1.0),
                                eqJK ? vec2(-1.0, -1.0) : vec2(-1.0, 2.0), eqJK ? vec2(2.0, -1.0) : vec2(2.0, 2.0),
                                vec2(1.0, 0.0), dC12Sq))
          return true;
        if (((eqWA && eqWB) || (eqWA && eq(kh, kl)) || (eqWB && eq(ke, ki)))
            && chkEdgePerp1D46(coord, c1, eqJK ? kb : kn, c2, eqJK ? kc : ko,
                               eqJK ? ke : ki, eqJK ? kh : kl,
                               eqJK ? vec2(0.0, -1.0) : vec2(0.0, 2.0), eqJK ? vec2(1.0, -1.0) : vec2(1.0, 2.0),
                               eqJK ? vec2(-1.0, -1.0) : vec2(-1.0, 2.0), eqJK ? vec2(2.0, -1.0) : vec2(2.0, 2.0),
                               eqJK ? vec2(0.0, -1.0) : vec2(0.0, 1.0)))
          return true;
      }
    }
  }
  if (eqGK != eqFJ && eqJK != eqFG)
  {
    if (eqFG && eqFJ && (chkCornerMesh46(coord, kf, dFkSq, kl, ko, kh, kn, 1.0, 1.0,  1.0,  1.0)
                      || chkCornerStrip1D46(coord, kf, kk, kl, ko, kh, kn, 1.0, 1.0,  1.0,  1.0))) return true;
    if (eqFG && eqGK && (chkCornerMesh46(coord, kg, dJgSq, ki, kn, ke, ko, 0.0, 1.0, -1.0,  1.0)
                      || chkCornerStrip1D46(coord, kg, kj, ki, kn, ke, ko, 0.0, 1.0, -1.0,  1.0))) return true;
    if (eqFJ && eqJK && (chkCornerMesh46(coord, kj, dJgSq, kh, kc, kl, kb, 1.0, 0.0,  1.0, -1.0)
                      || chkCornerStrip1D46(coord, kj, kg, kh, kc, kl, kb, 1.0, 0.0,  1.0, -1.0))) return true;
    if (eqGK && eqJK && (chkCornerMesh46(coord, kk, dFkSq, ke, kb, ki, kc, 0.0, 0.0, -1.0, -1.0)
                      || chkCornerStrip1D46(coord, kk, kf, ke, kb, ki, kc, 0.0, 0.0, -1.0, -1.0))) return true;
  }
  return false;
}
// xBRZ decides each point where 4 pixels meet (its preprocessing) from the 4x4 pixels around it. The
// 2x2 at the point is f g / j k, with xBRZ's letters (the 4x4 without its corners a, d, m and p):
//   -|b|c|-
//   e|f|g|h
//   i|j|k|l
//   -|n|o|-
// pointBlend returns the blend type of each of the 4 pixels at the point, as (f, g, j, k). E reads the
// points at its 4 corners: its bottom-right corner is f of the point whose top-left pixel is E, its
// bottom-left g of the point at (-1, 0), its top-right j of the point at (0, -1) and its top-left k of
// the point at (-1, -1). All color arguments are pre-converted to linear YCbCr.
ivec4 pointBlend(vec2 coord, vec3 kb, vec3 kc, vec3 ke, vec3 kf, vec3 kg, vec3 kh, vec3 ki, vec3 kj, vec3 kk, vec3 kl, vec3 kn, vec3 ko)
{
  ivec4 r = ivec4(BLEND_NONE);
  // the weighted lengths of the two diagonals, j-g and f-k: the shorter one is drawn
  vec4 jgSq = vec4(distSqY(kf, ki), distSqY(kc, kf), distSqY(kk, kn), distSqY(kh, kk));
  vec4 fkSq = vec4(distSqY(ke, kj), distSqY(kj, ko), distSqY(kb, kg), distSqY(kg, kl));
  float dJgSq = distSqY(kg, kj), dFkSq = distSqY(kf, kk);
  vec4 sJG = sqrt(jgSq);
  vec4 sFK = sqrt(fkSq);
  vec2 sDiag = sqrt(vec2(dJgSq, dFkSq));
  float jg = sJG.x + sJG.y + sJG.z + sJG.w + (4.0 * sDiag.x);
  float fk = sFK.x + sFK.y + sFK.z + sFK.w + (4.0 * sDiag.y);
  bool eqFG = eq(kf, kg), eqFJ = eq(kf, kj), eqJK = eq(kj, kk), eqGK = eq(kg, kk);
  if (jg + POINT_TIE_EPS < fk)
  {
    int t = (DOM_E * jg < fk) ? BLEND_DOMINANT : BLEND_NORMAL;
    if (!eqFG && !eqFJ) r.x = t;
    if (!eqJK && !eqGK) r.w = t;
  }
  else if (fk + POINT_TIE_EPS < jg)
  {
    int t = (DOM_E * fk < jg) ? BLEND_DOMINANT : BLEND_NORMAL;
    if (!eqFG && !eqGK) r.y = t;
    if (!eqFJ && !eqJK) r.z = t;
  }
  if (XBRZ_MINC > 0.0)
  {
    if (XBRZ_DIAG > 0.0)
    {
      // On a 3-color T-junction (one straight 2-pixel wall, so only one corner of the 2x2 is cut),
      // reject an upside-down vote where outer 4x4 weights let a worse diagonal (> XBRZ_DIAG and farther
      // than the rejected diagonal) win across a distinct off-ramp third color (all 3 pairs >= 64 apart).
      // Two-tone shaded slopes (e.g. light/dark green on a hill) and soft shadows stay untouched.
      bool oneJG = (r.x > 0) != (r.w > 0);
      bool oneFK = (r.y > 0) != (r.z > 0);
      if (oneJG && dJgSq > dFkSq && dFkSq >= SQ255(48.0))
      {
        vec3 oA = r.x > 0 ? kf : kk, oB = (r.x > 0 ? eqGK : eqFG) ? kj : kg;
        float dOSq = distSqY(oA, oB);
        bool big3 = (dJgSq > SQ255(XBRZ_DIAG) && dFkSq >= SQ255(64.0) && dOSq >= max(SQ255(64.0), 0.25 * dFkSq))
                 || ((r.x + r.w) == BLEND_NORMAL && min(oA.x, oB.x) < 0.20 && dOSq >= SQ255(XBRZ_DIAG) && dJgSq >= SQ255(64.0) && dJgSq <= SQ255(XBRZ_DIAG));
        if (big3 && sDiag.y + sqrt(dOSq) > 1.15 * sDiag.x) r = ivec4(BLEND_NONE);
      }
      else if (oneFK && dFkSq > dJgSq && dJgSq >= SQ255(48.0))
      {
        vec3 oA = r.y > 0 ? kg : kj, oB = (r.y > 0 ? eqFJ : eqFG) ? kk : kf;
        float dOSq = distSqY(oA, oB);
        bool big3 = (dFkSq > SQ255(XBRZ_DIAG) && dJgSq >= SQ255(64.0) && dOSq >= max(SQ255(64.0), 0.25 * dJgSq))
                 || ((r.y + r.z) == BLEND_NORMAL && min(oA.x, oB.x) < 0.20 && dOSq >= SQ255(XBRZ_DIAG) && dFkSq >= SQ255(64.0) && dFkSq <= SQ255(XBRZ_DIAG));
        if (big3 && sDiag.x + sqrt(dOSq) > 1.15 * sDiag.y) r = ivec4(BLEND_NONE);
      }
    }
    if ((r.x == BLEND_NORMAL && r.w == BLEND_NORMAL && dJgSq > dFkSq && dFkSq >= SQ255(44.0))
     || (r.y == BLEND_NORMAL && r.z == BLEND_NORMAL && dFkSq > dJgSq && dJgSq >= SQ255(44.0)))
    {
      // Shaded 2-pixel wall T-junction: one side of the 2x2 is a shaded wall (< 30) while all three
      // other sides are strong edges (>= 60) wider than the winning diagonal (true off-ramp 3-region
      // junction, never a high-contrast diagonal edge), and outer 4x4 weights let a worse, hue-distinct
      // diagonal (hue-weighted >= 60) win weakly (BLEND_NORMAL).
      vec3 dw = (r.x == BLEND_NORMAL) ? (kg - kj) : (kf - kk);
      float dWinSq = (r.x == BLEND_NORMAL) ? dJgSq : dFkSq;
      if (dw.x * dw.x + 1.44 * (dw.y * dw.y + dw.z * dw.z) >= SQ255(60.0))
      {
        float s0 = distSqY(kf, kg), s1 = distSqY(kf, kj), s2 = distSqY(kj, kk), s3 = distSqY(kg, kk);
        float m01 = min(s0, s1), M01 = max(s0, s1), m23 = min(s2, s3), M23 = max(s2, s3);
        float minS = min(m01, m23), secS = min(max(m01, m23), min(M01, M23));
        if (minS < SQ255(30.0) && secS >= max(SQ255(60.0), dWinSq)) r = ivec4(BLEND_NONE);
      }
    }
    bool eqFK = eq(kf, kk), eqGJ = eq(kg, kj);
    bool isChecker = eqFK && eqGJ && !eqFG;
    // 31. an exact tie between two diagonals of one color each
    if (isChecker && (r.x + r.y + r.z + r.w) == 0 && (jg + fk) > 0.0 && !withinEqY255(kf, kg, 64.0))
    {
      vec3 cTL = PY(-1.0, -1.0), cTR = PY(2.0, -1.0), cBL = PY(-1.0, 2.0), cBR = PY(2.0, 2.0);
      vec2 c0 = tieCont(kf, kg, kb, kc, ke, kh, ki, kl, kn, ko, cTL, cTR, cBL, cBR);
      if (c0.x != c0.y)
      {
        vec2 h = tieHeld(kf, kg, kb, kc, ke, kh, ki, kl, kn, ko, cTL, cTR, cBL, cBR);
        if (h.x + h.y > 0.5)
        {
          vec2 s = tieCount4x4(kf, kg, kb, kc, ke, kh, ki, kl, kn, ko, cTL, cTR, cBL, cBR).yx + 0.25 * c0;
          // the diagonal j-g joins (f and k are cut), or f-k joins (g and j are cut)
          if (s.y > s.x && h.x > 0.5) r = ivec4(BLEND_NORMAL, BLEND_NONE, BLEND_NONE, BLEND_NORMAL);
          else if (s.x > s.y && h.y > 0.5) r = ivec4(BLEND_NONE, BLEND_NORMAL, BLEND_NORMAL, BLEND_NONE);
        }
      }
    }
    // 36 & dark-outline guard: when exactly one diagonal is exact (eqFK != eqGJ), protect a continuous dark
    // outline against a non-dominant heterochromatic cut, or let a thin crossing stroke win over dark mass.
    if (eqFK != eqGJ)
    {
      bool bgFK = eqFK;
      vec3 bg = bgFK ? kf : kg;
      vec3 st1 = bgFK ? kg : kf, st2 = bgFK ? kj : kk;
      float dStSq = bgFK ? dJgSq : dFkSq;
      int winT = bgFK ? r.x : r.y;
      vec3 m1s1 = bgFK ? kb : kc, m1s2 = bgFK ? ke : kh, m1a1 = bgFK ? kc : kb, m1a2 = bgFK ? ki : kl;
      vec3 m2s1 = bgFK ? kl : ki, m2s2 = bgFK ? ko : kn, m2a1 = bgFK ? kh : ke, m2a2 = bgFK ? kn : ko;
      vec2 m1d = bgFK ? vec2(-1.0, -1.0) : vec2(2.0, -1.0);
      vec2 m2d = bgFK ? vec2( 2.0,  2.0) : vec2(-1.0, 2.0);
      bool hasMass = false;
      vec3 c1 = bg, c2 = bg;
      if (winT == BLEND_NORMAL && bg.x < XBRZ_X36_DARK && dStSq >= SQ255(50.0))
      {
        float farSq = min(distSqY(bg, st1), distSqY(bg, st2));
        bool cardCont = bgFK
          ? (min(distSqY(kc, st1), distSqY(kh, st1)) < SQ255(30.0) || min(distSqY(ki, st2), distSqY(kn, st2)) < SQ255(30.0))
          : (min(distSqY(kb, st1), distSqY(ke, st1)) < SQ255(30.0) || min(distSqY(kl, st2), distSqY(ko, st2)) < SQ255(30.0));
        if (cardCont && farSq >= SQ255(64.0) && bg.x + 0.15 < min(st1.x, st2.x)
            && massOuter(coord, m1s1, m1s2, m1a1, m1a2, m1d, bg)
            && massOuter(coord, m2s1, m2s2, m2a1, m2a2, m2d, bg))
        {
          hasMass = true;
          c1 = PY(bgFK ? 2.0 : -1.0, -1.0);
          c2 = PY(bgFK ? -1.0 : 2.0,  2.0);
          if ((distSqY(c1, bg) < SQ255(30.0) || distSqY(c2, bg) < SQ255(30.0))
              && distSqY(c1, st1) >= SQ255(30.0) && distSqY(c2, st2) >= SQ255(30.0))
          {
            r = bgFK ? ivec4(BLEND_NONE, BLEND_NORMAL, BLEND_NORMAL, BLEND_NONE)
                     : ivec4(BLEND_NORMAL, BLEND_NONE, BLEND_NONE, BLEND_NORMAL);
            winT = BLEND_NONE;
          }
        }
      }
      if (winT == BLEND_NONE && crossWinCore(bg, st1, st2, dStSq))
      {
        float limSq = max(SQ255(30.0), 0.64 * dStSq);
        if (thinOuter(coord, bgFK ? kc : kb, bgFK ? kh : ke, bgFK ? kb : kc, bgFK ? kl : ki, bgFK ? vec2(2.0, -1.0) : vec2(-1.0, -1.0), hasMass, c1, st1, st2, limSq)
            && thinOuter(coord, bgFK ? ki : kl, bgFK ? kn : ko, bgFK ? ke : kh, bgFK ? ko : kn, bgFK ? vec2(-1.0, 2.0) : vec2(2.0, 2.0), hasMass, c2, st1, st2, limSq)
            && (hasMass
                || massOuter(coord, m1s1, m1s2, m1a1, m1a2, m1d, bg)
                || massOuter(coord, m2s1, m2s2, m2a1, m2a2, m2d, bg)))
          r = bgFK ? ivec4(BLEND_NORMAL, BLEND_NONE, BLEND_NONE, BLEND_NORMAL) : ivec4(BLEND_NONE, BLEND_NORMAL, BLEND_NORMAL, BLEND_NONE);
      }
    }
  }
  if ((XBRZ_MINC > 0.0 || XBRZ_DIAG > 0.0) && r.x + r.y + r.z + r.w > 0)
  {
    // 46. a 2x2 checker (exact, shaded, or 50% mesh) inside a checker texture (or its edge against a solid wall) keeps its corners square
    if (eqFG || eqJK || eqFJ || eqGK)
    {
      if (checkerEdge46(coord, kb, kc, ke, kf, kg, kh, ki, kj, kk, kl, kn, ko, eqFG, eqFJ, eqJK, eqGK, jgSq, fkSq, dFkSq, dJgSq))
        r = ivec4(BLEND_NONE);
    }
    else
    {
      bool isChecker46 = eq(kf, kk) && eq(kg, kj) && !eqFG;
      if (isChecker46 && checker46(coord, kf, kg, kb, kc, ke, kh, ki, kl, kn, ko))
        r = ivec4(BLEND_NONE);
      else
      {
        float dFG = distSqY(kf, kg), dFJ = distSqY(kf, kj);
        if ((min(dFkSq, dJgSq) < 0.18 * min(dFG, dFJ)
             && checkerShaded46(coord, kf, kg, kj, kk, dFkSq, dJgSq, dFG, dFJ, kb, kc, ke, kh, ki, kl, kn, ko))
            || chkStrip1D46(coord, kb, kc, ke, kf, kg, kh, ki, kj, kk, kl, kn, ko, dFG, dFJ))
          r = ivec4(BLEND_NONE);
      }
    }
  }
  return r;
}

void main()
{
  gSrcInv = 1.0 / TextureSize;
  gSrcMax = (InputSize - 0.5) * gSrcInv;
  vec2 pos = fract(vTexCoord * TextureSize) - vec2(0.5, 0.5);
  vec2 coord = vTexCoord - pos * gSrcInv;
  vec3 rgbF = P(0., 0.), rgbG = P(1., 0.), rgbJ = P(0., 1.), rgbK = P(1., 1.);
  ivec4 r = ivec4(BLEND_NONE);
  // where the 2x2 is two rows or two columns of one color nothing blends (and rules 31 and 36 need a
  // diagonal of one color), so the 4x4 is read only at the other points
  if (!((eq(rgbF, rgbG) && eq(rgbJ, rgbK)) || (eq(rgbF, rgbJ) && eq(rgbG, rgbK))))
    r = pointBlend(coord, PY(0., -1.), PY(1., -1.), PY(-1., 0.), toYCbCr(rgbF), toYCbCr(rgbG), PY(2., 0.),
                   PY(-1., 1.), toYCbCr(rgbJ), toYCbCr(rgbK), PY(2., 1.), PY(0., 2.), PY(1., 2.));
  FRAG_OUT = vec4(rgbF, float(r.x + 4 * r.y + 16 * r.z + 64 * r.w) / 255.0);
}

#endif
