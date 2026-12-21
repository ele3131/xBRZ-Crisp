// xBRZ crisp: xBRZ freescale that only rounds corners between clearly different colors.
// See xbrz-crisp-pass0 for the full numbered rule catalog and pipeline overview.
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
// Matching pass of xbrz-crisp (OpenGL / GLES): once per input pixel, between resolve and pass 1 (rules 26, 28, 38-45, 48, 49)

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
uniform COMPAT_PRECISION float XBRZ_MINC;
uniform COMPAT_PRECISION float XBRZ_DIAG;
#else
#define XBRZ_MINC 20.0
#define XBRZ_DIAG 100.0
#endif

// the point pass (three passes back), whose color is xBRZ's input: the original image unless other shaders run before xBRZ
uniform sampler2D PassPrev3Texture;
uniform COMPAT_PRECISION vec2 PassPrev3TextureSize;
uniform COMPAT_PRECISION vec2 PassPrev3InputSize;
#define OUT_SIZE OutputSize
#define ORIG_INPUT_SIZE PassPrev3InputSize
#if __VERSION__ >= 300
ivec2 gIpx = ivec2(0), gSrcMaxI = ivec2(0), gOrigMaxI = ivec2(0);
#define P(x,y) texelFetch(PassPrev3Texture, clamp(gIpx + ivec2(int(x), int(y)), ivec2(0), gOrigMaxI), 0).rgb
#define INFO_CENTER texelFetch(Texture, gIpx, 0)
#define INFO_FETCH(x, y) texelFetch(Texture, clamp(gIpx + ivec2(int(x), int(y)), ivec2(0), gSrcMaxI), 0)
#define INFO_RAW_AT(x, y) floor(INFO_FETCH(x, y) * 255.0 + 0.5)
#else
vec2 gSrcInv = vec2(0.0), gSrcMax = vec2(0.0);
vec2 gOrigInv = vec2(0.0), gOrigMax = vec2(0.0);
#define ORIG_SIZE vec4(PassPrev3TextureSize, gOrigInv)
// the first pass's texture and the original's can have different sizes (RetroArch rounds each one
// up to a power of two on its own, e.g. 256 and 512 with snes9x), so each one is read with its own
#define SRC_SIZE vec4(TextureSize, gSrcInv)
#define CLAMP_ORIG(uv) min((uv), gOrigMax)
#define CLAMP_SRC(uv) min((uv), gSrcMax)
#define P(x,y) COMPAT_TEXTURE(PassPrev3Texture, CLAMP_ORIG(ocoord + gOrigInv * vec2(x, y))).rgb
#define INFO(uv) COMPAT_TEXTURE(Texture, CLAMP_SRC(uv))
#define INFO_CENTER INFO(coord)
#define INFO_STEP gSrcInv
#define INFO_FETCH(x, y) INFO(coord + vec2(x, y) * INFO_STEP)
#define INFO_RAW_AT(x, y) floor(INFO_FETCH(x, y) * 255.0 + 0.5)
vec2 coord = vec2(0.0), ocoord = vec2(0.0);
#endif

// Decision-word bit layout (0..255 per corner: x = TL, y = TR, z = BR, w = BL):
//   bits 0..1 (BLEND): 0 = none (or resolve->match tombstone when >= 128), 1 = normal (all non-weak pass0 cuts), 2 = thin sliver R14 (resolve+), 3 = weak (pass0) / small tip R23/R40 (resolve+)
//   bit  2 (  4.0): BIT_LINE        - line blend (45-deg unless BIT_SHALLOW or BIT_STEEP is also set); on tombstone: pass0 BIT_LINE (non-weak only)
//   bit  3 (  8.0): BIT_SEC         - blend with second candidate neighbor (B, F, H, D instead of D, B, F, H)
//   bit  4 ( 16.0): BIT_SHALLOW     - shallow 2:1 (or 3:1 / 4:1 with BIT_LONG3 / BIT_LONG4)
//   bit  5 ( 32.0): BIT_TONE (pass0) / BIT_LONG3 (3:1) / BIT_ARC45 (match->pass1) / BIT_TOMB_ACTIVE (resolve->match: tombstone p0ActiveCut, or live 45-deg secFlipped / plain w0_LINE)
//   bit  6 ( 64.0): BIT_STEEP       - steep 2:1 (or 3:1 / 4:1 with BIT_LONG3 / BIT_LONG4)
//   bit  7 (128.0): BIT_BLOCKED (pass0) / BIT_LONG4 (4:1) / BIT_TOMB_CUT (resolve->match: tombstone cut4(w0), or live 45-deg w0_BLOCKED); 5+7 (160) on pure 2:1 = w0_BLOCKED (resolve->match) / BIT_ARC21 (match->pass1)
#define BIT_LINE        4.0
#define BIT_SEC         8.0
#define BIT_SHALLOW     16.0
#define BIT_TONE        32.0
#define BIT_LONG3       32.0
#define BIT_ARC45       32.0
#define BIT_ARC45_H     128.0
#define BIT_ARC45_V     160.0
#define BIT_ARC31       129.0  // +1 (BLEND=3) + 128 on 3:1 thin sliver (BLEND=2, L3=1, L4=0): flat -> 3:1 C1 parabola
#define BIT_KNEE21      161.0  // +1 (BLEND=2) + 160 on pure 2:1: 3:1/4:1 -> 2:1 -> 45-deg C1 shoulder knee
#define BIT_TOMB_ACTIVE 32.0
#define BIT_ARC21       160.0
#define BIT_STEEP       64.0
#define BIT_BLOCKED     128.0
#define BIT_LONG4       128.0
#define BIT_TOMB_CUT    128.0

#define BLEND(r)   mod(r, 4.0)
#define FLAG(r, f) mod(floor((r) / (f)), 2.0)
// Generic BLEND > 0 predicate (valid in both pass0 and post-resolve schemas)
vec4 cut4(vec4 w) { return vec4(greaterThan(BLEND(w), vec4(0.0))); }

// ---- Schema pass0 (W0 / pre-resolve): BLEND is 0 (none), 1 (active), or 3 (weak); bit 7 = BIT_BLOCKED, bit 5 = BIT_TONE ----
vec4 p0ActiveCut(vec4 w) { return vec4(equal(BLEND(w), vec4(1.0))) * vec4(lessThan(w, vec4(BIT_BLOCKED))); }
vec4 p0CutNoWeak(vec4 w) { return vec4(equal(BLEND(w), vec4(1.0))); }
vec4 p0DrawsLine(vec4 w) { return p0ActiveCut(w) * FLAG(w, BIT_LINE); }
vec4 p0IsBlocked(vec4 w) { return step(BIT_BLOCKED, w); }
vec4 p0IsTone(vec4 w)    { return FLAG(w, BIT_TONE); }
vec4 p0IsLine45(vec4 w)  { return FLAG(w, BIT_LINE) * (1.0 - FLAG(w, BIT_SHALLOW)) * (1.0 - FLAG(w, BIT_STEEP)); }

// ---- Schema post-resolve (INFO / res): bit 5 = BIT_LONG3 / BIT_ARC45, bit 7 = BIT_LONG4, 5+7 = BIT_ARC21 ----
vec4 rDrawsLine(vec4 w)   { return cut4(w) * FLAG(w, BIT_LINE); }
vec4 rIsLine45(vec4 w)    { return FLAG(w, BIT_LINE) * vec4(lessThan(w, vec4(15.5))); }
vec4 rIsPure21(vec4 w)
{
#if __VERSION__ >= 300
  uvec4 u = uvec4(w + 0.5);
  uvec4 m = u & uvec4(244u);
  return vec4(notEqual(u & uvec4(3u), uvec4(0u))) * (vec4(equal(m, uvec4(20u))) + vec4(equal(m, uvec4(68u))));
#else
  return cut4(w) * FLAG(w, BIT_LINE) * abs(FLAG(w, BIT_SHALLOW) - FLAG(w, BIT_STEEP)) * (1.0 - FLAG(w, BIT_LONG3)) * (1.0 - FLAG(w, BIT_LONG4));
#endif
}

float wordPlain(bool sec)  { return sec ? (1.0 + BIT_SEC) : 1.0; }
float wordLine45(bool sec) { return sec ? (1.0 + BIT_LINE + BIT_SEC) : (1.0 + BIT_LINE); }

// ---- Schema resolve -> match provenance/tombstone helpers ----
vec4 tombActive(vec4 w) { return vec4(equal(BLEND(w), vec4(0.0))) * FLAG(w, BIT_TOMB_ACTIVE); }
vec4 tombLine(vec4 w)   { return vec4(equal(BLEND(w), vec4(0.0))) * FLAG(w, BIT_LINE); }
vec4 stripResolve(vec4 w)
{
#if __VERSION__ >= 300
  uvec4 u = uvec4(w + 0.5);
  uvec4 liveM = 0u - uvec4(notEqual(u & uvec4(3u), uvec4(0u)));
  uvec4 clrM  = 0u - (uvec4(equal(u & uvec4(80u), uvec4(0u))) | uvec4(equal(u & uvec4(160u), uvec4(160u))));
  return vec4((u & ~(clrM & uvec4(160u))) & liveM);
#else
  if (all(lessThan(w, vec4(31.5)))) return w;
  vec4 live = cut4(w);
  vec4 sh = FLAG(w, BIT_SHALLOW), st = FLAG(w, BIT_STEEP);
  vec4 noSlope = (1.0 - sh) * (1.0 - st);
  vec4 f32 = FLAG(w, BIT_LONG3), f128 = FLAG(w, BIT_LONG4);
  vec4 blk21 = abs(sh - st) * f32 * f128;
  return live * (w - noSlope * (32.0 * f32 + 128.0 * f128) - 160.0 * blk21);
#endif
}
vec4 stripResolveRaw(vec4 raw)
{
#if __VERSION__ >= 300
  return stripResolve(raw * 255.0);
#else
  return stripResolve(floor(raw * 255.0 + 0.5));
#endif
}
bool rawBlocked45(float rw)
{
  return rw >= 127.5 && BLEND(rw) > 0.5 && FLAG(rw, BIT_LINE) > 0.5
      && FLAG(rw, BIT_SHALLOW) + FLAG(rw, BIT_STEEP) < 0.5;
}
bool rawBlocked21(float rw)
{
  return rw >= 160.0 && BLEND(rw) > 0.5 && FLAG(rw, BIT_LINE) > 0.5
      && abs(FLAG(rw, BIT_SHALLOW) - FLAG(rw, BIT_STEEP)) > 0.5
      && FLAG(rw, BIT_LONG3) > 0.5;
}
#define INFO_AT(x, y) stripResolveRaw(INFO_FETCH(x, y))
// Canonical D4 corner-vector helpers (corners: x=TL, y=TR, z=BR, w=BL)
vec4 rotCW(vec4 v)  { return v.wxyz; }
vec4 rotCCW(vec4 v) { return v.yzwx; }
vec4 opp4(vec4 v)   { return v.zwxy; }

// Same-corner index in the 4 cardinal neighbors (B=up, D=left, F=right, H=down)
// V = vertical-first (B, F, H, D); H = horizontal-first (D, B, F, H)
vec4 cardSameV(vec4 iB, vec4 iD, vec4 iF, vec4 iH) { return vec4(iB.x, iF.y, iH.z, iD.w); }
vec4 cardSameH(vec4 iB, vec4 iD, vec4 iF, vec4 iH) { return vec4(iD.x, iB.y, iF.z, iH.w); }

// Opposite-corner index (index + 2 mod 4) in each cardinal neighbor, i.e. the corner at the opposite end of the shared edge
vec4 cardOppV(vec4 iB, vec4 iD, vec4 iF, vec4 iH)  { return vec4(iB.z, iF.w, iH.x, iD.y); }
vec4 cardOppH(vec4 iB, vec4 iD, vec4 iF, vec4 iH)  { return vec4(iD.z, iB.w, iF.x, iH.y); }

// Opposite-corner index in the 4 diagonal neighbors (row-major args: A=TL, C=TR, G=BL, I=BR)
vec4 diagOpp(vec4 iA, vec4 iC, vec4 iG, vec4 iI)   { return vec4(iA.z, iC.w, iI.x, iG.y); }

// Pick cardinal opposite-corner word by sel (0 = H/steep side, 1 = V/shallow side)
vec4 pickCard4(vec4 iB, vec4 iD, vec4 iF, vec4 iH, vec4 sel)
{
  return mix(cardOppH(iB, iD, iF, iH), cardOppV(iB, iD, iF, iH), sel);
}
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
// ---- Shared corner/axis geometry helpers for the match pass ----
// Corner index order matches decision-word channels: 0 = TL (-1,-1), 1 = TR (1,-1), 2 = BR (1,1), 3 = BL (-1,1)
vec2 cornerOff(int k)
{
  return k == 0 ? vec2(-1.0, -1.0) : k == 1 ? vec2(1.0, -1.0) : k == 2 ? vec2(1.0, 1.0) : vec2(-1.0, 1.0);
}
// Cardinal index order: 0 = B (0,-1), 1 = F (1,0), 2 = H (0,1), 3 = D (-1,0)
vec2 cardOff(int k)
{
  return k == 0 ? vec2(0.0, -1.0) : k == 1 ? vec2(1.0, 0.0) : k == 2 ? vec2(0.0, 1.0) : vec2(-1.0, 0.0);
}
vec4 cornerMask(int k)
{
  return vec4(float(k == 0), float(k == 1), float(k == 2), float(k == 3));
}
vec4 vtxCorner(vec2 c)
{
  return vec4(c.x < 0.0 && c.y < 0.0, c.x > 0.0 && c.y < 0.0, c.x > 0.0 && c.y > 0.0, c.x < 0.0 && c.y > 0.0);
}
// True when cardinal neighbor n is the second candidate (BIT_SEC) of corner c
bool vtxSec(vec2 c, vec2 n)
{
  return (c.x * c.y > 0.0) != (abs(n.x) > 0.5);
}
// For corner k with a 2:1 slope (isSh = shallow, !isSh = steep):
//   nbrOff = cardinal neighbor along the 2:1 long edge, othOff = the other cardinal neighbor of corner k
void slope21Offsets(int k, bool isSh, out vec2 nbrOff, out vec2 othOff)
{
  vec2 c = cornerOff(k);
  bool nIsV = (k == 0 || k == 2) ? isSh : !isSh;
  nbrOff = nIsV ? vec2(0.0, c.y) : vec2(c.x, 0.0);
  othOff = c - nbrOff;
}
// For corner k at offset c with BIT_SEC flag s1:
//   pOff = painted cardinal neighbor, qOff = unchosen cardinal neighbor
void paintPairOffsets(int k, vec2 c, bool s1, out vec2 pOff, out vec2 qOff)
{
  bool pIsV = (k == 0 || k == 2) ? s1 : !s1;
  pOff = pIsV ? vec2(0.0, c.y) : vec2(c.x, 0.0);
  qOff = c - pOff;
}
// ---- Rule 28: shared hold-score & tie-breaker helpers (used by resolve and match passes) ----
#define XBRZ_HOLD_SAME 30.0 // a neighbor this close in color holds a pixel

float held28(vec3 a, vec3 b) { return float(withinEqY255(a, b, XBRZ_HOLD_SAME)); }
// How firmly pixel c is held by its 8 neighbors (cardinal neighbors count twice)
float holdOf28(vec3 c, vec3 tl, vec3 t, vec3 tr, vec3 l, vec3 r, vec3 bl, vec3 b, vec3 br)
{
  return held28(c, tl) + held28(c, tr) + held28(c, bl) + held28(c, br)
       + 2.0 * (held28(c, t) + held28(c, l) + held28(c, r) + held28(c, b));
}
// Lazy-ring hold score for an edge neighbor: fetches outer 3 texels only when the 5 inner texels can tie/flip hE
float holdOfEdge28(vec3 c, float hE, vec3 in0, vec3 in1, vec3 in2, vec3 in3, vec3 in4, vec2 o0, vec2 o1, vec2 o2)
{
  float hIn = held28(c, in0) + held28(c, in1) + 2.0 * (held28(c, in2) + held28(c, in3) + held28(c, in4));
  if (hE > hIn + 4.5 || hIn > hE + 0.5) return hIn;
  return hIn + held28(c, toYCbCr(P(o0.x, o0.y))) + 2.0 * held28(c, toYCbCr(P(o1.x, o1.y))) + held28(c, toYCbCr(P(o2.x, o2.y)));
}
float tie28(vec3 e, vec3 n)
{
  if (abs(e.x - n.x) > SAFE_EPS) return float(e.x < n.x);
  if (abs(e.y - n.y) > SAFE_EPS) return float(e.y < n.y);
  return float(e.z < n.z);
}
// Returns per-corner mask of crossing 2:1 cuts that stay whole (higher hold score, or darker on tie)
vec4 dropCross28(vec4 pair, vec4 sec, vec3 E, vec3 A, vec3 B, vec3 C, vec3 D, vec3 F, vec3 G, vec3 H, vec3 I)
{
  if (dot(pair, vec4(1.0)) < 0.5) return vec4(0.0);
  float hE = holdOf28(E, A, B, C, D, F, G, H, I), hB = 0.0, hD = 0.0, hF = 0.0, hH = 0.0;
  if (pair.x * sec.x + pair.y * (1.0 - sec.y) > 0.5) hB = holdOfEdge28(B, hE, D, F, A, C, E, vec2(-1.,-2.), vec2( 0.,-2.), vec2( 1.,-2.));
  if (pair.x * (1.0 - sec.x) + pair.w * sec.w > 0.5) hD = holdOfEdge28(D, hE, B, H, A, E, G, vec2(-2.,-1.), vec2(-2., 0.), vec2(-2., 1.));
  if (pair.y * sec.y + pair.z * (1.0 - sec.z) > 0.5) hF = holdOfEdge28(F, hE, B, H, C, E, I, vec2( 2.,-1.), vec2( 2., 0.), vec2( 2., 1.));
  if (pair.z * sec.z + pair.w * (1.0 - sec.w) > 0.5) hH = holdOfEdge28(H, hE, D, F, E, G, I, vec2(-1., 2.), vec2( 0., 2.), vec2( 1., 2.));
  vec4 hN = mix(vec4(hD, hB, hF, hH), vec4(hB, hF, hH, hD), sec);
  vec4 tie = vec4(tie28(E, sec.x > 0.5 ? B : D), tie28(E, sec.y > 0.5 ? F : B),
                  tie28(E, sec.z > 0.5 ? H : F), tie28(E, sec.w > 0.5 ? D : H));
  vec4 whole = max(vec4(greaterThan(vec4(hE), hN + 0.5)),
                   vec4(lessThan(abs(hE - hN), vec4(0.5))) * tie);
  return pair * whole;
}
#define XBRZ_SAME_M XBRZ_TIER_SAME // two pixels within this are one color (sameColor of the resolve pass); rule 41

// ---- Rule 26: matching corners ----
#define XBRZ_MATCH_EDGE XBRZ_TIER_DISTINCT // E differs from one of the corner's two neighbors by more than this
#define XBRZ_MATCH_WRAP 50.0  // gap: the corner's two neighbors are within this of each other
#define XBRZ_MATCH_LINE 30.0  // gap: so are the same two pixels of both neighbors along the cut

// ---- Rule 38: 4-color junction threshold ----
#define XBRZ_JUNC4 30.0

// E and its 4 cardinal neighbors in linear YCbCr, and E's squared YCbCr distances to them
vec3 nB, nD, nE, nF, nH;
float sBSq, sDSq, sFSq, sHSq;
float mincSq;

// Lazy-cached 3x3 neighbor decision words and diagonal YCbCr colors (shared across all match rules)
vec4 gIB, gID, gIF, gIH, gIA, gIC, gIG, gII, gNoCardVtx;
vec3 gCA, gCC, gCG, gCI;
bool gHaveCardI, gHaveDiagI, gHaveDiagC;

void ensureCardInfo()
{
  if (!gHaveCardI)
  {
    gIB = INFO_AT(0.0, -1.0); gID = INFO_AT(-1.0, 0.0);
    gIF = INFO_AT(1.0,  0.0); gIH = INFO_AT( 0.0, 1.0);
    gNoCardVtx = (1.0 - cut4(rotCCW(cardOppH(gIB, gID, gIF, gIH))))
               * (1.0 - cut4(rotCW(cardOppV(gIB, gID, gIF, gIH))));
    gHaveCardI = true;
  }
}
void ensureDiagInfo()
{
  if (!gHaveDiagI)
  {
    gIA = INFO_AT(-1.0, -1.0); gIC = INFO_AT(1.0, -1.0);
    gIG = INFO_AT(-1.0,  1.0); gII = INFO_AT(1.0,  1.0);
    gHaveDiagI = true;
  }
}
void ensureDiagColor()
{
  if (!gHaveDiagC)
  {
    gCA = toYCbCr(P(-1.0, -1.0)); gCC = toYCbCr(P(1.0, -1.0));
    gCG = toYCbCr(P(-1.0,  1.0)); gCI = toYCbCr(P(1.0,  1.0));
    gHaveDiagC = true;
  }
}

float sideSq(vec2 n)
{
  return n.y < -0.5 ? sBSq : (n.y > 0.5 ? sHSq : (n.x < 0.0 ? sDSq : sFSq));
}
vec3 cardColor(vec2 n)
{
  return n.y < -0.5 ? nB : (n.y > 0.5 ? nH : (n.x < 0.0 ? nD : nF));
}
vec4 cardInfo(vec2 n)
{
  ensureCardInfo();
  return n.y < -0.5 ? gIB : (n.y > 0.5 ? gIH : (n.x < 0.0 ? gID : gIF));
}
vec4 diagInfo(vec2 c)
{
  if (gHaveDiagI) return c.y < 0.0 ? (c.x < 0.0 ? gIA : gIC) : (c.x < 0.0 ? gIG : gII);
  return INFO_AT(c.x, c.y);
}
vec3 diagColor(vec2 c)
{
  if (gHaveDiagC) return c.y < 0.0 ? (c.x < 0.0 ? gCA : gCC) : (c.x < 0.0 ? gCG : gCI);
  return toYCbCr(P(c.x, c.y));
}

#define infoAt(o) INFO_AT((o).x, (o).y)
#define at3(o) toYCbCr(P((o).x, (o).y))

vec3 at3x3(vec2 o)
{
  float d1 = abs(o.x) + abs(o.y);
  if (d1 < 0.5) return nE;
  if (d1 < 1.5) return cardColor(o);
  if (abs(o.x) < 1.5 && abs(o.y) < 1.5) return diagColor(o);
  return at3(o);
}

// Exact 0-sqrt triangle tests on squared distances:
// sqrt(a) + sqrt(b) < k * sqrt(c)  <=>  t = k^2*c - a - b > 0 && 4*a*b < t^2
vec4 triLt4(vec4 a, vec4 b, float k2, vec4 c)
{
  vec4 t = 16.0 * (k2 * c - a - b);
  return vec4(greaterThan(t, vec4(0.0))) * vec4(lessThan(4.0 * (16.0 * a) * (16.0 * b), t * t));
}
vec4 triGe4(vec4 a, vec4 b, float k2, vec4 c)
{
  return 1.0 - triLt4(a, b, k2, c);
}
bool triGt(float a, float b, float k2, float c)
{
  float t = 16.0 * (k2 * c - a - b);
  return t < 0.0 || 4.0 * (16.0 * a) * (16.0 * b) > t * t;
}

bool pickSecSq(float dPri, float dSec, vec3 cPri, vec3 cSec)
{
  float eps = tieEps(max(dPri, dSec));
  if (dSec + eps < dPri) return true;
  if (dPri + eps < dSec) return false;
  if (abs(cPri.x - cSec.x) > SAFE_EPS) return cSec.x < cPri.x;
  if (abs(cPri.y - cSec.y) > SAFE_EPS) return cSec.y < cPri.y;
  return cSec.z < cPri.z;
}
// Pick nearer candidate (BIT_SEC) for corner offset c using symmetric tie-breaker
bool pickCornerSec(vec2 c)
{
  float hSq = c.x > 0.0 ? sFSq : sDSq, vSq = c.y > 0.0 ? sHSq : sBSq;
  bool hz = c.x * c.y > 0.0;
  vec3 Nh = c.x > 0.0 ? nF : nD, Nv = c.y > 0.0 ? nH : nB;
  return pickSecSq(hz ? hSq : vSq, hz ? vSq : hSq, hz ? Nh : Nv, hz ? Nv : Nh);
}

// ============================================================================================
// Match pass — 1-pixel strokes, domes, slopes, and diagonal bars (Rules 41, 43-45, 48, 49)
// ============================================================================================

// ---- Rule 41: a 1-pixel diagonal stroke keeps an even edge ----
bool lone41(vec2 p)
{
  vec3 c = at3x3(p);
  return !withinY255(c, at3x3(p + vec2(-1.0, 0.0)), XBRZ_SAME_M) && !withinY255(c, at3x3(p + vec2(1.0, 0.0)), XBRZ_SAME_M)
      && !withinY255(c, at3x3(p + vec2(0.0, -1.0)), XBRZ_SAME_M) && !withinY255(c, at3x3(p + vec2(0.0, 1.0)), XBRZ_SAME_M);
}
bool lone41Card(vec2 p)
{
  // caller already verified sideSq(p) >= SQ255(XBRZ_SAME_M), so skip neighbor -p (= nE)
  vec3 c = cardColor(p);
  vec2 s = vec2(p.y, -p.x);
  return !withinY255(c, at3(2.0 * p), XBRZ_SAME_M)
      && !withinY255(c, diagColor(p + s), XBRZ_SAME_M)
      && !withinY255(c, diagColor(p - s), XBRZ_SAME_M);
}
float lineType41(float w)
{
  if (FLAG(w, BIT_LONG3) + FLAG(w, BIT_LONG4) > 0.5) return 0.0;
  return FLAG(w, BIT_LINE) * (FLAG(w, BIT_SHALLOW) - FLAG(w, BIT_STEEP));
}
float edge41(vec2 c, vec4 r0, vec3 E)
{
  if (BLEND(dot(r0, vtxCorner(-c))) < 0.5) return 0.0;
  vec3 V = c.y > 0.0 ? nH : nB, H = c.x > 0.0 ? nF : nD;
  if (E.x > min(V.x, H.x) - 0.03) return 0.0;
  if (!withinY255(E, diagColor(vec2(c.x, -c.y)), XBRZ_SAME_M) || !withinY255(E, diagColor(vec2(-c.x, c.y)), XBRZ_SAME_M)) return 0.0;
  vec3 X = diagColor(c);
  if (withinY255(E, X, XBRZ_SAME_M)) return 0.0;
  bool kH = withinY255(X, H, XBRZ_SAME_M), kV = withinY255(X, V, XBRZ_SAME_M);
  if (kH == kV) return 0.0;
  vec2 o = kH ? vec2(0.0, c.y) : vec2(c.x, 0.0);
  vec3 O = cardColor(o);
  if (withinY255(O, toYCbCr(P(2.0 * o.x, 2.0 * o.y)), XBRZ_SAME_M)) return 0.0;
  if (withinY255(O, at3x3(o + vec2(c.x, -c.y)), XBRZ_SAME_M) || withinY255(O, at3x3(o + vec2(-c.x, c.y)), XBRZ_SAME_M)) return 0.0;
  return wordLine45(vtxSec(c, kH ? vec2(c.x, 0.0) : vec2(0.0, c.y)));
}
vec4 diagStroke41(vec4 res, bool loneE, vec4 pairSq)
{
  vec3 E = nE;
  vec4 r0 = res;
  for (int i = 0; i < 4; i++)
  {
    vec2 c = cornerOff(i);
    vec4 m = vtxCorner(c);
    float w = dot(r0, m);
    if (BLEND(w) < 0.5 && loneE) { float e41 = edge41(c, r0, E); if (e41 > 0.0) { res = mix(res, vec4(e41), m); w = e41; } }
    float t = lineType41(w);
    if (BLEND(w) < 0.5 || abs(t) < 0.5) continue;
    if (!loneE && (dot(pairSq, m) >= SQ255(XBRZ_SAME_M)
                   || min(c.x > 0.0 ? sFSq : sDSq, c.y > 0.0 ? sHSq : sBSq) < SQ255(XBRZ_SAME_M))) continue;
    for (int j = 0; j < 2; j++)
    {
      vec2 n = j == 0 ? vec2(c.x, 0.0) : vec2(0.0, c.y);
      float wn = dot(cardInfo(n), vtxCorner(-c));
      if (BLEND(wn) < 0.5 || lineType41(wn) != -t) continue;
      vec2 o = c - n;
      if (!loneE && lone41Card(n) && lone41Card(o))
      { res -= m * (BIT_SHALLOW * FLAG(w, BIT_SHALLOW) + BIT_STEEP * FLAG(w, BIT_STEEP)); break; }
      vec2 q = -c + c * abs(n);
      if (loneE && withinY255(E, at3x3(n + q), XBRZ_SAME_M) && lone41(n + q))
      { res -= m * (BIT_LINE + BIT_SHALLOW * FLAG(w, BIT_SHALLOW) + BIT_STEEP * FLAG(w, BIT_STEEP)); break; }
    }
  }
  return res;
}

// ---- Rule 43: a dome ----
float dome43(vec2 c, vec2 s, vec2 v)
{
  if (sideSq(-s) >= SQ255(XBRZ_SAME_M)) return 0.0;
  vec3 S = cardColor(s), U = cardColor(v);
  if (!withinY255(diagColor(c), U, XBRZ_SAME_M) || !withinY255(diagColor(v - s), U, XBRZ_SAME_M)
      || !withinY255(toYCbCr(P(-2.0 * s.x, -2.0 * s.y)), S, XBRZ_SAME_M)
      || !withinY255(toYCbCr(P(v.x - 2.0 * s.x, v.y - 2.0 * s.y)), U, XBRZ_SAME_M))
    return 0.0;
  return float(BLEND(dot(cardInfo(-s), vtxCorner(c - 2.0 * s))) > 0.5);
}
vec4 domes43(vec4 lost)
{
  vec4 d = vec4(0.0);
  for (int j = 0; j < 8; j++)
  {
    int i = j / 2;
    vec2 c = cornerOff(i);
    vec4 m = vtxCorner(c);
    if (dot(lost - d, m) < 0.5) continue;
    bool alongX = j - 2 * i == 0;
    vec2 s = alongX ? vec2(c.x, 0.0) : vec2(0.0, c.y), v = c - s;
    d += dome43(c, s, v) * m;
  }
  return d;
}

// ---- Rule 44: the end of a dark 1-pixel stroke ----
#define XBRZ_END44 100.0
vec4 strokeEnd44(vec4 res)
{
  vec4 sSq = vec4(sBSq, sFSq, sHSq, sDSq);
  if (dot(vec4(lessThan(sSq, vec4(SQ255(XBRZ_SAME_M)))), vec4(1.0)) != 1.0
      || dot(vec4(greaterThanEqual(sSq, vec4(SQ255(XBRZ_END44)))), vec4(1.0)) != 3.0)
    return res;
  vec2 v = sBSq < SQ255(XBRZ_SAME_M) ? vec2(0.0, -1.0) : sFSq < SQ255(XBRZ_SAME_M) ? vec2(1.0, 0.0) : sHSq < SQ255(XBRZ_SAME_M) ? vec2(0.0, 1.0) : vec2(-1.0, 0.0);
  vec2 u = vec2(v.y, v.x);
  if (BLEND(dot(res, vtxCorner(u - v))) > 0.5 && BLEND(dot(res, vtxCorner(-u - v))) > 0.5)
    return res;
  vec3 E = nE;
  float lE = E.x;
  vec3 cTip = cardColor(-v), cU = cardColor(u), cMU = cardColor(-u);
  if (dot(E.yz, E.yz) >= SQ255(50.0)
      || cTip.x < lE + 0.15 || cU.x < lE + 0.15 || cMU.x < lE + 0.15)
    return res;
  ensureDiagColor();
  if (min(min(distSqY(E, gCA), distSqY(E, gCC)), min(distSqY(E, gCG), distSqY(E, gCI))) < SQ255(XBRZ_END44)
      || min(min(gCA.x, gCC.x), min(gCG.x, gCI.x)) < lE + 0.15)
    return res;
  if (min(distSqY(cTip, cU), min(distSqY(cTip, cMU), distSqY(cU, cMU))) >= SQ255(60.0)
      && withinY255(E, at3(2.0 * v), XBRZ_SAME_M)
      && withinY255(cTip, at3(-2.0 * v), XBRZ_SAME_M))
    return res;
  for (int k = 0; k < 2; k++)
  {
    vec2 c = k == 0 ? u - v : -u - v;
    vec4 m = vtxCorner(c);
    if (BLEND(dot(res, m)) > 0.5) continue;
    vec2 k1 = c - v, k2 = 2.0 * c + v;
    vec4 wG = diagInfo(c);
    if ((BLEND(dot(wG, vtxCorner(-c - 2.0 * v))) > 0.5 && withinY255(E, at3(k1), XBRZ_SAME_M))
        || (BLEND(dot(wG, vtxCorner(c + 2.0 * v))) > 0.5 && withinY255(E, at3(k2), XBRZ_SAME_M))) continue;
    res = mix(res, vec4(wordPlain(pickCornerSec(c))), m);
  }
  return res;
}

// ---- Rule 49: a 1-pixel diagonal bar ----
#define XBRZ_BAR49 60.0
vec2 barEnd0(vec3 E)
{
  ensureDiagColor();
  float n = 0.0;
  vec2 c = vec2(0.0);
  vec3 Ccol = E;
  if (withinY255(E, gCA, XBRZ_BAR49)) { n += 1.0; c = vec2(-1.0, -1.0); Ccol = gCA; }
  if (withinY255(E, gCC, XBRZ_BAR49)) { n += 1.0; if (n > 1.5) return vec2(0.0); c = vec2( 1.0, -1.0); Ccol = gCC; }
  if (withinY255(E, gCI, XBRZ_BAR49)) { n += 1.0; if (n > 1.5) return vec2(0.0); c = vec2( 1.0,  1.0); Ccol = gCI; }
  if (withinY255(E, gCG, XBRZ_BAR49)) { n += 1.0; if (n > 1.5) return vec2(0.0); c = vec2(-1.0,  1.0); Ccol = gCG; }
  if (n < 0.5 || !withinY255(E, Ccol, XBRZ_SAME_M)) return vec2(0.0);
  float lE = E.x, l1 = (c.x > 0.0 ? nF.x : nD.x), l2 = (c.y > 0.0 ? nH.x : nB.x);
  if ((lE - l1) * (lE - l2) <= 0.0) return vec2(0.0);
  if (BLEND(dot(cardInfo(vec2(c.x, 0.0)), vtxCorner(vec2(-c.x, c.y)))) < 0.5 ||
      BLEND(dot(cardInfo(vec2(0.0, c.y)), vtxCorner(vec2(c.x, -c.y)))) < 0.5) return vec2(0.0);
  if (withinY255(E, at3(vec2(2.0 * c.x, 0.0)), XBRZ_BAR49)
      || withinY255(E, at3(vec2(0.0, 2.0 * c.y)), XBRZ_BAR49)
      || withinY255(E, at3(vec2(2.0 * c.x, c.y)), XBRZ_BAR49)
      || withinY255(E, at3(vec2(c.x, 2.0 * c.y)), XBRZ_BAR49))
    return vec2(0.0);
  float d2Sq = distSqY(E, at3(2.0 * c));
  if (d2Sq < SQ255(XBRZ_BAR49) && d2Sq >= SQ255(XBRZ_SAME_M)) return vec2(0.0);
  return c;
}
// Zero-color-fetch test: true iff cardinal neighbor q cuts corner k using center E (-q)
// (used when the other neighbor of q at corner k is already proven >= 15 from E).
bool cutsToCenter(vec2 q, vec2 k)
{
  float w = dot(cardInfo(q), vtxCorner(k));
  if (BLEND(w) < 0.5) return false;
  bool hz = k.x * k.y > 0.0, sec = FLAG(w, BIT_SEC) > 0.5;
  vec2 p = (hz == sec) ? vec2(0.0, k.y) : vec2(k.x, 0.0);
  return dot(p, q) < -0.5;
}
bool goesOn(vec2 k)
{
  // Caller guarantees minSideSq >= 60^2 (so cutsIn(k,-k,E) is always false) and dist(E,k) >= 60
  return cutsToCenter(vec2(k.x, 0.0), vec2(-k.x, k.y)) || cutsToCenter(vec2(0.0, k.y), vec2(k.x, -k.y));
}

// ---- Rule 41b/c: true 45-degree convex apex (strip colliding 2:1 pinch + complete multi-tone 45-deg edge) ----
// Zero-color-fetch test: caller's v45 guarantees both candidate paint pixels (E and s-u/-s-u) are within 15 of E.
bool hasLine45(vec2 q, vec2 k)
{
  float w = dot(cardInfo(q), vtxCorner(k));
  return BLEND(w) >= 0.5 && FLAG(w, BIT_LINE) >= 0.5
      && FLAG(w, BIT_SHALLOW) + FLAG(w, BIT_STEEP) + FLAG(w, BIT_LONG3) + FLAG(w, BIT_LONG4) < 0.5;
}
vec4 apex41(vec4 res, vec4 pairSq, vec4 minCornerSq)
{
  vec4 c41 = cut4(res) * FLAG(res, BIT_LINE);
  vec4 is21 = c41 * vec4(equal(FLAG(res, BIT_LONG3) + FLAG(res, BIT_LONG4), vec4(0.0)));
  vec4 f16 = FLAG(res, BIT_SHALLOW), f64 = FLAG(res, BIT_STEEP);
  vec4 sh41 = is21 * f16 * (1.0 - f64);
  vec4 st41 = is21 * f64 * (1.0 - f16);
  vec4 colEdge = vec4(
    max(sh41.x * c41.y, st41.y * c41.x),
    max(sh41.y * c41.z, st41.z * c41.y),
    max(sh41.z * c41.w, st41.w * c41.z),
    max(sh41.w * c41.x, st41.x * c41.w));
  vec4 validG4 = (1.0 - cut4(res)) * vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_SAME_M))))
               * vec4(lessThan(pairSq, minCornerSq))
               * vec4(greaterThanEqual(minCornerSq, vec4(mincSq)));
  vec4 pA = is21 * (1.0 - f64);
  vec4 pB = is21 * (1.0 - f16);
  vec4 g4Edge = vec4(max(validG4.x * pB.y, validG4.y * pA.x),
                     max(validG4.y * pB.z, validG4.z * pA.y),
                     max(validG4.z * pB.w, validG4.w * pA.z),
                     max(validG4.w * pB.x, validG4.x * pA.w));
  if (dot(colEdge + g4Edge, vec4(1.0)) < 0.5) return res;
  ensureDiagColor();
  bool sA = withinY255(nE, gCA, XBRZ_SAME_M);
  bool sI = withinY255(nE, gCI, XBRZ_SAME_M);
  if (sA == sI) return res;
  bool sC = withinY255(nE, gCC, XBRZ_SAME_M);
  bool sG = withinY255(nE, gCG, XBRZ_SAME_M);
  if (sC == sG) return res;
  vec4 l45 = is21 * (1.0 - f16) * (1.0 - f64);
  vec4 v45 = vec4(float(sG && sI && !sA && !sC), float(sA && sG && !sC && !sI),
                  float(sA && sC && !sG && !sI), float(sC && sI && !sA && !sG));
  vec4 actCol = colEdge * v45, actG4 = g4Edge * v45;
  if (dot(actCol + actG4, vec4(1.0)) < 0.5) return res;
  vec4 fixEdge = vec4(0.0);
  for (int k = 0; k < 4; k++)
  {
    vec4 ek = cornerMask(k);
    float doC = dot(actCol, ek), doG = dot(actG4, ek);
    if (doC + doG < 0.5) continue;
    vec2 u = cardOff(k);
    vec2 s = vec2(u.y, -u.x);
    if (withinY255(nE, at3(s - 2.0 * u), XBRZ_SAME_M) && withinY255(nE, at3(-s - 2.0 * u), XBRZ_SAME_M)) continue;
    if (doC > 0.5) fixEdge += ek;
    if (doG > 0.5)
    {
      vec2 c1 = u + s, c2 = u - s;
      vec4 m1 = vtxCorner(c1), m2 = vtxCorner(c2);
      // loneE guarantees !cutsIn(c1,-c1,nE) & !cutsIn(c2,-c2,nE), and validG4.m1 & validG4.m2 are mutually exclusive
      if (dot(validG4, m1) > 0.5)
      {
        if (hasLine45(s, -c1) && !cutsToCenter(u, c1 - 2.0 * u) && (dot(l45, m2) > 0.5 || hasLine45(-s, -c2)))
        {
          res = mix(res, vec4(wordLine45(false)), m1);
          if (dot(st41, m2) > 0.5) fixEdge += ek;
        }
      }
      else if (dot(validG4, m2) > 0.5)
      {
        if (hasLine45(-s, -c2) && !cutsToCenter(u, c2 - 2.0 * u) && (dot(l45, m1) > 0.5 || hasLine45(s, -c1)))
        {
          res = mix(res, vec4(wordLine45(true)), m2);
          if (dot(sh41, m1) > 0.5) fixEdge += ek;
        }
      }
    }
  }
  fixEdge = min(fixEdge, vec4(1.0));
  res -= BIT_SHALLOW * (sh41 * fixEdge) + BIT_STEEP * (st41 * fixEdge.wxyz);
  return res;
}

// ---- Rule 48: lone shades along a stroke ----
#define XBRZ_SHADE48 60.0
float adjPairMinSq(vec2 a, vec4 pairSq)
{
  return a.y < -0.5 ? min(pairSq.x, pairSq.y)
       : a.y >  0.5 ? min(pairSq.z, pairSq.w)
       : a.x >  0.5 ? min(pairSq.y, pairSq.z)
                    : min(pairSq.w, pairSq.x);
}

// 45. the dark side of a mid-tone stroke's end
vec4 applyRule45(vec4 res, vec4 pairSq, vec4 minCornerSq, vec4 maxCornerSq)
{
  vec4 cw45 = rIsPure21(res) * vec4(notEqual(BLEND(res), vec4(2.0)))
            * vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_TIER_TONE))))
            * vec4(lessThan(maxCornerSq, vec4(SQ255(XBRZ_MATCH_EDGE))))
            * vec4(greaterThanEqual(minCornerSq, vec4(SQ255(XBRZ_TIER_TONE))));
  if (dot(cw45, vec4(1.0)) <= 0.0) return res;
  vec4 cAny = cut4(res);
  vec4 sq = vec4(0.0);
  for (int k = 0; k < 4; k++)
  {
    vec2 u = cardOff(k);
    if (sideSq(u) >= SQ255(XBRZ_SAME_M)) continue;
    vec2 s = vec2(-u.y, u.x);
    for (int j = 0; j < 2; j++)
    {
      vec2 sd = j == 0 ? s : -s;
      vec2 c = sd - u;
      vec4 m = vtxCorner(c);
      if (dot(cw45, m) < 0.5 || dot(cAny, vtxCorner(-sd - u)) > 0.5) continue;
      if (sideSq(-sd) < SQ255(80.0)) continue;
      if (distSqY(nE, diagColor(c)) >= SQ255(XBRZ_MATCH_EDGE)) continue;
      sq += m;
    }
  }
  return res * (1.0 - min(sq, vec4(1.0)));
}

// 26d, 48a & 48b: unified 2:1-vs-45-deg collision downgrade (shares slope21Offsets loop, cardInfo, diagColor)
vec4 downgrade21Collision(vec4 res, vec4 pairSq, vec4 minCornerSq, float minSideSq, float maxSideSq, bool loneE)
{
  vec4 cw48 = rIsPure21(res);
  if (dot(cw48, vec4(1.0)) <= 0.5) return res;
  vec4 shM = FLAG(res, BIT_SHALLOW);
  vec4 secM = FLAG(res, BIT_SEC);
  vec4 ln21D = cw48 * cut4(res.zwxy) * rIsLine45(res.zwxy);
  bool can48a = maxSideSq >= SQ255(XBRZ_SAME_M) && minSideSq < SQ255(XBRZ_SHADE48);
  vec4 dropS = vec4(0.0), dropT = vec4(0.0);
  for (int k = 0; k < 4; k++)
  {
    vec4 m = cornerMask(k);
    if (dot(cw48, m) < 0.5) continue;
    bool isSh = dot(shM, m) > 0.5;
    vec2 nbrOff, othOff;
    slope21Offsets(k, isSh, nbrOff, othOff);
    vec4 oppM = m.zwxy;
    vec4 rS = cardInfo(nbrOff);
    float nw = dot(rS, oppM);
    if (BLEND(nw) < 0.5) continue;
    // Crossed opposite 2:1 cuts on a shared edge where both sides form close-color 45-deg diagonals (pair < 15):
    // downgrading both to 45 deg eliminates the X-crossing color-swap spike and aligns the diagonal smoothly.
    if (FLAG(nw, BIT_LINE) > 0.5 && (FLAG(nw, BIT_SHALLOW) > 0.5) == isSh && (FLAG(nw, BIT_STEEP) > 0.5) != isSh
        && FLAG(nw, BIT_LONG3) + FLAG(nw, BIT_LONG4) < 0.5
        && dot(pairSq, m) < SQ255(XBRZ_SAME_M) && sideSq(nbrOff) >= SQ255(XBRZ_SAME_M))
    {
      if (distSqY(nE, diagColor(nbrOff - othOff)) < SQ255(XBRZ_SAME_M))
      {
        if (isSh) dropS += m; else dropT += m;
        continue;
      }
    }
    bool nwOpp21 = FLAG(nw, BIT_LINE) > 0.5 && (FLAG(nw, BIT_SHALLOW) > 0.5) != isSh && (FLAG(nw, BIT_STEEP) > 0.5) == isSh
                && FLAG(nw, BIT_LONG3) + FLAG(nw, BIT_LONG4) < 0.5;
    bool nwIs45 = dot(rIsLine45(rS), oppM) >= 0.5;
    if (!nwIs45 && !nwOpp21) continue;
    vec2 extOff = nbrOff - othOff;
    vec3 Nc = cardColor(nbrOff), Xc = diagColor(extOff);
    float dEXSq = distSqY(nE, Xc), dNXSq = distSqY(Nc, Xc);
    bool nwPaintsE = (FLAG(nw, BIT_SEC) > 0.5) == isSh;
    bool ePaintsN = (dot(secM, m) > 0.5) == isSh;
    bool ok = false;
    if (nwPaintsE)
    {
      if (!ePaintsN && (dEXSq >= SQ255(XBRZ_SAME_M) || (nwIs45 && distSqY(cardColor(othOff), Xc) >= SQ255(XBRZ_SAME_M)))
          && dot(pairSq, m) >= SQ255(XBRZ_TIER_TONE) && dot(minCornerSq, m) >= SQ255(XBRZ_JUNC4))
        ok = true;
      else if (nwIs45 && dot(pairSq, m) < SQ255(XBRZ_SAME_M) && dNXSq >= SQ255(XBRZ_SAME_M)
               && ((dEXSq < SQ255(XBRZ_SAME_M) && dNXSq > dEXSq)
                   || (dEXSq > max(sideSq(nbrOff), dNXSq) && sideSq(nbrOff) >= SQ255(XBRZ_SAME_M))))
        ok = true;
      else if (nwIs45 && can48a && ePaintsN)
      {
        float dASq = sideSq(nbrOff);
        if (dASq >= SQ255(XBRZ_SAME_M) && dASq < SQ255(XBRZ_SHADE48)
            && ((loneE && withinY255(Nc, cardColor(-nbrOff), XBRZ_SAME_M))
             || (adjPairMinSq(nbrOff, pairSq) >= SQ255(XBRZ_SAME_M) && withinY255(nE, at3(2.0 * nbrOff), XBRZ_SAME_M))))
          ok = true;
      }
    }
    else if (nwIs45)
    {
      if (dot(pairSq, m) < SQ255(XBRZ_SAME_M) && dNXSq >= SQ255(XBRZ_SAME_M) && dNXSq > dEXSq)
        ok = true;
      else
      {
        float dOXSq = distSqY(cardColor(othOff), Xc);
        if (!ePaintsN && dot(pairSq, m) >= SQ255(XBRZ_JUNC4) && dNXSq >= SQ255(XBRZ_JUNC4) && dOXSq >= SQ255(XBRZ_TIER_TONE)
            && withinY255(nE, cardColor(-othOff), XBRZ_SAME_M)
            && dot(cut4(cardInfo(-othOff)), vec4(1.0)) < 0.5)
          ok = true;
        if (!ok && dot(ln21D, m) > 0.5 && dEXSq >= SQ255(XBRZ_SAME_M) && dOXSq >= SQ255(XBRZ_TIER_TONE))
        {
          float wO = dot(cardInfo(othOff), oppM);
          bool hit45 = BLEND(wO) > 0.5 && FLAG(wO, BIT_LINE) > 0.5 && wO < 15.5;
          if (!hit45)
          {
            float wD = dot(diagInfo(nbrOff + othOff), oppM);
            hit45 = BLEND(wD) > 0.5 && FLAG(wD, BIT_LINE) > 0.5 && wD < 15.5;
          }
          if (hit45)
          {
            float xw = dot(diagInfo(extOff), oppM);
            if (FLAG(xw, BIT_SHALLOW) + FLAG(xw, BIT_STEEP) < 0.5)
              ok = true;
          }
        }
        if (!ok && min(min(dNXSq, dOXSq), dEXSq) >= SQ255(XBRZ_JUNC4))
        {
          bool ePaintsT = !ePaintsN || dot(pairSq, m) < SQ255(XBRZ_SAME_M);
          bool contT = false;
          if (ePaintsT)
          {
            float tw = dot(cardInfo(othOff), oppM);
            contT = BLEND(tw) > 0.5 && FLAG(tw, BIT_LINE) > 0.5 && (FLAG(tw, BIT_SHALLOW) > 0.5) == isSh && (FLAG(tw, BIT_STEEP) > 0.5) != isSh;
          }
          if (!contT)
          {
            float mw = dot(cardInfo(-othOff), m);
            if (!(BLEND(mw) > 0.5 && FLAG(mw, BIT_LINE) > 0.5 && (FLAG(mw, BIT_SHALLOW) > 0.5) == isSh && (FLAG(mw, BIT_STEEP) > 0.5) != isSh))
              ok = true;
          }
        }
      }
    }
    if (ok) { if (isSh) dropS += m; else dropT += m; }
  }
  return res - (BIT_SHALLOW * dropS + BIT_STEEP * dropT);
}

// 48c: bright phantom wedge cut into a turning dark 2:1 outline whose long side already cuts Pc's touching corner
vec4 applyRule48c(vec4 res, vec4 pairSq)
{
  // 48c. bright phantom wedge cut into a turning dark 2:1 outline whose long side already cuts Pc's touching corner
  vec4 sumSq = vec4(sDSq + sBSq, sBSq + sFSq, sFSq + sHSq, sHSq + sDSq);
  vec4 cw48c = cut4(res) * (1.0 - FLAG(res, BIT_SHALLOW)) * (1.0 - FLAG(res, BIT_STEEP))
             * vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_JUNC4))))
             * vec4(greaterThan(pairSq, sumSq));
  if (dot(cw48c, vec4(1.0)) > 0.5)
  {
    vec4 secM = FLAG(res, BIT_SEC);
    vec4 sq48c = vec4(0.0);
    for (int k = 0; k < 4; k++)
    {
      vec2 c = cornerOff(k);
      vec4 m = vtxCorner(c);
      if (dot(cw48c, m) < 0.5) continue;
      bool s1 = dot(secM, m) > 0.5;
      vec2 pOff, qOff;
      paintPairOffsets(k, c, s1, pOff, qOff);
      vec3 Pc = cardColor(pOff), Qc = cardColor(qOff);
      if (Qc.x > 0.25 || Qc.x >= nE.x - 0.05 || Pc.x <= nE.x + 0.05) continue;
      vec4 oppM = vtxCorner(-c);
      if (BLEND(dot(diagInfo(c), oppM)) > 0.5) continue;
      vec4 rP = cardInfo(pOff);
      float pw = dot(rP, m);
      if (BLEND(pw) < 0.5 || FLAG(pw, BIT_LINE) < 0.5 || BLEND(dot(rP, oppM)) > 0.5) continue;
      bool p21 = s1 ? (FLAG(pw, BIT_STEEP) > 0.5 && FLAG(pw, BIT_SHALLOW) < 0.5) : (FLAG(pw, BIT_SHALLOW) > 0.5 && FLAG(pw, BIT_STEEP) < 0.5);
      if (!p21) continue;
      if (BLEND(dot(cardInfo(qOff), oppM)) < 0.5) continue;
      if (distSqY(Qc, diagColor(c)) >= SQ255(XBRZ_SAME_M)) continue;
      sq48c += m;
    }
    res *= 1.0 - min(sq48c, vec4(1.0));
  }
  return res;
}

// 49. a 1-pixel diagonal bar ends even
vec4 applyRule49(vec4 res, vec4 res0, vec4 pairSq, float minSideSq, float maxSideSq)
{
  vec3 E = nE;
  if (minSideSq >= SQ255(XBRZ_BAR49))
  {
    vec2 c = barEnd0(E);
    if (c != vec2(0.0))
    {
      vec2 s1 = vec2(c.x, -c.y), s2 = vec2(-c.x, c.y), e = -c;
      vec4 m1 = vtxCorner(s1), m2 = vtxCorner(s2), me = vtxCorner(e);
      vec3 R1 = e.x > 0.0 ? nF : nD, R2 = e.y > 0.0 ? nH : nB;
      vec3 C1 = c.x > 0.0 ? nF : nD, C2 = c.y > 0.0 ? nH : nB;
      vec3 cS1 = s1.y < 0.0 ? (s1.x < 0.0 ? gCA : gCC) : (s1.x < 0.0 ? gCG : gCI);
      vec3 cS2 = s2.y < 0.0 ? (s2.x < 0.0 ? gCA : gCC) : (s2.x < 0.0 ? gCG : gCI);
      vec3 cE  = e.y  < 0.0 ? (e.x  < 0.0 ? gCA : gCC) : (e.x  < 0.0 ? gCG : gCI);
      bool plug = dot(pairSq, me) < SQ255(XBRZ_SAME_M)
               && !withinY255(R1, C1, XBRZ_SAME_M) && !withinY255(R1, C2, XBRZ_SAME_M)
               && !withinY255(R2, C1, XBRZ_SAME_M) && !withinY255(R2, C2, XBRZ_SAME_M);
      bool ok1 = dot(pairSq, m1) < SQ255(100.0) || withinY255(C1, cS1, 100.0);
      bool ok2 = dot(pairSq, m2) < SQ255(100.0) || withinY255(C2, cS2, 100.0);
      if (!plug && ok1 && BLEND(dot(res, m1)) < 0.5 && !goesOn(s1)) res = mix(res, vec4(wordLine45(s1.x * s1.y <= 0.0)), m1);
      if (!plug && ok2 && BLEND(dot(res, m2)) < 0.5 && !goesOn(s2)) res = mix(res, vec4(wordLine45(s2.x * s2.y > 0.0)), m2);
      float lE = E.x, lA = cE.x, lS = 0.5 * (C1.x + C2.x);
      bool wrap49 = distSqY(C1, C2) >= SQ255(100.0) && dot(pairSq, me) >= SQ255(XBRZ_BAR49)
                 && (withinY255(R1, C2, XBRZ_SAME_M) || withinY255(R2, C1, XBRZ_SAME_M));
      if (!wrap49 && (BLEND(dot(res, me)) < 0.5 || FLAG(dot(res, me), BIT_LINE) < 0.5) && (lA - lS) * (lE - lS) <= 0.0 && !goesOn(e))
        res = mix(res, vec4(wordLine45(pickCornerSec(e))), me);
    }
  }
  vec4 c49 = cut4(res);
  if (maxSideSq >= SQ255(XBRZ_BAR49) && dot(c49, vec4(1.0)) > 0.0)
  {
    vec4 c0 = cut4(res0);
    vec4 p15 = vec4(lessThan(pairSq, vec4(SQ255(XBRZ_SAME_M))));
    vec4 p60 = vec4(lessThan(pairSq, vec4(SQ255(XBRZ_BAR49))));
    vec4 sec49 = FLAG(res, BIT_SEC);
    vec4 q49 = vec4(
      c49.x * (1.0 - sec49.x) * p15.y * (1.0 - p60.x) * c0.y + c49.y * sec49.y * p15.x * (1.0 - p60.y) * c0.x,
      c49.y * (1.0 - sec49.y) * p15.z * (1.0 - p60.y) * c0.z + c49.z * sec49.z * p15.y * (1.0 - p60.z) * c0.y,
      c49.z * (1.0 - sec49.z) * p15.w * (1.0 - p60.z) * c0.w + c49.w * sec49.w * p15.z * (1.0 - p60.w) * c0.z,
      c49.w * (1.0 - sec49.w) * p15.x * (1.0 - p60.w) * c0.x + c49.x * sec49.x * p15.w * (1.0 - p60.x) * c0.w)
      * vec4(greaterThanEqual(vec4(sBSq, sFSq, sHSq, sDSq), vec4(SQ255(XBRZ_BAR49))));
    if (dot(q49, vec4(1.0)) > 0.5)
    {
      for (int q = 0; q < 4; q++)
      {
        float qOn = q == 0 ? q49.x : (q == 1 ? q49.y : (q == 2 ? q49.z : q49.w));
        if (qOn < 0.5) continue;
        vec2 n  = cardOff(q);
        vec3 En = q == 0 ? nB : (q == 1 ? nF : (q == 2 ? nH : nD));
        vec2 cn = q == 0 ? (p15.y > 0.5 ? vec2( 1.0,  1.0) : vec2(-1.0,  1.0))
                : q == 1 ? (p15.z > 0.5 ? vec2(-1.0,  1.0) : vec2(-1.0, -1.0))
                : q == 2 ? (p15.w > 0.5 ? vec2(-1.0, -1.0) : vec2( 1.0, -1.0))
                         : (p15.x > 0.5 ? vec2( 1.0, -1.0) : vec2( 1.0,  1.0));
        vec2 sideDir = cn + n;
        vec2 k = n - sideDir;
        vec3 pCol = cardColor(-sideDir);
        vec3 other = diagColor(n + sideDir);
        if (!withinY255(pCol, other, XBRZ_SAME_M) || withinY255(En, other, XBRZ_BAR49)) continue;
        if ((En.x - nE.x) * (En.x - other.x) <= 0.0) continue;
        vec3 cK = diagColor(k);
        if (withinY255(En, cK, XBRZ_BAR49)) continue;
        if (!(withinY255(nE, cK, 100.0) || sideSq(-sideDir) < SQ255(100.0))) continue;
        if (BLEND(dot(diagInfo(n + sideDir), vtxCorner(-(n + sideDir)))) < 0.5) continue;
        if (withinY255(En, at3(2.0 * n), XBRZ_BAR49)) continue;
        if (withinY255(En, at3(2.0 * n + sideDir), XBRZ_BAR49) || withinY255(En, at3(2.0 * n - sideDir), XBRZ_BAR49)) continue;
        if (withinY255(En, at3x3(n + vec2(2.0 * cn.x, 0.0)), XBRZ_BAR49)
            || withinY255(En, at3x3(n + vec2(0.0, 2.0 * cn.y)), XBRZ_BAR49)
            || withinY255(En, at3x3(n + vec2(2.0 * cn.x, cn.y)), XBRZ_BAR49)
            || withinY255(En, at3x3(n + vec2(cn.x, 2.0 * cn.y)), XBRZ_BAR49))
          continue;
        float d2Sq = distSqY(En, at3(n + 2.0 * cn));
        if (d2Sq < SQ255(XBRZ_BAR49) && d2Sq >= SQ255(XBRZ_SAME_M)) continue;
        res = mix(res, vec4(0.0), vtxCorner(k));
      }
    }
  }
  return res;
}
// ============================================================================================
// Match pass — 4-color junction, ramp, dot, and convex bevel rules (Rules 38-40, 42b)
// ============================================================================================

// ---- Rule 38: a pixel kept whole at a junction of four colors ----
bool keptWhole(vec2 n)
{
  if (dot(cut4(cardInfo(n)), vec4(1.0)) > 0.5) return false;
  return dot(tombLine(INFO_RAW_AT(n.x, n.y)), vec4(1.0)) > 0.5;
}
bool keptWholeCached(vec2 n, inout vec4 kwCache)
{
  vec4 km = vec4(n.y < -0.5, n.x > 0.5, n.y > 0.5, n.x < -0.5);
  float cached = dot(kwCache, km);
  if (cached > -0.5) return cached > 0.5;
  bool v = keptWhole(n);
  kwCache = mix(kwCache, vec4(float(v)), km);
  return v;
}
#define XBRZ_STEP38 0.5
vec4 junc4(vec4 res, vec4 resRaw, vec4 pairSq, vec4 minCornerSq)
{
  vec4 cRes = cut4(res);
  vec4 is45_38 = rIsLine45(res);
  vec4 jm = cRes * vec4(lessThan(FLAG(res, BIT_SHALLOW) + FLAG(res, BIT_STEEP), vec4(0.5)))
          * vec4(greaterThan(minCornerSq, vec4(SQ255(XBRZ_JUNC4))))
          * vec4(greaterThan(pairSq, vec4(SQ255(XBRZ_JUNC4))));
  vec4 jmEye = cRes * is45_38
             * vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_JUNC4))))
             * vec4(greaterThanEqual(minCornerSq, vec4(SQ255(60.0))));
  vec4 jm45 = cRes * is45_38 * vec4(greaterThanEqual(pairSq, vec4(SQ255(40.0))));
  vec4 jm21 = rIsPure21(res) * vec4(greaterThan(pairSq, vec4(SQ255(XBRZ_JUNC4))));
  vec4 jmWall = float(nE.x <= 0.30 && dot(nE.yz, nE.yz) < SQ255(50.0)) * cRes * FLAG(res, BIT_LINE)
              * vec4(greaterThan(pairSq, vec4(SQ255(100.0))));
  if (dot(max(max(jm, jmWall), max(max(jmEye, jm45), jm21)), vec4(1.0)) < 0.5) return res;
  ensureCardInfo();
  jmEye *= gNoCardVtx; jm45 *= gNoCardVtx; jm21 *= gNoCardVtx;
  if (dot(max(max(jm, jmWall), max(max(jmEye, jm45), jm21)), vec4(1.0)) < 0.5) return res;
  ensureDiagInfo();
  ensureDiagColor();
  vec4 kwCache = vec4(-1.0);
  vec3 E = nE;
  for (int i = 0; i < 4; i++)
  {
    vec2 c = cornerOff(i);
    vec4 m = vtxCorner(c);
    bool doJm = dot(jm, m) >= 0.5;
    bool doEye = dot(jmEye, m) >= 0.5;
    bool do45 = dot(jm45, m) >= 0.5;
    bool do21 = dot(jm21, m) >= 0.5;
    bool doWall = dot(jmWall, m) >= 0.5;
    if (!doJm && !doEye && !do45 && !do21 && !doWall) continue;
    vec3 Ch = c.x > 0.0 ? nF : nD, Cv = c.y > 0.0 ? nH : nB;
    vec3 X = diagColor(c);
    float dEXSq = distSqY(E, X), dChXSq = distSqY(Ch, X), dCvXSq = distSqY(Cv, X);
    float dXMinSq = min(dEXSq, min(dChXSq, dCvXSq));
    vec4 oppM = vtxCorner(-c);
    float wx = dot(diagInfo(c), oppM);
    float wc = dot(res, m);
    // Rule 26e: 45-deg line cutting a straight 2px light sclera E tucked inside two orthogonal uncut dark bars
    if (doEye && BLEND(wx) < 0.5)
    {
      vec2 pOff, qOff;
      paintPairOffsets(i, c, FLAG(wc, BIT_SEC) > 0.5, pOff, qOff);
      vec3 Pc = cardColor(pOff), Qc = cardColor(qOff);
      if (max(Pc.x, Qc.x) <= E.x - 0.15
          && withinY255(E, cardColor(-qOff), XBRZ_SAME_M) && !withinY255(E, cardColor(-pOff), XBRZ_SAME_M)
          && withinY255(Qc, X, XBRZ_SAME_M) && withinY255(Pc, diagColor(pOff - qOff), XBRZ_SAME_M)
          && dot(cut4(cardInfo(pOff)), vec4(1.0)) < 0.5
          && dot(cut4(cardInfo(qOff)), vec4(1.0)) < 0.5
          && dot(cut4(diagInfo(c)), vec4(1.0)) < 0.5)
      {
        res = mix(res, vec4(0.0), m);
        continue;
      }
    }
    // Rule 26c: dark low-chroma outline leaking a lighter off-ramp color across a > 100 YCbCr flat wall
    if (doWall && BLEND(wx) < 0.5)
    {
      vec2 pOff, qOff;
      paintPairOffsets(i, c, FLAG(wc, BIT_SEC) > 0.5, pOff, qOff);
      vec3 Pc = cardColor(pOff), Qc = cardColor(qOff);
      if (Pc.x >= E.x + 0.10)
      {
        float qw = dot(cardInfo(qOff), oppM);
        vec4 rPc = cardInfo(pOff);
        if (BLEND(qw) > 0.5 && FLAG(qw, BIT_LINE) > 0.5
            && dot(cut4(rPc) * FLAG(rPc, BIT_LINE), vec4(1.0)) <= 0.5
            && distSqY(Qc, X) < SQ255(XBRZ_SAME_M))
        {
          vec3 dQP = diagColor(qOff - pOff), dPQ = diagColor(pOff - qOff);
          if (withinY255(E, dQP, XBRZ_SAME_M))
          {
            vec3 eqV = Qc - E;
            float tP = clamp(dot(Pc - E, eqV) / max(dot(eqV, eqV), SAFE_EPS), 0.0, 1.0);
            vec3 perpV = Pc - (E + tP * eqV);
            if (dot(perpV, perpV) >= SQ255(24.0)
                && distSqY(Pc, dQP) >= SQ255(XBRZ_JUNC4) && distSqY(Pc, dPQ) >= SQ255(XBRZ_JUNC4)
                && !withinY255(Pc, at3(2.0 * pOff), XBRZ_SAME_M)
                && withinY255(Qc, at3(2.0 * qOff), XBRZ_SAME_M))
            {
              res = mix(res, vec4(0.0), m);
              continue;
            }
          }
        }
      }
    }
    float wd1 = dot(diagInfo(vec2(c.x, -c.y)), m);
    float wd2 = dot(diagInfo(vec2(-c.x, c.y)), m);
    bool noDiagLine = !(BLEND(wd1) > 0.5 && FLAG(wd1, BIT_LINE) > 0.5)
                   && !(BLEND(wd2) > 0.5 && FLAG(wd2, BIT_LINE) > 0.5);
    bool noWxLine = !(BLEND(wx) > 0.5 && FLAG(wx, BIT_LINE) > 0.5);
    // 90-deg straight-wall strong L-corner bitten by a 45-deg cut across two mismatched outer walls
    if (doEye && dot(minCornerSq, m) >= SQ255(64.0) && dXMinSq >= SQ255(XBRZ_JUNC4) && BLEND(wd1) < 0.5 && BLEND(wd2) < 0.5
        && sideSq(vec2(-c.x, 0.0)) < SQ255(XBRZ_SAME_M) && sideSq(vec2(0.0, -c.y)) < SQ255(XBRZ_SAME_M)
        && withinY255(Ch, diagColor(vec2(c.x, -c.y)), XBRZ_SAME_M)
        && withinY255(Cv, diagColor(vec2(-c.x, c.y)), XBRZ_SAME_M))
    {
      res = mix(res, vec4(0.0), m);
      continue;
    }
    // Unified 45-deg junction guard: chaotic 4-color junction (all 6 pairs >= 60, blocked or isolated)
    // or isolated 45-deg cut beside a Rule-2 keptWhole neighbor against a straight wall (X~Cv or X~Ch).
    if (do45 && noWxLine)
    {
      float min6Sq = min(min(dot(minCornerSq, m), dot(pairSq, m)), dXMinSq);
      bool chaotic4 = min6Sq >= SQ255(60.0) && (noDiagLine || rawBlocked45(dot(resRaw, m)));
      bool kwWall = noDiagLine
                 && ((dChXSq >= SQ255(40.0) && dCvXSq < SQ255(40.0) && keptWholeCached(vec2(c.x, 0.0), kwCache))
                  || (dCvXSq >= SQ255(40.0) && dChXSq < SQ255(40.0) && keptWholeCached(vec2(0.0, c.y), kwCache)));
      if (chaotic4 || kwWall)
      {
        res = mix(res, vec4(0.0), m);
        continue;
      }
    }
    // Unified 2:1 junction guard: drop wrong-color 2:1 painting an uncut long-edge neighbor (ePaintsNbr),
    // or an isolated uncontinued 2:1 ramp at a 4-color junction (!othCont && noDiagLine).
    if (do21 && dXMinSq > SQ255(39.0) && noWxLine)
    {
      vec2 nbrOff, othOff, pOff, qOff;
      slope21Offsets(i, FLAG(wc, BIT_SHALLOW) > 0.5, nbrOff, othOff);
      paintPairOffsets(i, c, FLAG(wc, BIT_SEC) > 0.5, pOff, qOff);
      float nw = dot(cardInfo(nbrOff), vtxCorner(-c));
      bool ePaintsNbr = dot(pOff, nbrOff) > 0.5;
      bool drop21 = ePaintsNbr && BLEND(nw) < 0.5
                 && (rawBlocked21(dot(resRaw, m))
                  || (noDiagLine && dot(pairSq, m) > max(sideSq(nbrOff), sideSq(othOff))
                   && withinY255(cardColor(othOff), diagColor(nbrOff - othOff), XBRZ_SAME_M)
                   && !withinY255(cardColor(nbrOff), diagColor(nbrOff - othOff), XBRZ_SAME_M)));
      if (!drop21 && !ePaintsNbr && noDiagLine && sideSq(-othOff) >= SQ255(60.0)
          && !withinY255(cardColor(othOff), diagColor(nbrOff - othOff), XBRZ_SAME_M))
      {
        vec2 dcPair = Ch.yz - Cv.yz;
        drop21 = BLEND(nw) < 0.5 || dot(dcPair, dcPair) > SQ255(16.0);
      }
      if (drop21)
      {
        res = mix(res, vec4(0.0), m);
        continue;
      }
    }
    if (!doJm) continue;
    float lo5Sq = min(min(c.x > 0.0 ? sFSq : sDSq, c.y > 0.0 ? sHSq : sBSq), dXMinSq);
    if (lo5Sq <= SQ255(XBRZ_JUNC4) || dot(pairSq, m) < min((XBRZ_STEP38 * XBRZ_STEP38) * lo5Sq, SQ255(50.0))) continue;
    if (BLEND(wx) < 0.5) continue;
    if (!keptWholeCached(vec2(c.x, 0.0), kwCache) && !keptWholeCached(vec2(0.0, c.y), kwCache)) continue;
    if ((withinY255(diagColor(vec2(c.x, -c.y)), Ch, XBRZ_SAME_M) && withinY255(toYCbCr(P(0.0, 2.0 * c.y)), Cv, XBRZ_SAME_M))
        || (withinY255(diagColor(vec2(-c.x, c.y)), Cv, XBRZ_SAME_M) && withinY255(toYCbCr(P(2.0 * c.x, 0.0)), Ch, XBRZ_SAME_M)))
      continue;
    res = mix(res, vec4(0.0), m);
  }
  return res;
}

// Unified non-line 1 [NORM] / 9 [NORM|SEC] law (runs AFTER Phase 3/4 promotions):
// Stage 1 (per-corner, zero onlyOne): promotes a lone pixel's broken high-contrast same-color 45-deg
//   diagonal back to a 45-deg line, and otherwise keeps a non-line NORM bevel ONLY when pair < 15 AND
//   either (wx == 0 && X ~ Ch ~ Cv) [clean uniform outer corner] or (wx draws a LINE) [backs a live diagonal].
// Stage 2 (symmetric solitary-chip guard): drops any remaining lone non-line NORM corner with no adjacent
//   cut on E when E is a lone pixel (minSide >= 40) or an asymmetric 1px bar (sOh < 15 XOR sOv < 15).
vec4 pruneSolitaryNorm(vec4 res, vec4 pairSq, vec4 minCornerSq, float minSideSq)
{
  vec4 isNorm = vec4(equal(BLEND(res), vec4(1.0))) * (1.0 - FLAG(res, BIT_LINE));
  if (dot(isNorm, vec4(1.0)) < 0.5) return res;
  ensureCardInfo();
  ensureDiagInfo();
  ensureDiagColor();
  vec3 E = nE;
  vec4 drop1 = vec4(0.0), validUni = vec4(0.0), candTip = vec4(0.0);
  for (int i = 0; i < 4; i++)
  {
    vec2 c = cornerOff(i);
    vec4 m = vtxCorner(c);
    if (dot(isNorm, m) < 0.5) continue;
    float wx = dot(diagInfo(c), vtxCorner(-c));
    vec3 Ch = c.x > 0.0 ? nF : nD, Cv = c.y > 0.0 ? nH : nB;
    vec3 X = diagColor(c);
    float pSq = dot(pairSq, m);
    bool wxLine = BLEND(wx) > 0.5 && FLAG(wx, BIT_LINE) > 0.5;
    // Restore a high-contrast same-color 45-deg line across a lone pixel when X and an along-45 neighbor draw it
    if (minSideSq >= SQ255(40.0) && pSq < SQ255(XBRZ_SAME_M) && dot(minCornerSq, m) >= SQ255(100.0)
        && distSqY(E, X) >= SQ255(40.0) && min(distSqY(X, Ch), distSqY(X, Cv)) >= SQ255(40.0) && wxLine)
    {
      float w1 = dot(diagInfo(vec2(c.x, -c.y)), m);
      float w2 = dot(diagInfo(vec2(-c.x, c.y)), m);
      bool d1Ok = BLEND(w1) > 0.5 && FLAG(w1, BIT_LINE) > 0.5 && w1 < 15.5
               && withinY255(toYCbCr(P(2.0 * c.x, -c.y)), Ch, XBRZ_SAME_M);
      bool d2Ok = BLEND(w2) > 0.5 && FLAG(w2, BIT_LINE) > 0.5 && w2 < 15.5
               && withinY255(toYCbCr(P(-c.x, 2.0 * c.y)), Cv, XBRZ_SAME_M);
      if (d1Ok || d2Ok)
      {
        res += BIT_LINE * m;
        continue;
      }
    }
    if (dot(gNoCardVtx, m) < 0.5) continue;
    bool sXCh = withinY255(X, Ch, XBRZ_SAME_M), sXCv = withinY255(X, Cv, XBRZ_SAME_M);
    bool uni = pSq < SQ255(XBRZ_SAME_M) && BLEND(wx) < 0.5 && sXCh && sXCv;
    if (uni) validUni += m;
    if (!(uni || (pSq < SQ255(XBRZ_SAME_M) && wxLine)))
    {
      // Mutual 1<->1 two-color diagonal bridge (Ch~Cv, E~X, wx==NORM) backed by active collinear lines
      // on both sides of the 2x2: promote to a 45-deg line so diagonals stay unbroken across junctions.
      if (pSq < SQ255(XBRZ_SAME_M) && BLEND(wx) > 0.5 && BLEND(wx) < 1.5 && !wxLine
          && withinY255(E, X, XBRZ_SAME_M)
          && dot(rDrawsLine(cardOppH(gIB, gID, gIF, gIH)) + rDrawsLine(cardOppV(gIB, gID, gIF, gIH)), m) > 0.5
          && dot(rDrawsLine(cardSameH(gIB, gID, gIF, gIH)) + rDrawsLine(cardSameV(gIB, gID, gIF, gIH)), m) > 0.5)
      {
        res += BIT_LINE * m;
        continue;
      }
      drop1 += m;
      if (BLEND(wx) < 0.5 && pSq < SQ255(50.0) && dot(minCornerSq, m) >= SQ255(40.0) && (sXCh || sXCv))
        candTip += m;
    }
  }
  drop1 *= 1.0 - candTip * vec4(greaterThan(validUni.wxyz + validUni.yzwx, vec4(0.5)));
  res *= 1.0 - drop1;
  isNorm = vec4(equal(BLEND(res), vec4(1.0))) * (1.0 - FLAG(res, BIT_LINE))
         * gNoCardVtx * vec4(lessThan(cut4(res).wxyz + cut4(res).yzwx, vec4(0.5)));
  if (dot(isNorm, vec4(1.0)) < 0.5) return res;
  for (int i = 0; i < 4; i++)
  {
    vec2 c = cornerOff(i);
    vec4 m = vtxCorner(c);
    if (dot(isNorm, m) < 0.5) continue;
    if (minSideSq >= SQ255(40.0))
    {
      res = mix(res, vec4(0.0), m);
      continue;
    }
    float wx = dot(diagInfo(c), vtxCorner(-c));
    if (BLEND(wx) < 0.5)
    {
      vec3 Ch = c.x > 0.0 ? nF : nD, Cv = c.y > 0.0 ? nH : nB;
      vec3 Oh = c.x > 0.0 ? nD : nF, Ov = c.y > 0.0 ? nB : nH;
      float sOh = c.x > 0.0 ? sDSq : sFSq, sOv = c.y > 0.0 ? sBSq : sHSq;
      bool bar1 = (sOh < SQ255(XBRZ_SAME_M) && sOv >= SQ255(20.0) && distSqY(Ov, Cv) >= SQ255(60.0))
               || (sOv < SQ255(XBRZ_SAME_M) && sOh >= SQ255(20.0) && distSqY(Oh, Ch) >= SQ255(60.0));
      if (bar1) res = mix(res, vec4(0.0), m);
    }
  }
  return res;
}

// Post-Phase-5 cleanup for isolated 45-deg lines at high-contrast 3/4-color corners where no cardinal neighbor cuts the vertex:
// (a) near-tie 45-deg cut with huge pair/diagonal contrast,
// (b) isolated BIT_ARC45 pushing a lone pixel P into a flat wall Q == X with pair > maxCorner,
// (c) isolated BIT_ARC45 at a 4-color orthogonal T-junction (straight Q, parallel P, orthogonal E),
// (d) isolated BIT_ARC45 facing a high-contrast non-line bevel/dot on X (NORM/THIN/SMALL, no BIT_LINE).
vec4 pruneIso45(vec4 res, vec4 pairSq, vec4 maxCornerSq)
{
  vec4 l45 = cut4(res) * FLAG(res, BIT_LINE) * (1.0 - FLAG(res, BIT_SHALLOW)) * (1.0 - FLAG(res, BIT_STEEP))
           * vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_JUNC4))));
  if (dot(l45, vec4(1.0)) < 0.5) return res;
  ensureCardInfo();
  l45 *= gNoCardVtx;
  if (dot(l45, vec4(1.0)) < 0.5) return res;
  ensureDiagInfo();
  ensureDiagColor();
  vec3 E = nE;
  for (int i = 0; i < 4; i++)
  {
    vec2 c = cornerOff(i);
    vec4 m = vtxCorner(c);
    if (dot(l45, m) < 0.5) continue;
    float wx = dot(diagInfo(c), vtxCorner(-c));
    float wc = dot(res, m);
    vec3 X = diagColor(c);
    float dEXSq = distSqY(E, X);
    if (BLEND(wx) > 0.5 && FLAG(wx, BIT_LINE) < 0.5 && FLAG(wc, BIT_ARC45) > 0.5)
    {
      vec3 Ch = c.x > 0.0 ? nF : nD, Cv = c.y > 0.0 ? nH : nB;
      if (min(dEXSq, min(distSqY(Ch, X), distSqY(Cv, X))) >= SQ255(50.0))
        res = mix(res, vec4(0.0), m);
      continue;
    }
    float pSq = dot(pairSq, m);
    if (pSq < SQ255(50.0) || BLEND(wx) > 0.5) continue;
    float aSq = c.x > 0.0 ? sFSq : sDSq, bSq = c.y > 0.0 ? sHSq : sBSq;
    if (pSq >= SQ255(90.0) && dEXSq >= SQ255(100.0) && abs(sqrt(aSq) - sqrt(bSq)) <= (5.0 / 255.0))
    {
      res = mix(res, vec4(0.0), m);
      continue;
    }
    if (FLAG(wc, BIT_ARC45) < 0.5) continue;
    vec2 pOff, qOff;
    paintPairOffsets(i, c, FLAG(wc, BIT_SEC) > 0.5, pOff, qOff);
    vec3 Pc = cardColor(pOff), Qc = cardColor(qOff);
    vec4 rP = cardInfo(pOff), rQ = cardInfo(qOff);
    float dPPsideSq = distSqY(Pc, diagColor(pOff - qOff));
    if (pSq > dot(maxCornerSq, m) && distSqY(Qc, X) < SQ255(XBRZ_SAME_M)
        && dPPsideSq >= SQ255(25.0)
        && dot(cut4(rP) * FLAG(rP, BIT_LINE), vec4(1.0)) < 0.5
        && distSqY(Pc, toYCbCr(P(2.0 * pOff.x, 2.0 * pOff.y))) >= SQ255(25.0))
    {
      res = mix(res, vec4(0.0), m);
      continue;
    }
    float min6Sq = min(min(min(aSq, bSq), min(dEXSq, pSq)), min(distSqY(X, Pc), distSqY(X, Qc)));
    if (min6Sq >= SQ255(25.0) && dot(cut4(rP) + cut4(rQ), vec4(1.0)) < 0.5
        && dPPsideSq < SQ255(XBRZ_SAME_M) && sideSq(-pOff) < SQ255(XBRZ_SAME_M)
        && withinY255(Qc, toYCbCr(P(2.0 * qOff.x, 2.0 * qOff.y)), XBRZ_SAME_M))
      res = mix(res, vec4(0.0), m);
  }
  return res;
}

// ---- Rule 39: a pixel exactly between its two corner colors ----
#define XBRZ_FAR39 100.0
#define XBRZ_MID39 0.1
vec4 tieRamp(vec4 res, vec4 m39)
{
  vec3 E = nE;
  for (int i = 0; i < 4; i++)
  {
    vec2 c = cornerOff(i);
    vec4 m = vtxCorner(c);
    if (dot(m39, m) < 0.5) continue;
    vec3 Nh = c.x > 0.0 ? nF : nD, Nv = c.y > 0.0 ? nH : nB;
    vec3 X = diagColor(c);
    float xdSq = min(distSqY(X, Nh), min(distSqY(X, Nv), distSqY(X, E)));
    if (xdSq <= SQ255(20.0)) continue;
    float wc = dot(res, m);
    bool tie = xdSq > SQ255(XBRZ_FAR39) && FLAG(wc, BIT_SHALLOW) + FLAG(wc, BIT_STEEP) < 0.5;
    if (!tie)
    {
      float aSq = c.x > 0.0 ? sFSq : sDSq, bSq = c.y > 0.0 ? sHSq : sBSq;
      tie = abs(sqrt(aSq) - sqrt(bSq)) < (0.5 / 255.0);
    }
    if (tie) res = mix(res, vec4(0.0), m);
  }
  return res;
}

// ---- Rule 40: a dot separates what is around it ----
#define XBRZ_DOT40 40.0
#define XBRZ_DOTK40 8.0
bool colorLess40(vec3 a, vec3 b)
{
  if (a.x != b.x) return a.x < b.x;
  if (a.y != b.y) return a.y < b.y;
  return a.z < b.z;
}
bool dot40(vec2 n, vec3 c, vec3 K)
{
  float lk = K.x;
  if (c.x >= lk || withinY255(c, K, XBRZ_DOT40)) return false;
  vec2 r[8];
  r[0] = vec2(-1.0, -1.0); r[1] = vec2(0.0, -1.0); r[2] = vec2(1.0, -1.0); r[3] = vec2(1.0, 0.0);
  r[4] = vec2(1.0, 1.0); r[5] = vec2(0.0, 1.0); r[6] = vec2(-1.0, 1.0); r[7] = vec2(-1.0, 0.0);
  vec3 q = at3x3(n + vec2(-1.0, 0.0));
  if (withinY255(c, q, XBRZ_DOT40)) return false;
  bool qk = withinY255(q, K, XBRZ_DOTK40);
  if (!qk && q.x <= lk) return false;
  vec3 p8[8];
  bool k8[8];
  float g = 0.0;
  bool prev = qk;
  bool hasU1 = false;
  vec3 u1 = K;
  for (int i = 0; i < 8; i++)
  {
    vec3 p = i == 7 ? q : at3x3(n + r[i]);
    if (i < 7 && withinY255(c, p, XBRZ_DOT40)) return false;
    bool k = i == 7 ? qk : withinY255(p, K, XBRZ_DOTK40);
    if (!k && p.x <= lk) return false;
    if (k && !prev) g += 1.0;
    prev = k;
    p8[i] = p;
    k8[i] = k;
    if (!k && (!hasU1 || colorLess40(p, u1))) { u1 = p; hasU1 = true; }
  }
  if (g <= 1.5) return false;
  if (!hasU1) return true;
  bool hasU2 = false;
  vec3 u2 = u1;
  for (int i = 0; i < 8; i++)
  {
    if (!k8[i] && !withinY255(p8[i], u1, XBRZ_DOTK40) && (!hasU2 || colorLess40(p8[i], u2)))
    {
      u2 = p8[i];
      hasU2 = true;
    }
  }
  if (!hasU2) return true;
  for (int i = 0; i < 8; i++)
  {
    if (!k8[i] && !withinY255(p8[i], u1, XBRZ_DOTK40) && !withinY255(p8[i], u2, XBRZ_DOTK40))
      return false;
  }
  return true;
}
vec4 dots40(vec4 res, float minSideSq, vec4 pairSq)
{
  bool loneDot = false;
  if (minSideSq >= SQ255(XBRZ_DOT40) && nE.x < max(max(nB.x, nH.x), max(nD.x, nF.x)))
  {
    ensureDiagColor();
    float d8Sq = min(min(distSqY(nE, gCA), distSqY(nE, gCC)),
                     min(distSqY(nE, gCG), distSqY(nE, gCI)));
    loneDot = d8Sq >= SQ255(XBRZ_DOT40);
  }
  for (int i = 0; i < 4; i++)
  {
    vec2 c = cornerOff(i);
    vec4 m = vtxCorner(c);
    float w = dot(res, m);
    if (BLEND(w) < 0.5) continue;
    bool horiz = (c.x * c.y > 0.0) != (FLAG(w, BIT_SEC) > 0.5);
    vec2 kDir = horiz ? vec2(c.x, 0.0) : vec2(0.0, c.y);
    vec3 K = horiz ? (c.x > 0.0 ? nF : nD) : (c.y > 0.0 ? nH : nB);
    vec2 o = horiz ? vec2(0.0, c.y) : vec2(c.x, 0.0);
    vec3 Oc = horiz ? (c.y > 0.0 ? nH : nB) : (c.x > 0.0 ? nF : nD);
    bool hitDotO = false;
    if (sideSq(o) >= SQ255(XBRZ_DOT40) && Oc.x < K.x && dot(pairSq, m) >= SQ255(XBRZ_DOT40)
        && (nE.x > K.x || sideSq(kDir) < SQ255(XBRZ_DOTK40)))
    {
      ensureDiagColor();
      hitDotO = dot40(o, Oc, K);
    }
    if (hitDotO)
      res = mix(res, vec4(0.0), m);
    else if (loneDot && nE.x < K.x
             && (nB.x > K.x || withinY255(nB, K, XBRZ_DOTK40))
             && (nD.x > K.x || withinY255(nD, K, XBRZ_DOTK40))
             && (nF.x > K.x || withinY255(nF, K, XBRZ_DOTK40))
             && (nH.x > K.x || withinY255(nH, K, XBRZ_DOTK40))
             && dot40(vec2(0.0), nE, K))
      res = mix(res, vec4(3.0 + BIT_SEC * FLAG(w, BIT_SEC)), m);
  }
  return res;
}

// ---- Rule 42b: convex corner bevel painting a shared darker background beside an adjacent brighter wall ----
vec4 applyRule42b(vec4 res, vec4 pairSq, vec4 minCornerSq)
{
  vec4 uSq42b = vec4(nD.x < nB.x ? sFSq : sHSq, nF.x < nB.x ? sDSq : sHSq,
                     nF.x < nH.x ? sDSq : sBSq, nD.x < nH.x ? sFSq : sBSq);
  vec4 cMinL = min(vec4(nD.x, nF.x, nF.x, nD.x), vec4(nB.x, nB.x, nH.x, nH.x));
  vec4 cMaxL = max(vec4(nD.x, nF.x, nF.x, nD.x), vec4(nB.x, nB.x, nH.x, nH.x));
  vec4 m42b = (1.0 - cut4(res))
            * vec4(greaterThanEqual(minCornerSq, vec4(mincSq)))
            * vec4(greaterThanEqual(pairSq, vec4(mincSq)))
            * vec4(lessThan(uSq42b, vec4(SQ255(XBRZ_SAME_M))))
            * vec4(lessThan(cMinL, vec4(nE.x - 0.05)))
            * vec4(lessThan(vec4(nE.x), cMaxL - 0.05));
  if (dot(m42b, vec4(1.0)) <= 0.5) return res;
  ensureDiagColor();
  for (int i = 0; i < 4; i++)
  {
    vec2 c = cornerOff(i);
    vec4 m = vtxCorner(c);
    if (dot(m42b, m) < 0.5) continue;
    vec3 Nh = c.x > 0.0 ? nF : nD, Nv = c.y > 0.0 ? nH : nB;
    bool alongX = Nh.x < Nv.x;
    vec2 u = alongX ? vec2(c.x, 0.0) : vec2(0.0, c.y), s = c - u;
    vec3 U = alongX ? Nh : Nv, S = alongX ? Nv : Nh;
    if (!withinY255(nE, diagColor(u - s), XBRZ_SAME_M) || !withinY255(S, diagColor(c), XBRZ_SAME_M) || !withinY255(U, diagColor(s - u), XBRZ_SAME_M)) continue;
    vec4 rU = cardInfo(u);
    if (dot(cut4(rU) * rIsLine45(rU), vtxCorner(-c)) < 0.5) continue;
    if (BLEND(dot(rU, vtxCorner(s - u))) > 0.5 || BLEND(dot(cardInfo(s), vtxCorner(u - s))) > 0.5) continue;
    res = mix(res, vec4(wordLine45(vtxSec(c, u))), m);
  }
  return res;
}
// ============================================================================================
// Match pass — Rule 26 family (matching corners, junction pruning, 2:1 downgrade/upgrade, dark walls)
// ============================================================================================

// Rule 26 (lost cut rescue + gap fill + Rule 43 dome + clean 45-deg continuation)
vec4 applyRule26Lost(vec4 res, vec4 tomb, vec4 aW0, vec4 pairSq, vec4 minCornerSq, vec4 maxCornerSq)
{
  vec4 lost = aW0 * (1.0 - cut4(res));
  if (dot(lost, vec4(1.0)) <= 0.0) return res;
  vec4 lostStrong = lost * vec4(greaterThan(maxCornerSq, vec4(SQ255(XBRZ_MATCH_EDGE))));
  vec4 fix = vec4(0.0);
  if (dot(lostStrong, vec4(1.0)) > 0.0)
  {
    ensureDiagInfo();
    vec4 iA = gIA, iC = gIC, iI = gII, iG = gIG;
    vec4 cA = cut4(iA), cC = cut4(iC), cI = cut4(iI), cG = cut4(iG);
    vec4 gap = vec4(cC.x * cG.x, cI.y * cA.y, cC.z * cG.z, cI.w * cA.w);
    vec4 wrapE = vec4(lessThan(pairSq, vec4(SQ255(XBRZ_MATCH_WRAP))));
    vec4 needGap = lostStrong * gap * wrapE;
    vec4 wrapN = vec4(0.0);
    if (needGap.x > 0.5) wrapN.x = float(withinY255(toYCbCr(P( 1.0, -2.0)), nB, XBRZ_MATCH_LINE) && withinY255(nD, toYCbCr(P(-2.0,  1.0)), XBRZ_MATCH_LINE));
    if (needGap.y > 0.5) wrapN.y = float(withinY255(toYCbCr(P(-1.0, -2.0)), nB, XBRZ_MATCH_LINE) && withinY255(nF, toYCbCr(P( 2.0,  1.0)), XBRZ_MATCH_LINE));
    if (needGap.z > 0.5) wrapN.z = float(withinY255(toYCbCr(P( 2.0, -1.0)), nF, XBRZ_MATCH_LINE) && withinY255(nH, toYCbCr(P(-1.0,  2.0)), XBRZ_MATCH_LINE));
    if (needGap.w > 0.5) wrapN.w = float(withinY255(nD, toYCbCr(P(-2.0, -1.0)), XBRZ_MATCH_LINE) && withinY255(toYCbCr(P( 1.0,  2.0)), nH, XBRZ_MATCH_LINE));

    vec4 part = diagOpp(cA, cC, cG, cI);
    vec4 l45 = rIsLine45(diagOpp(iA, iC, iG, iI));
    vec4 pairCloser = vec4(lessThan(pairSq, maxCornerSq));
    vec4 junc26 = vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_MATCH_EDGE))))
                * vec4(greaterThanEqual(pairSq, 0.5 * maxCornerSq));
    if (dot(lostStrong * junc26, vec4(1.0)) > 0.5)
    {
      vec4 onRamp26 = triLt4(minCornerSq, pairSq, 1.12 * 1.12, maxCornerSq);
      pairCloser *= 1.0 - junc26 * (1.0 - onRamp26);
    }
    fix = max(needGap * wrapN, lostStrong * pairCloser * part * l45 * (1.0 - FLAG(tomb, BIT_LINE)));
  }
  vec4 far43 = vec4(greaterThanEqual(minCornerSq, vec4(mincSq)))
             * vec4(lessThan(minCornerSq.zwxy, vec4(SQ255(XBRZ_SAME_M))))
             * vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_TIER_TONE))));
  if (dot(lost, far43) > 0.0) fix = max(fix, domes43(lost * far43));
  if (dot(fix, vec4(1.0)) > 0.0)
  {
    vec4 back = 1.0 + mod(tomb, BIT_TOMB_CUT) - BIT_TOMB_ACTIVE * FLAG(tomb, BIT_TOMB_ACTIVE);
    res = mix(res, back, fix);
  }
  // Rescue a lost pass-0 diagonal line as a clean 45 deg line when P and Q are closer to each other than to E
  // (pair < minSide, minSide >= 40) and P's opposite corner already draws a live 45 deg line painting E
  vec4 cont45 = lost * (1.0 - cut4(res)) * FLAG(tomb, BIT_LINE) * vec4(lessThan(pairSq, minCornerSq))
              * vec4(greaterThanEqual(minCornerSq, vec4(SQ255(XBRZ_MATCH_EDGE))));
  if (dot(cont45, vec4(1.0)) > 0.5)
  {
    vec4 w0Sec = FLAG(tomb, BIT_SEC);
    ensureCardInfo();
    vec4 pOpp = pickCard4(gIB, gID, gIF, gIH, w0Sec);
    vec4 base45 = cont45 * cut4(pOpp) * rIsLine45(pOpp);
    vec4 secOk = vec4(equal(FLAG(pOpp, BIT_SEC), w0Sec));
    vec4 needTie = base45 * (1.0 - secOk);
    if (dot(needTie, vec4(1.0)) > 0.5)
    {
      if (needTie.x > 0.5 && distSqY(nE, diagColor(w0Sec.x > 0.5 ? vec2( 1.0, -1.0) : vec2(-1.0,  1.0))) < SQ255(XBRZ_SAME_M)) secOk.x = 1.0;
      if (needTie.y > 0.5 && distSqY(nE, diagColor(w0Sec.y > 0.5 ? vec2( 1.0,  1.0) : vec2(-1.0, -1.0))) < SQ255(XBRZ_SAME_M)) secOk.y = 1.0;
      if (needTie.z > 0.5 && distSqY(nE, diagColor(w0Sec.z > 0.5 ? vec2(-1.0,  1.0) : vec2( 1.0, -1.0))) < SQ255(XBRZ_SAME_M)) secOk.z = 1.0;
      if (needTie.w > 0.5 && distSqY(nE, diagColor(w0Sec.w > 0.5 ? vec2(-1.0, -1.0) : vec2( 1.0,  1.0))) < SQ255(XBRZ_SAME_M)) secOk.w = 1.0;
    }
    vec4 fix45 = base45 * secOk;
    if (dot(fix45, vec4(1.0)) > 0.5)
      res = mix(res, 1.0 + BIT_LINE + BIT_SEC * w0Sec, fix45);
  }
  return res;
}

// Rule 26b: drop uncontinued junction cuts after resolve (orphan bevels, 4-color nb1,
// and phantom pass-0 diagonal run survivors)
vec4 applyRule26b(vec4 res, vec4 pairSq, vec4 minCornerSq, vec4 maxCornerSq)
{
  vec4 nb1 = vec4(equal(BLEND(res), vec4(1.0))) * (1.0 - FLAG(res, BIT_LINE))
           * vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_JUNC4))));
  if (dot(nb1, vec4(1.0)) > 0.5)
  {
    ensureDiagInfo();
    vec4 oInfo = diagOpp(gIA, gIC, gIG, gII);
    vec4 oR = cut4(oInfo);
    vec4 nb1Orph = nb1 * vec4(greaterThan(pairSq, vec4(SQ255(XBRZ_MATCH_EDGE)))) * (1.0 - oR);
    vec4 drop = vec4(0.0);
    if (dot(nb1Orph, vec4(1.0)) > 0.5)
    {
      vec4 oW0 = vec4(
        nb1Orph.x > 0.5 ? tombActive(INFO_RAW_AT(-1.0, -1.0)).z : 0.0,
        nb1Orph.y > 0.5 ? tombActive(INFO_RAW_AT( 1.0, -1.0)).w : 0.0,
        nb1Orph.z > 0.5 ? tombActive(INFO_RAW_AT( 1.0,  1.0)).x : 0.0,
        nb1Orph.w > 0.5 ? tombActive(INFO_RAW_AT(-1.0,  1.0)).y : 0.0);
      drop = nb1Orph * oW0;
    }
    vec4 diffSec = nb1 * oR * (1.0 - abs(FLAG(res, BIT_SEC) - FLAG(oInfo, BIT_SEC)));
    vec4 candB = diffSec * FLAG(oInfo, BIT_LINE);
    vec4 candB2 = diffSec * vec4(equal(BLEND(oInfo), vec4(1.0))) * (1.0 - FLAG(oInfo, BIT_LINE))
                * vec4(greaterThanEqual(minCornerSq, vec4(SQ255(XBRZ_TIER_TONE))));
    vec4 candB2ok = vec4(0.0);
    if (dot(candB2, vec4(1.0)) > 0.5)
    {
      ensureDiagColor();
      vec4 oEdgeOk = vec4(0.0);
      if (candB2.x > 0.5) { vec3 Oc = gCA; oEdgeOk.x = float(distSqY(nE, Oc) >= SQ255(XBRZ_JUNC4) && min(distSqY(Oc, nB), distSqY(Oc, nD)) >= SQ255(XBRZ_TIER_TONE)); }
      if (candB2.y > 0.5) { vec3 Oc = gCC; oEdgeOk.y = float(distSqY(nE, Oc) >= SQ255(XBRZ_JUNC4) && min(distSqY(Oc, nB), distSqY(Oc, nF)) >= SQ255(XBRZ_TIER_TONE)); }
      if (candB2.z > 0.5) { vec3 Oc = gCI; oEdgeOk.z = float(distSqY(nE, Oc) >= SQ255(XBRZ_JUNC4) && min(distSqY(Oc, nF), distSqY(Oc, nH)) >= SQ255(XBRZ_TIER_TONE)); }
      if (candB2.w > 0.5) { vec3 Oc = gCG; oEdgeOk.w = float(distSqY(nE, Oc) >= SQ255(XBRZ_JUNC4) && min(distSqY(Oc, nH), distSqY(Oc, nD)) >= SQ255(XBRZ_TIER_TONE)); }
      candB2ok = candB2 * oEdgeOk;
    }
    if (dot(candB + candB2ok, vec4(1.0)) > 0.5)
    {
      ensureCardInfo();
      vec4 iB = gIB, iD = gID, iF = gIF, iH = gIH;
      vec4 cB = cut4(iB), cD = cut4(iD), cF = cut4(iF), cH = cut4(iH);
      vec4 edgeCut = vec4(max(cB.z, cD.z), max(cB.w, cF.w), max(cF.x, cH.x), max(cH.y, cD.y));
      drop = max(drop, candB * (1.0 - edgeCut));
      if (dot(candB2ok, vec4(1.0)) > 0.5)
      {
        ensureDiagColor();
        float sEA = float(withinY255(nE, gCA, XBRZ_SAME_M));
        float sEC = float(withinY255(nE, gCC, XBRZ_SAME_M));
        float sEI = float(withinY255(nE, gCI, XBRZ_SAME_M));
        float sEG = float(withinY255(nE, gCG, XBRZ_SAME_M));
        vec4 edgeCutE = vec4(
          max(cB.z * max(FLAG(iB.z, BIT_SEC), sEC), cD.z * max(1.0 - FLAG(iD.z, BIT_SEC), sEG)),
          max(cB.w * max(1.0 - FLAG(iB.w, BIT_SEC), sEA), cF.w * max(FLAG(iF.w, BIT_SEC), sEI)),
          max(cF.x * max(1.0 - FLAG(iF.x, BIT_SEC), sEC), cH.x * max(FLAG(iH.x, BIT_SEC), sEG)),
          max(cH.y * max(1.0 - FLAG(iH.y, BIT_SEC), sEI), cD.y * max(FLAG(iD.y, BIT_SEC), sEA)));
        drop = max(drop, candB2ok * (1.0 - edgeCutE));
      }
    }
    res *= 1.0 - drop;
  }
  vec4 oppLn26 = cut4(res.zwxy) * FLAG(res.zwxy, BIT_LINE);
  vec4 ph26 = cut4(res) * (1.0 - FLAG(res, BIT_SHALLOW)) * (1.0 - FLAG(res, BIT_STEEP)) * (1.0 - oppLn26)
            * vec4(greaterThan(pairSq, max(vec4(SQ255(XBRZ_MATCH_EDGE)), maxCornerSq)))
            * vec4(greaterThanEqual(minCornerSq, 0.0625 * pairSq));
  if (dot(ph26, vec4(1.0)) > 0.5)
  {
    ph26 *= triGe4(minCornerSq, maxCornerSq, 1.12 * 1.12, pairSq);
    if (dot(ph26, vec4(1.0)) > 0.5)
    {
      ensureDiagInfo();
      vec4 cA = cut4(gIA), cC = cut4(gIC), cI = cut4(gII), cG = cut4(gIG);
      vec4 oR = diagOpp(cA, cC, cG, cI);
      vec4 runLive = vec4(max(cC.x, cG.x), max(cA.y, cI.y),
                          max(cC.z, cG.z), max(cA.w, cI.w));
      ph26 *= (1.0 - oR) * (1.0 - runLive);
      if (dot(ph26, vec4(1.0)) > 0.5)
      {
        vec4 wA = (ph26.y + ph26.w > 0.5) ? tombActive(INFO_RAW_AT(-1.0, -1.0)) : vec4(0.0);
        vec4 wC = (ph26.x + ph26.z > 0.5) ? tombActive(INFO_RAW_AT( 1.0, -1.0)) : vec4(0.0);
        vec4 wI = (ph26.y + ph26.w > 0.5) ? tombActive(INFO_RAW_AT( 1.0,  1.0)) : vec4(0.0);
        vec4 wG = (ph26.x + ph26.z > 0.5) ? tombActive(INFO_RAW_AT(-1.0,  1.0)) : vec4(0.0);
        vec4 hadRunP0 = vec4(max(wC.x, wG.x), max(wA.y, wI.y), max(wC.z, wG.z), max(wA.w, wI.w));
        res *= 1.0 - ph26 * hadRunP0;
      }
    }
  }
  return res;
}


// Rule 26f: upgrade a 45 deg line on a high-contrast (>= 100) gradient edge to 2:1 when partner at extOff matches
vec4 applyRule26f(vec4 res, vec4 pairSq, vec4 minCornerSq)
{
  vec4 ln45 = cut4(res) * rIsLine45(res) * vec4(greaterThanEqual(minCornerSq, vec4(SQ255(100.0))))
            * vec4(lessThan(pairSq, vec4(SQ255(45.0))));
  if (dot(ln45, vec4(1.0)) <= 0.5) return res;
  vec4 add26f = vec4(0.0);
  for (int k = 0; k < 4; k++)
  {
    vec4 m = cornerMask(k);
    if (dot(ln45, m) < 0.5) continue;
    float addBit = 0.0;
    for (int dir = 0; dir < 2; dir++)
    {
      bool isSh = (dir == 0);
      vec2 nbrOff, othOff;
      slope21Offsets(k, isSh, nbrOff, othOff);
      vec2 extOff = nbrOff - othOff;
      vec2 runOff = othOff - nbrOff;
      if (!withinY255(nE, cardColor(-othOff), XBRZ_SAME_M)) continue;
      if (!withinY255(nE, diagColor(runOff), XBRZ_SAME_M)) continue;
      vec3 Nc = cardColor(nbrOff), Xc = diagColor(extOff);
      if (distSqY(Nc, Xc) >= SQ255(45.0) || distSqY(nE, Xc) < SQ255(100.0)) continue;
      float xw = dot(diagInfo(extOff), m.zwxy);
      float wantBit = isSh ? BIT_SHALLOW : BIT_STEEP;
      float otherBit = isSh ? BIT_STEEP : BIT_SHALLOW;
      if (BLEND(xw) > 0.5 && FLAG(xw, BIT_LINE) > 0.5 && FLAG(xw, wantBit) > 0.5 && FLAG(xw, otherBit) < 0.5
          && FLAG(xw, BIT_LONG3) < 0.5 && FLAG(xw, BIT_LONG4) < 0.5)
        addBit = addBit > 0.5 ? -1.0 : wantBit;
    }
    if (addBit > 0.5) add26f += m * addBit;
  }
  return res + add26f;
}
// ============================================================================================
// Match pass — Rule 28 post-resolve completion & Rule 28b
// ============================================================================================
// - catch crossing 2:1 color swaps missed in resolve when one side was R2-blocked,
// - 28b: unflip a Rule-18 dark 2:1 line (painting O along N, d(E,N) < min(60, d(E,O)), pair >= 40) back to N
vec4 applyRule28Match(vec4 res, vec4 pairSq)
{
  vec4 sh28 = FLAG(res, BIT_SHALLOW), st28 = FLAG(res, BIT_STEEP);
  vec4 base28 = cut4(res) * FLAG(res, BIT_LINE) * (1.0 - FLAG(res, BIT_LONG3)) * (1.0 - FLAG(res, BIT_LONG4));
  if (dot(base28 * (sh28 + st28), vec4(1.0)) < 0.5) return res;
  vec4 sec28 = FLAG(res, BIT_SEC);
  vec4 p28 = base28 * mix(st28, sh28, sec28);
  if (dot(p28, vec4(1.0)) > 0.5)
  {
    ensureCardInfo();
    vec4 nW = pickCard4(gIB, gID, gIF, gIH, sec28);
    vec4 pair28 = p28 * cut4(nW) * FLAG(nW, BIT_LINE) * (1.0 - FLAG(nW, BIT_LONG3)) * (1.0 - FLAG(nW, BIT_LONG4))
                * vec4(equal(FLAG(nW, BIT_SEC), sec28)) * mix(FLAG(nW, BIT_STEEP), FLAG(nW, BIT_SHALLOW), sec28);
    if (dot(pair28, vec4(1.0)) > 0.5)
    {
      ensureDiagColor();
      res *= 1.0 - dropCross28(pair28, sec28, nE, gCA, nB, gCC, nD, nF, gCG, nH, gCI);
    }
  }
  vec4 sh18 = FLAG(res, BIT_SHALLOW), st18 = FLAG(res, BIT_STEEP), sec18 = FLAG(res, BIT_SEC);
  vec4 dN18Sq = mix(vec4(sDSq, sBSq, sFSq, sHSq), vec4(sBSq, sFSq, sHSq, sDSq), sh18);
  vec4 dO18Sq = mix(vec4(sBSq, sFSq, sHSq, sDSq), vec4(sDSq, sBSq, sFSq, sHSq), sh18);
  vec4 u18 = rIsPure21(res)
           * mix(sh18, st18, sec18)
           * vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_MATCH_EDGE))))
           * vec4(lessThan(dN18Sq, vec4(SQ255(60.0))))
           * vec4(lessThan(dN18Sq, dO18Sq - TIE_EPS));
  if (dot(u18, vec4(1.0)) > 0.5)
  {
    vec4 unflip = vec4(0.0);
    for (int k = 0; k < 4; k++)
    {
      vec4 m = cornerMask(k);
      if (dot(u18, m) < 0.5) continue;
      bool isSh = dot(sh18, m) > 0.5;
      vec2 nbrOff, othOff;
      slope21Offsets(k, isSh, nbrOff, othOff);
      if (BLEND(dot(cardInfo(nbrOff), m.zwxy)) > 0.5) continue;
      vec2 extOff = nbrOff - othOff;
      if (!withinY255(cardColor(othOff), diagColor(extOff), XBRZ_SAME_M)) continue;
      float xw = dot(diagInfo(extOff), vtxCorner(-extOff));
      if (BLEND(xw) > 0.5 && FLAG(xw, BIT_LINE) > 0.5)
        unflip += m * (isSh ? BIT_SEC : -BIT_SEC);
    }
    res += unflip;
  }
  return res;
}
vec4 isShLine(vec4 w)
{
#if __VERSION__ >= 300
  uvec4 u = uvec4(w);
  return vec4(notEqual(u & 3u, uvec4(0u))) * vec4(equal(u & 84u, uvec4(20u)));
#else
  return cut4(w) * FLAG(w, BIT_LINE) * FLAG(w, BIT_SHALLOW) * (1.0 - FLAG(w, BIT_STEEP));
#endif
}
vec4 isStLine(vec4 w)
{
#if __VERSION__ >= 300
  uvec4 u = uvec4(w);
  return vec4(notEqual(u & 3u, uvec4(0u))) * vec4(equal(u & 84u, uvec4(68u)));
#else
  return cut4(w) * FLAG(w, BIT_LINE) * FLAG(w, BIT_STEEP) * (1.0 - FLAG(w, BIT_SHALLOW));
#endif
}

// ---- Collinear 2:1 diagonal continuity: restore 2:1 SH/ST on a 2-color 45-deg cut sandwiched between
// two active collinear 2:1 partners that passes xBRZ's 2.2 steepness ratio (4.84 * d_along^2 <= d_across^2). ----
vec4 promote21Cont(vec4 res, vec4 pairSq)
{
  vec4 c45 = cut4(res) * rIsLine45(res) * vec4(lessThan(pairSq, vec4(SQ255(XBRZ_SAME_M))));
  if (dot(c45, vec4(1.0)) < 0.5) return res;
  ensureCardInfo();
  vec4 pSh1 = cardOppH(gIB, gID, gIF, gIH);
  vec4 pSt1 = cardOppV(gIB, gID, gIF, gIH);
  vec4 isSh1 = isShLine(pSh1);
  vec4 isSt1 = isStLine(pSt1);
  vec4 cardSh = c45 * isSh1 * (1.0 - isSt1);
  vec4 cardSt = c45 * isSt1 * (1.0 - isSh1);
  vec4 cardHit = max(cardSh, cardSt);
  if (dot(cardHit, vec4(1.0)) < 0.5) return res;
  vec4 iA = vec4(0.0), iC = vec4(0.0), iG = vec4(0.0), iI = vec4(0.0);
  if (cardHit.x + cardHit.z > 0.5) { iC = diagInfo(vec2( 1.0, -1.0)); iG = diagInfo(vec2(-1.0, 1.0)); }
  if (cardHit.y + cardHit.w > 0.5) { iA = diagInfo(vec2(-1.0, -1.0)); iI = diagInfo(vec2( 1.0, 1.0)); }
  vec4 isSh2 = isShLine(vec4(iC.z, iI.w, iG.x, iA.y));
  vec4 isSt2 = isStLine(vec4(iG.z, iA.w, iC.x, iI.y));
  vec4 okSh = cardSh * isSh2 * (1.0 - isSt2);
  vec4 okSt = cardSt * isSt2 * (1.0 - isSh2);
  vec4 cand = max(okSh, okSt);
  if (dot(cand, vec4(1.0)) < 0.5) return res;
  vec3 cA = nE, cC = nE, cG = nE, cI = nE;
  if (cand.x + cand.z > 0.5) { cC = diagColor(vec2( 1.0, -1.0)); cG = diagColor(vec2(-1.0, 1.0)); }
  if (cand.y + cand.w > 0.5) { cA = diagColor(vec2(-1.0, -1.0)); cI = diagColor(vec2( 1.0, 1.0)); }
  vec4 dShSq = vec4(distSqY(nD, cC), distSqY(nB, cI), distSqY(nF, cG), distSqY(nH, cA));
  vec4 dStSq = vec4(distSqY(nB, cG), distSqY(nF, cA), distSqY(nH, cC), distSqY(nD, cI));
  vec4 needSh = vec4(float(nE != cC && nF != cC), float(nE != cI && nH != cI),
                     float(nE != cG && nD != cG), float(nE != cA && nB != cA));
  vec4 needSt = vec4(float(nE != cG && nH != cG), float(nE != cA && nD != cA),
                     float(nE != cC && nB != cC), float(nE != cI && nF != cI));
  vec4 promSh = okSh * needSh * vec4(lessThanEqual(4.84 * dShSq, dStSq));
  vec4 promSt = okSt * needSt * vec4(lessThanEqual(4.84 * dStSq, dShSq));
  return res + BIT_SHALLOW * promSh * (1.0 - promSt) + BIT_STEEP * promSt * (1.0 - promSh);
}

// ---- Phase 5: Precompute C1 curve tags (BIT_ARC45 & BIT_ARC21) once at 1x for zero-fetch pass1 ----
struct TagXY { bool ok; vec4 wX, wY, lX, lY; };

vec4 tagArc45(vec4 res, vec4 pairSq, vec4 minCornerSq, vec4 maxCornerSq, inout TagXY txy)
{
  vec4 c45 = cut4(res) * rIsLine45(res);
  if (dot(c45, vec4(1.0)) > 0.5)
  {
    ensureCardInfo();
    txy.wX = cardOppH(gIB, gID, gIF, gIH);
    txy.wY = cardOppV(gIB, gID, gIF, gIH);
    txy.lX = cut4(txy.wX) * rIsLine45(txy.wX);
    txy.lY = cut4(txy.wY) * rIsLine45(txy.wY);
    txy.ok = true;
    vec4 shX = isShLine(txy.wX);
    vec4 stY = isStLine(txy.wY);
    // wXr === rotCW(wY) and wYr === rotCCW(wX): zero redundant flag decoding!
    vec4 cont = txy.lY + stY + rotCCW(txy.lX) + rotCCW(shX) + txy.lX + shX + rotCW(txy.lY) + rotCW(stY);
    vec4 iso45 = c45 * vec4(lessThan(cont, vec4(0.5)));
    if (dot(iso45, vec4(1.0)) > 0.5)
    {
      if (XBRZ_MINC > 0.0)
      {
        // Drop orphan 45-deg bubbles at 4-color intersections: all 4 sides >= 48, opposite 2x2 corner == 0,
        // and the joined pair is farther apart (>= 75) than E is from either candidate.
        vec4 cand4 = iso45 * vec4(greaterThanEqual(minCornerSq, vec4(SQ255(48.0))))
                   * vec4(greaterThan(pairSq, max(maxCornerSq, vec4(SQ255(75.0)))));
        if (dot(cand4, vec4(1.0)) > 0.5)
        {
          ensureDiagInfo();
          vec4 oppCut = cut4(vec4(gIA.z, gIC.w, gII.x, gIG.y));
          vec4 drop4 = cand4 * (1.0 - oppCut);
          if (dot(drop4, vec4(1.0)) > 0.5)
          {
            vec4 dA1 = vec4(
              drop4.x > 0.5 ? min(distSqY(diagColor(vec2(-1.0, -1.0)), nD), distSqY(diagColor(vec2(-1.0, -1.0)), nB)) : 0.0,
              drop4.y > 0.5 ? min(distSqY(diagColor(vec2( 1.0, -1.0)), nB), distSqY(diagColor(vec2( 1.0, -1.0)), nF)) : 0.0,
              drop4.z > 0.5 ? min(distSqY(diagColor(vec2( 1.0,  1.0)), nF), distSqY(diagColor(vec2( 1.0,  1.0)), nH)) : 0.0,
              drop4.w > 0.5 ? min(distSqY(diagColor(vec2(-1.0,  1.0)), nH), distSqY(diagColor(vec2(-1.0,  1.0)), nD)) : 0.0);
            drop4 *= vec4(greaterThanEqual(dA1, vec4(SQ255(48.0))));
            res *= 1.0 - drop4;
            iso45 *= 1.0 - drop4;
          }
        }
      }
      res += BIT_ARC45 * iso45;
    }
  }
  // Plain bevel (BLEND=1, BIT_LINE=0) flanked by converging 2:1 shallow & 1:2 steep cuts (e.g. 10x10 circles):
  // tag with BIT_ARC45 (word 33/41, unused when BIT_LINE=0) so pass1 draws an exact C1 R=sqrt(5) circular arc.
  if (XBRZ_MINC > 0.0)
  {
#if __VERSION__ >= 300
    vec4 isPl = vec4(equal(uvec4(res) & uvec4(7u), uvec4(1u))) * vec4(lessThanEqual(pairSq, vec4(SQ255(30.0))));
#else
    vec4 isPl = cut4(res) * (1.0 - FLAG(res, BIT_LINE)) * vec4(lessThan(BLEND(res), vec4(1.5)))
              * vec4(lessThanEqual(pairSq, vec4(SQ255(30.0))));
#endif
    if (dot(isPl, vec4(1.0)) > 0.5)
    {
      ensureDiagInfo();
      vec4 wSh = vec4(gIC.z, gII.w, gIG.x, gIA.y);
      vec4 wSt = vec4(gIG.z, gIA.w, gIC.x, gII.y);
      res += BIT_ARC45 * isPl * isShLine(wSh) * isStLine(wSt);
    }
  }
  return res;
}

vec4 tagArc21(vec4 res, vec4 samePair, TagXY txy)
{
  vec4 is21Base = cut4(res) * FLAG(res, BIT_LINE) * (1.0 - FLAG(res, BIT_LONG3)) * (1.0 - FLAG(res, BIT_LONG4));
  vec4 c21Sh = is21Base * FLAG(res, BIT_SHALLOW) * (1.0 - FLAG(res, BIT_STEEP));
  vec4 c21St = is21Base * FLAG(res, BIT_STEEP)   * (1.0 - FLAG(res, BIT_SHALLOW));
  if (dot(c21Sh + c21St, vec4(1.0)) > 0.5)
  {
    if (!txy.ok)
    {
      ensureCardInfo();
      txy.wX = cardOppH(gIB, gID, gIF, gIH);
      txy.wY = cardOppV(gIB, gID, gIF, gIH);
      txy.lX = cut4(txy.wX) * rIsLine45(txy.wX);
      txy.lY = cut4(txy.wY) * rIsLine45(txy.wY);
    }
    vec4 wXr = rotCW(txy.wY);
    vec4 wYr = rotCCW(txy.wX);
    // Shallow 2:1: P1 meets 45-deg (wX) with no reversing cut (wXr); P0 meets flat horizontal wall.
    vec4 shPre = c21Sh * txy.lX * (1.0 - cut4(wXr) * FLAG(wXr, BIT_LINE)) * (1.0 - cut4(res.yzwx));
    // Steep 2:1: exact transpose
    vec4 stPre = c21St * txy.lY * (1.0 - cut4(wYr) * FLAG(wYr, BIT_LINE)) * (1.0 - cut4(res.wxyz));
    if (dot(shPre + stPre, vec4(1.0)) > 0.5)
    {
      ensureDiagInfo();
      vec4 wDiagSh = vec4(gIC.z, gII.w, gIG.x, gIA.y);
      vec4 hasDiagSh = isShLine(wDiagSh);
      vec4 shOk = shPre * (1.0 - hasDiagSh);
      vec4 wDiagSt = vec4(gIG.z, gIA.w, gIC.x, gII.y);
      vec4 hasDiagSt = isStLine(wDiagSt);
      vec4 stOk = stPre * (1.0 - hasDiagSt);
      // Suppress BIT_ARC21 on asymmetric 2-color 1px parallel 2:1 bands (where opposite corner on same pixel stays straight)
      vec4 symBand = samePair * samePair.zwxy;
      shOk *= 1.0 - symBand * c21Sh.zwxy * (1.0 - shOk.zwxy);
      stOk *= 1.0 - symBand * c21St.zwxy * (1.0 - stOk.zwxy);
      res += BIT_ARC21 * (shOk + stOk);
      // Strictly monotonic C1 shoulder knee: 3:1/4:1 (-0.33/-0.25) -> 2:1 (-0.25..-0.75) -> 45-deg (-1.0)
      vec4 hasLongSh = hasDiagSh * max(FLAG(wDiagSh, BIT_LONG3), FLAG(wDiagSh, BIT_LONG4));
      vec4 hasLongSt = hasDiagSt * max(FLAG(wDiagSt, BIT_LONG3), FLAG(wDiagSt, BIT_LONG4));
      vec4 shKn = shPre * samePair * hasLongSh * (1.0 - shOk);
      vec4 stKn = stPre * samePair * hasLongSt * (1.0 - stOk);
      shKn *= 1.0 - symBand * c21Sh.zwxy * (1.0 - shKn.zwxy);
      stKn *= 1.0 - symBand * c21St.zwxy * (1.0 - stKn.zwxy);
      res += BIT_KNEE21 * (shKn + stKn);
    }
  }
  // C1 flat -> 3:1 thin-sliver parabola (BLEND=2, L3=1, L4=0 -> BLEND=3, L4=1) when flat-side wall is uncut
  vec4 thin3 = float(XBRZ_MINC > 0.0) * vec4(equal(BLEND(res), vec4(2.0))) * FLAG(res, BIT_LINE) * FLAG(res, BIT_LONG3) * (1.0 - FLAG(res, BIT_LONG4));
  if (dot(thin3, vec4(1.0)) > 0.5)
  {
    ensureCardInfo();
    ensureDiagInfo();
    vec4 t3Sh = thin3 * FLAG(res, BIT_SHALLOW) * (1.0 - FLAG(res, BIT_STEEP));
    vec4 t3St = thin3 * FLAG(res, BIT_STEEP)   * (1.0 - FLAG(res, BIT_SHALLOW));
    vec4 flatNbrH = vec4(gIF.x, gIH.y, gID.z, gIB.w);
    vec4 flatNbrV = vec4(gIH.x, gID.y, gIB.z, gIF.w);
    vec4 diagFlatH = vec4(gIC.w, gII.x, gIG.y, gIA.z);
    vec4 diagFlatV = vec4(gIG.y, gIA.z, gIC.w, gII.x);
    vec4 ok3Sh = t3Sh * (1.0 - cut4(res.yzwx) * (1.0 - t3St.yzwx))
               * vec4(lessThan(vec4(sFSq, sHSq, sDSq, sBSq), vec4(SQ255(XBRZ_SAME_M))))
               * (1.0 - cut4(flatNbrH)) * (1.0 - cut4(cardOppV(gIB, gID, gIF, gIH))) * (1.0 - cut4(diagFlatH));
    vec4 ok3St = t3St * (1.0 - cut4(res.wxyz) * (1.0 - t3Sh.wxyz))
               * vec4(lessThan(vec4(sHSq, sDSq, sBSq, sFSq), vec4(SQ255(XBRZ_SAME_M))))
               * (1.0 - cut4(flatNbrV)) * (1.0 - cut4(cardOppH(gIB, gID, gIF, gIH))) * (1.0 - cut4(diagFlatV));
    res += BIT_ARC31 * (ok3Sh + ok3St);
  }
  return res;
}

// Tag C1 flat -> 45-deg -> 45-deg chord-end fillets (BIT_ARC45_H = 128, BIT_ARC45_V = 160 on 45-deg lines):
// turns polygonal 2+ px 45-deg octagons/circles/shields into exact C1 parabolic curves at both ends
// while verifying 3x3 color continuity (immune to stale resolve neighbor words and 1px diagonal strokes).
vec4 tagArc45Chord(vec4 res, vec4 samePair, TagXY txy)
{
  vec4 c45 = cut4(res) * rIsLine45(res) * samePair;
  vec4 candH = c45 * txy.lX * (1.0 - txy.lY) * (1.0 - cut4(res.yzwx))
             * vec4(lessThan(vec4(sFSq, sHSq, sDSq, sBSq), vec4(SQ255(XBRZ_SAME_M))));
  vec4 candV = c45 * txy.lY * (1.0 - txy.lX) * (1.0 - cut4(res.wxyz))
             * vec4(lessThan(vec4(sHSq, sDSq, sBSq, sFSq), vec4(SQ255(XBRZ_SAME_M))));
  if (dot(candH + candV, vec4(1.0)) <= 0.5) return res;
  vec4 shX = isShLine(txy.wX), stY = isStLine(txy.wY);
  vec4 wXr = rotCW(txy.wY), wYr = rotCCW(txy.wX);
  vec4 flatNbrH = vec4(gIF.x, gIH.y, gID.z, gIB.w);
  vec4 flatNbrV = vec4(gIH.x, gID.y, gIB.z, gIF.w);
  vec4 arcH = candH * (1.0 - cut4(wXr) * FLAG(wXr, BIT_LINE))
            * (1.0 - stY) * (1.0 - max(rotCCW(txy.lX), rotCCW(shX))) * (1.0 - cut4(flatNbrH));
  vec4 arcV = candV * (1.0 - cut4(wYr) * FLAG(wYr, BIT_LINE))
            * (1.0 - shX) * (1.0 - max(rotCW(txy.lY), rotCW(stY))) * (1.0 - cut4(flatNbrV));
  if (dot(arcH + arcV, vec4(1.0)) <= 0.5) return res;
  ensureDiagColor();
  vec4 flatOutH = vec4(float(withinY255(gCC, nB, XBRZ_SAME_M)), float(withinY255(gCI, nF, XBRZ_SAME_M)),
                       float(withinY255(gCG, nH, XBRZ_SAME_M)), float(withinY255(gCA, nD, XBRZ_SAME_M)));
  vec4 contEH   = vec4(float(withinY255(gCG, nE, XBRZ_SAME_M)), float(withinY255(gCA, nE, XBRZ_SAME_M)),
                       float(withinY255(gCC, nE, XBRZ_SAME_M)), float(withinY255(gCI, nE, XBRZ_SAME_M)));
  vec4 flatOutV = vec4(float(withinY255(gCG, nD, XBRZ_SAME_M)), float(withinY255(gCA, nB, XBRZ_SAME_M)),
                       float(withinY255(gCC, nF, XBRZ_SAME_M)), float(withinY255(gCI, nH, XBRZ_SAME_M)));
  vec4 contEV   = vec4(float(withinY255(gCC, nE, XBRZ_SAME_M)), float(withinY255(gCI, nE, XBRZ_SAME_M)),
                       float(withinY255(gCG, nE, XBRZ_SAME_M)), float(withinY255(gCA, nE, XBRZ_SAME_M)));
  arcH *= flatOutH * contEH;
  arcV *= flatOutV * contEV;
  return res + BIT_ARC45_H * arcH + BIT_ARC45_V * arcV;
}

void main()
{
#if __VERSION__ >= 300
  gSrcMaxI = ivec2(InputSize) - ivec2(1);
  gOrigMaxI = ivec2(ORIG_INPUT_SIZE) - ivec2(1);
  gIpx = clamp(ivec2(floor(vTexCoord * TextureSize)), ivec2(0), gSrcMaxI);
#else
  gSrcInv = 1.0 / TextureSize;
  gSrcMax = (InputSize - 0.5) * gSrcInv;
  gOrigInv = 1.0 / PassPrev3TextureSize;
  gOrigMax = (ORIG_INPUT_SIZE - 0.5) * gOrigInv;
  vec2 pos = fract(vTexCoord * TextureSize) - vec2(0.5, 0.5);
  coord = vTexCoord - pos * gSrcInv;
  ocoord = coord * TextureSize * gOrigInv;
#endif
  vec4 rawRes = INFO_CENTER;
  bool resZero = dot(rawRes, vec4(1.0)) < 0.5 / 255.0;
  if (XBRZ_MINC <= 0.0)
  {
    if (resZero || XBRZ_DIAG <= 0.0)
    {
      FRAG_OUT = rawRes;
      return;
    }
    vec4 res = floor(rawRes * 255.0 + 0.5);
    gHaveCardI = false; gHaveDiagI = false; gHaveDiagC = false;
    TagXY txy = TagXY(false, vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0));
    res = tagArc45(res, vec4(0.0), vec4(0.0), vec4(0.0), txy);
    vec4 samePair = vec4(0.0);
    if (dot(FLAG(res, BIT_SHALLOW) + FLAG(res, BIT_STEEP), vec4(1.0)) > 0.5)
    {
      nB = toYCbCr(P(0.0, -1.0)); nD = toYCbCr(P(-1.0, 0.0));
      nF = toYCbCr(P(1.0,  0.0)); nH = toYCbCr(P( 0.0, 1.0));
      vec4 pairSq = vec4(distSqY(nB, nD), distSqY(nB, nF), distSqY(nF, nH), distSqY(nH, nD));
      samePair = vec4(lessThan(pairSq, vec4(SQ255(XBRZ_SAME_M))));
    }
    FRAG_OUT = tagArc21(res, samePair, txy) / 255.0;
    return;
  }
  vec3 pD = P(-1.0, 0.0), pE = P(0.0, 0.0), pF = P(1.0, 0.0);
  if (resZero && pD == pE && pF == pE)
  {
    FRAG_OUT = vec4(0.0);
    return;
  }
  vec3 pB = P(0.0, -1.0), pH = P(0.0, 1.0);
  if (resZero && pB == pE && pH == pE)
  {
    FRAG_OUT = vec4(0.0);
    return;
  }
  vec4 resRaw = vec4(0.0), aW0 = vec4(0.0);
  bool noCuts = true;
  if (!resZero)
  {
    resRaw = floor(rawRes * 255.0 + 0.5);
    vec4 live = cut4(resRaw);
    aW0 = (1.0 - live) * FLAG(resRaw, BIT_TOMB_ACTIVE);
    noCuts = dot(live + aW0, vec4(1.0)) == 0.0;
  }

  // Fast path: when neither pass 0 nor resolve cuts any corner, only rules 42, 44 and 49 can cut one,
  // and all three need contrast >= min(XBRZ_MINC, XBRZ_BAR49) on both axes (D or F, and B or H)
  mincSq = SQ255(XBRZ_MINC);
  float fastLimSq = min(mincSq, SQ255(XBRZ_BAR49));
  nD = toYCbCr(pD);  nE = toYCbCr(pE);  nF = toYCbCr(pF);
  sDSq = distSqY(nE, nD); sFSq = distSqY(nE, nF);
  if (noCuts && max(sDSq, sFSq) < fastLimSq)
  {
    FRAG_OUT = vec4(0.0);
    return;
  }
  nB = toYCbCr(pB);  nH = toYCbCr(pH);
  sBSq = distSqY(nE, nB); sHSq = distSqY(nE, nH);
  if (noCuts && max(sBSq, sHSq) < fastLimSq)
  {
    FRAG_OUT = vec4(0.0);
    return;
  }

  vec4 res = resZero ? vec4(0.0) : stripResolve(resRaw);
  vec4 res0 = res;

  gHaveCardI = false; gHaveDiagI = false; gHaveDiagC = false;
  float minSideSq = min(min(sBSq, sDSq), min(sFSq, sHSq));
  float maxSideSq = max(max(sBSq, sDSq), max(sFSq, sHSq));
  vec4 pairSq = vec4(distSqY(nB, nD), distSqY(nB, nF), distSqY(nF, nH), distSqY(nH, nD));
  vec4 maxCornerSq = max(vec4(sBSq, sBSq, sFSq, sHSq), vec4(sDSq, sFSq, sHSq, sDSq));
  vec4 minCornerSq = min(vec4(sBSq, sBSq, sFSq, sHSq), vec4(sDSq, sFSq, sHSq, sDSq));

  bool loneE = minSideSq >= SQ255(XBRZ_SAME_M);

  // ---- Phase 1: Rescues (26Lost+43+cont45) ----
  res = applyRule26Lost(res, resRaw, aW0, pairSq, minCornerSq, maxCornerSq);

  // ---- Phase 2: Upgrades, Prunes & Color Flips (26f, 26b, 28Match, 26e, 26c, 38, 39, 40, 45, 48c, ghost37) ----
  if (dot(cut4(res), vec4(1.0)) > 0.0)
  {
    res = applyRule26f(res, pairSq, minCornerSq);
    res = applyRule26b(res, pairSq, minCornerSq, maxCornerSq);
    res = applyRule28Match(res, pairSq);
    if (dot(cut4(res), vec4(1.0)) > 0.0) res = junc4(res, resRaw, pairSq, minCornerSq);
    if (dot(cut4(res), vec4(1.0)) > 0.0)
    {
      vec4 m39 = cut4(res) * vec4(greaterThan(minCornerSq, vec4(SQ255(20.0))))
               * vec4(greaterThan(minCornerSq, (1.0 - XBRZ_MID39) * (1.0 - XBRZ_MID39) * maxCornerSq))
               * vec4(greaterThan(pairSq, 3.24 * maxCornerSq));
      if (dot(m39, vec4(1.0)) > 0.5) res = tieRamp(res, m39);
    }
    if (maxSideSq >= SQ255(XBRZ_DOT40)
        && (minSideSq >= SQ255(XBRZ_DOT40)
            || dot(cut4(res) * vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_DOT40)))), vec4(1.0)) > 0.5)
        && dot(cut4(res), vec4(1.0)) > 0.0)
      res = dots40(res, minSideSq, pairSq);
    if (dot(cut4(res), vec4(1.0)) > 0.0)
    {
      if (maxSideSq >= SQ255(80.0) && !loneE) res = applyRule45(res, pairSq, minCornerSq, maxCornerSq);
      res = applyRule48c(res, pairSq);
      // Ghost Rule-37 flip guard: if resolve flipped BIT_SEC from pass0 on a 3-color 45-deg line
      // on a flat background corner (both opposite cardinals match E) solely due to a facing pass-0 cut
      // that resolve itself killed (post-resolve == 0) with no line on the other side, drop it.
      vec4 sOppCard = vec4(float(sFSq < SQ255(XBRZ_SAME_M) && sHSq < SQ255(XBRZ_SAME_M)),
                           float(sDSq < SQ255(XBRZ_SAME_M) && sHSq < SQ255(XBRZ_SAME_M)),
                           float(sDSq < SQ255(XBRZ_SAME_M) && sBSq < SQ255(XBRZ_SAME_M)),
                           float(sFSq < SQ255(XBRZ_SAME_M) && sBSq < SQ255(XBRZ_SAME_M)));
      vec4 flip37 = cut4(res) * rIsLine45(res)
                  * vec4(greaterThanEqual(pairSq, vec4(SQ255(24.0)))) * sOppCard;
      if (dot(flip37, vec4(1.0)) > 0.5)
      {
        flip37 *= cut4(resRaw) * FLAG(resRaw, BIT_LINE)
                * (1.0 - FLAG(resRaw, BIT_SHALLOW)) * (1.0 - FLAG(resRaw, BIT_STEEP))
                * FLAG(resRaw, BIT_TOMB_ACTIVE);
        if (dot(flip37, vec4(1.0)) > 0.5)
        {
          ensureCardInfo();
          vec4 fSec = FLAG(res, BIT_SEC);
          vec4 fPart = mix(cardOppV(gIB, gID, gIF, gIH), cardOppH(gIB, gID, gIF, gIH), fSec);
          vec4 fOther = pickCard4(gIB, gID, gIF, gIH, fSec);
          res *= 1.0 - flip37 * (1.0 - cut4(fPart)) * (1.0 - rDrawsLine(fOther));
        }
      }
    }
  }

  // ---- Phase 3: Orphan Corner Promotion, Collinear 2:1 Continuity, Unified 2:1 Downgrades & Lone-Pixel Apex (41, 26d+48a+48b, 41b/c) ----
  if (dot(cut4(res), vec4(1.0)) > 0.0)
  {
    vec4 stubBase = vec4(equal(BLEND(res), vec4(1.0))) * (1.0 - FLAG(res, BIT_LINE))
                  * vec4(lessThan(pairSq, vec4(SQ255(XBRZ_SAME_M))))
                  * vec4(greaterThanEqual(minCornerSq, vec4(SQ255(64.0))));
    if (dot(stubBase, vec4(1.0)) > 0.5)
    {
      vec4 live0 = cut4(resRaw);
      vec4 w0PlainLine = live0 * (1.0 - FLAG(resRaw, BIT_LINE))
                       * (1.0 - FLAG(resRaw, BIT_SHALLOW)) * (1.0 - FLAG(resRaw, BIT_STEEP))
                       * FLAG(resRaw, BIT_TOMB_ACTIVE);
      stubBase *= 1.0 - w0PlainLine;
      vec4 cRes = cut4(res);
      vec4 w0AnyCut = max((1.0 - live0) * FLAG(resRaw, BIT_TOMB_CUT),
                          live0 * vec4(notEqual(BLEND(resRaw), vec4(2.0))));
      vec4 lostC = w0AnyCut * (1.0 - cRes);
      vec4 lostAdj = lostC.wxyz + lostC.yzwx;
      vec4 curAdj  = cRes.wxyz + cRes.yzwx;
      vec4 orphP = stubBase
                 * vec4(greaterThan(lostAdj, vec4(0.5))) * vec4(lessThan(curAdj, vec4(0.5)))
                 * float(nE.x <= 0.65)
                 * max(vec4(float(!loneE || nE.x < 0.15)), cRes.zwxy);
      vec4 adj0 = cut4(res0).wxyz + cut4(res0).yzwx;
      vec4 diag45Stub = stubBase * vec4(lessThan(adj0, vec4(0.5)));
      if (dot(max(orphP, diag45Stub), vec4(1.0)) > 0.5)
      {
        ensureCardInfo();
        ensureDiagInfo();
        vec4 wCO1 = cardOppH(gIB, gID, gIF, gIH);
        vec4 wCO2 = cardOppV(gIB, gID, gIF, gIH);
        if (dot(orphP, vec4(1.0)) > 0.5)
        {
          vec4 wDo = diagOpp(gIA, gIC, gIG, gII);
          vec4 dirSh21 = max(isShLine(wCO1), isShLine(wDo));
          vec4 dirSt21 = max(isStLine(wCO2), isStLine(wDo));
          vec4 csSh21  = isShLine(cardSameV(gIB, gID, gIF, gIH));
          vec4 csSt21  = isStLine(cardSameH(gIB, gID, gIF, gIH));
          vec4 hasSh21 = max(dirSh21, csSh21);
          vec4 hasSt21 = max(dirSt21, csSt21);
          vec4 orph21 = orphP * max(hasSh21, hasSt21);
          if (dot(orph21, vec4(1.0)) > 0.5)
          {
            vec3 cA = nE, cC = nE, cG = nE, cI = nE;
            if (orph21.x + orph21.z > 0.5) { cC = diagColor(vec2( 1.0, -1.0)); cG = diagColor(vec2(-1.0,  1.0)); }
            if (orph21.y + orph21.w > 0.5) { cA = diagColor(vec2(-1.0, -1.0)); cI = diagColor(vec2( 1.0,  1.0)); }
            vec4 dShSq = vec4(distSqY(nD, cC), distSqY(nB, cI), distSqY(nF, cG), distSqY(nH, cA));
            vec4 dStSq = vec4(distSqY(nB, cG), distSqY(nF, cA), distSqY(nH, cC), distSqY(nD, cI));
            // Do not let a parallel neighbor (cardSameH/V) promote an orphan bevel into a 2:1 cut when
            // the short-edge side forms a 4-color junction (E != -L and short-side diagonal G matches
            // none of E, -L, S), e.g. Link's blue eye next to his chin outline (docs_mc_eu (123,70)).
            if (dot(orphP * max(csSh21 * (1.0 - dirSh21), csSt21 * (1.0 - dirSt21)), vec4(1.0)) > 0.5)
            {
              vec4 gMinSq = min(min(vec4(distSqY(nF, cC), distSqY(nH, cI), distSqY(nD, cG), distSqY(nB, cA)),
                                    vec4(distSqY(nB, cC), distSqY(nF, cI), distSqY(nH, cG), distSqY(nD, cA))),
                                vec4(distSqY(nE, cC), distSqY(nE, cI), distSqY(nE, cG), distSqY(nE, cA)));
              vec4 sOppSt = vec4(sFSq, sHSq, sDSq, sBSq);
              vec4 csThr = vec4(SQ255(20.0));
              hasSh21 = max(dirSh21, csSh21 * (1.0 - vec4(greaterThanEqual(sOppSt.yzwx, csThr))
                                                   * vec4(greaterThanEqual(gMinSq.zwxy, csThr))));
              hasSt21 = max(dirSt21, csSt21 * (1.0 - vec4(greaterThanEqual(sOppSt,      csThr))
                                                   * vec4(greaterThanEqual(gMinSq,      csThr))));
            }
            vec4 okSh = orphP * hasSh21 * vec4(float(nE != cC && nF != cC), float(nE != cI && nH != cI),
                                               float(nE != cG && nD != cG), float(nE != cA && nB != cA))
                      * vec4(lessThanEqual(10.24 * dShSq, dStSq));
            vec4 okSt = orphP * hasSt21 * vec4(float(nE != cG && nH != cG), float(nE != cA && nD != cA),
                                               float(nE != cC && nB != cC), float(nE != cI && nF != cI))
                      * vec4(lessThanEqual(10.24 * dStSq, dShSq));
            vec4 pSh = okSh * (1.0 - okSt), pSt = okSt * (1.0 - okSh);
            if (loneE && nE.x >= 0.15) { pSh *= pSh.zwxy; pSt *= pSt.zwxy; }
            vec4 promOrph = pSh + pSt;
            res += BIT_LINE * promOrph + BIT_SHALLOW * pSh + BIT_STEEP * pSt;
            diag45Stub *= 1.0 - promOrph;
          }
        }
        // Phase 3b: Same-color 45-deg diagonal continuation on lone-pixel-suppressed stubs
        if (dot(diag45Stub, vec4(1.0)) > 0.5)
        {
          vec4 wDA1 = vec4(gIG.x, gIA.y, gIC.z, gII.w);
          vec4 wDA2 = vec4(gIC.x, gII.y, gIG.z, gIA.w);
          vec4 ok1 = diag45Stub * cut4(wDA1) * rIsLine45(wDA1) * cut4(wCO1) * rIsLine45(wCO1);
          vec4 ok2 = diag45Stub * cut4(wDA2) * rIsLine45(wDA2) * cut4(wCO2) * rIsLine45(wCO2);
          if (dot(max(ok1, ok2), vec4(1.0)) > 0.5)
          {
            ensureDiagColor();
            float notDot = float(minSideSq < SQ255(60.0)
                              || min(min(distSqY(nE, gCA), distSqY(nE, gCC)),
                                     min(distSqY(nE, gCI), distSqY(nE, gCG))) < SQ255(XBRZ_SAME_M));
            if (notDot > 0.5)
            {
              vec4 dDCSq = min(vec4(distSqY(gCA, nD), distSqY(gCC, nB), distSqY(gCI, nF), distSqY(gCG, nH)),
                               vec4(distSqY(gCA, nB), distSqY(gCC, nF), distSqY(gCI, nH), distSqY(gCG, nD)));
              vec4 notL = vec4(greaterThanEqual(dDCSq, vec4(SQ255(30.0))));
              ok1 *= notL;
              ok2 *= notL;
              vec4 prom45 = vec4(0.0);
              if (ok1.x > 0.5 && distSqY(nD, toYCbCr(P(-2.0,  1.0))) < SQ255(XBRZ_SAME_M)) prom45.x = 1.0;
              if (prom45.x < 0.5 && ok2.x > 0.5 && distSqY(nB, toYCbCr(P( 1.0, -2.0))) < SQ255(XBRZ_SAME_M)) prom45.x = 1.0;
              if (ok1.y > 0.5 && distSqY(nB, toYCbCr(P(-1.0, -2.0))) < SQ255(XBRZ_SAME_M)) prom45.y = 1.0;
              if (prom45.y < 0.5 && ok2.y > 0.5 && distSqY(nF, toYCbCr(P( 2.0,  1.0))) < SQ255(XBRZ_SAME_M)) prom45.y = 1.0;
              if (ok1.z > 0.5 && distSqY(nF, toYCbCr(P( 2.0, -1.0))) < SQ255(XBRZ_SAME_M)) prom45.z = 1.0;
              if (prom45.z < 0.5 && ok2.z > 0.5 && distSqY(nH, toYCbCr(P(-1.0,  2.0))) < SQ255(XBRZ_SAME_M)) prom45.z = 1.0;
              if (ok1.w > 0.5 && distSqY(nH, toYCbCr(P( 1.0,  2.0))) < SQ255(XBRZ_SAME_M)) prom45.w = 1.0;
              if (prom45.w < 0.5 && ok2.w > 0.5 && distSqY(nD, toYCbCr(P(-2.0, -1.0))) < SQ255(XBRZ_SAME_M)) prom45.w = 1.0;
              res += BIT_LINE * prom45;
            }
          }
        }
      }
    }
    res = promote21Cont(res, pairSq);
    if (loneE || dot(rIsPure21(res)
        * vec4(lessThan(pairSq, vec4(SQ255(XBRZ_SAME_M))))
        * vec4(greaterThanEqual(minCornerSq, vec4(SQ255(XBRZ_SAME_M)))), vec4(1.0)) > 0.0)
      res = diagStroke41(res, loneE, pairSq);
    res = downgrade21Collision(res, pairSq, minCornerSq, minSideSq, maxSideSq, loneE);
    if (loneE) res = apex41(res, pairSq, minCornerSq);
    vec4 isThinM = vec4(equal(BLEND(res), vec4(2.0)));
    if (dot(isThinM, vec4(1.0)) > 0.5)
    {
      ensureCardInfo();
      vec4 thinSt = FLAG(res, BIT_STEEP);
      vec4 wMain = mix(cardSameH(gIB, gID, gIF, gIH), cardSameV(gIB, gID, gIF, gIH), thinSt);
      vec4 mainMatch = vec4(equal(BLEND(wMain), vec4(1.0))) * FLAG(wMain, BIT_LINE)
                     * vec4(equal(FLAG(wMain, BIT_STEEP), thinSt))
                     * vec4(equal(FLAG(wMain, BIT_SHALLOW), FLAG(res, BIT_SHALLOW)))
                     * vec4(equal(FLAG(wMain, BIT_LONG3), FLAG(res, BIT_LONG3)))
                     * vec4(equal(FLAG(wMain, BIT_LONG4), FLAG(res, BIT_LONG4)));
      res *= 1.0 - isThinM * (1.0 - mainMatch);
    }
    vec4 c45s = cut4(res) * rIsLine45(res) * vec4(greaterThanEqual(pairSq, vec4(SQ255(40.0))));
    if (dot(c45s, vec4(1.0)) > 0.5)
    {
      ensureCardInfo();
      vec4 wXs = cardOppH(gIB, gID, gIF, gIH);
      vec4 wYs = cardOppV(gIB, gID, gIF, gIH);
      vec4 rSec = FLAG(res, BIT_SEC);
      vec4 sOppX = vec4(lessThan(vec4(sHSq, sDSq, sBSq, sFSq), vec4(SQ255(XBRZ_SAME_M))));
      vec4 sOppY = vec4(lessThan(vec4(sFSq, sHSq, sDSq, sBSq), vec4(SQ255(XBRZ_SAME_M))));
      vec4 swX = c45s * isStLine(wXs) * (1.0 - rSec);
      vec4 swY = c45s * isShLine(wYs) * rSec;
      vec4 ovX = c45s * isStLine(wXs) * rSec * sOppX;
      vec4 ovY = c45s * isShLine(wYs) * (1.0 - rSec) * sOppY;
      if (dot(swX + swY + ovX + ovY, vec4(1.0)) > 0.5)
      {
        vec4 pEX = 1.0 - FLAG(wXs, BIT_SEC);
        vec4 pEY = FLAG(wYs, BIT_SEC);
        vec4 needD = max(max(ovX, ovY), max(swX * (1.0 - pEX), swY * (1.0 - pEY)));
        vec4 dA_I = vec4(0.0);
        if (dot(needD, vec4(1.0)) > 0.5)
        {
          ensureDiagColor();
          dA_I = vec4(float(withinY255(nE, gCA, XBRZ_SAME_M)),
                      float(withinY255(nE, gCC, XBRZ_SAME_M)),
                      float(withinY255(nE, gCI, XBRZ_SAME_M)),
                      float(withinY255(nE, gCG, XBRZ_SAME_M)));
        }
        vec4 dropSw = max(swX * max(pEX, dA_I.wxyz), swY * max(pEY, dA_I.yzwx))
                    * triGe4(minCornerSq, maxCornerSq, 1.02 * 1.02, pairSq);
        vec4 dropOv = max(ovX * dA_I.wxyz, ovY * dA_I.yzwx) * triGe4(minCornerSq, pairSq, 1.08 * 1.08, maxCornerSq);
        res *= 1.0 - max(dropSw, dropOv);
      }
    }
    // 2:1 color-tunneling fix: if a 2:1 cut paints its long-edge neighbor (wY for SHALLOW, wX for STEEP)
    // while that neighbor's facing 2:1 cut overwrites the entire shared edge with a distinct third color
    // (diag) closer to our other corner leg, flip BIT_SEC so we join the stripe cleanly.
    vec4 c21t = rIsPure21(res) * vec4(greaterThanEqual(pairSq, vec4(SQ255(XBRZ_SAME_M))));
    vec4 rSecT = FLAG(res, BIT_SEC);
    vec4 shT = FLAG(res, BIT_SHALLOW);
    vec4 tunSh = c21t * shT * rSecT;
    vec4 tunSt = c21t * (1.0 - shT) * (1.0 - rSecT);
    if (dot(tunSh + tunSt, vec4(1.0)) > 0.5)
    {
      ensureCardInfo();
      vec4 wXt = cardOppH(gIB, gID, gIF, gIH);
      vec4 wYt = cardOppV(gIB, gID, gIF, gIH);
      tunSh *= isShLine(wYt) * (1.0 - FLAG(wYt, BIT_LONG3)) * (1.0 - FLAG(wYt, BIT_LONG4)) * (1.0 - FLAG(wYt, BIT_SEC));
      tunSt *= isStLine(wXt) * (1.0 - FLAG(wXt, BIT_LONG3)) * (1.0 - FLAG(wXt, BIT_LONG4)) * FLAG(wXt, BIT_SEC);
      if (dot(tunSh + tunSt, vec4(1.0)) > 0.5)
      {
        ensureDiagColor();
        vec4 dEDt = vec4(distSqY(nE, gCA), distSqY(nE, gCC), distSqY(nE, gCI), distSqY(nE, gCG));
        vec4 dLegSh = vec4(distSqY(nD, gCC), distSqY(nB, gCI), distSqY(nF, gCG), distSqY(nH, gCA));
        vec4 dNbrSh = vec4(distSqY(nB, gCC), distSqY(nF, gCI), distSqY(nH, gCG), distSqY(nD, gCA));
        vec4 dLegSt = vec4(distSqY(nB, gCG), distSqY(nF, gCA), distSqY(nH, gCC), distSqY(nD, gCI));
        vec4 dNbrSt = vec4(distSqY(nD, gCG), distSqY(nB, gCA), distSqY(nF, gCC), distSqY(nH, gCI));
        vec4 flSh = tunSh * vec4(greaterThanEqual(dEDt.yzwx, vec4(SQ255(XBRZ_SAME_M))))
                          * vec4(greaterThanEqual(dNbrSh, vec4(SQ255(XBRZ_SAME_M))))
                          * vec4(lessThan(dLegSh + vec4(TIE_EPS), dNbrSh));
        vec4 flSt = tunSt * vec4(greaterThanEqual(dEDt.wxyz, vec4(SQ255(XBRZ_SAME_M))))
                          * vec4(greaterThanEqual(dNbrSt, vec4(SQ255(XBRZ_SAME_M))))
                          * vec4(lessThan(dLegSt + vec4(TIE_EPS), dNbrSt));
        res += BIT_SEC * (flSt - flSh);
      }
    }
    // 45-deg flat-wall near-tie BIT_SEC flip: when a 45-deg line paints a flat wall P (P~X, uncut)
    // while unchosen Q continues the collinear 45-deg diagonal against E's color within 5% distance
    // (off-ramp, not an AA intermediate), flip BIT_SEC so Q descends cleanly into the flat wall.
    vec4 tie45 = cut4(res) * rIsLine45(res) * vec4(greaterThanEqual(pairSq, vec4(SQ255(20.0))));
    if (dot(tie45, vec4(1.0)) > 0.5)
    {
      ensureCardInfo();
      vec4 sec45 = FLAG(res, BIT_SEC);
      vec4 pw4 = pickCard4(gIB, gID, gIF, gIH, sec45);
      vec4 qw4 = pickCard4(gIB, gID, gIF, gIH, 1.0 - sec45);
      vec4 sEP4 = mix(vec4(sDSq, sBSq, sFSq, sHSq), vec4(sBSq, sFSq, sHSq, sDSq), sec45);
      vec4 sEQ4 = mix(vec4(sBSq, sFSq, sHSq, sDSq), vec4(sDSq, sBSq, sFSq, sHSq), sec45);
      tie45 *= (1.0 - cut4(pw4)) * cut4(qw4) * rIsLine45(qw4) * vec4(lessThanEqual(sEQ4, (1.05 * 1.05) * sEP4));
      if (dot(tie45, vec4(1.0)) > 0.5)
      {
        ensureDiagInfo();
        tie45 *= 1.0 - cut4(diagOpp(gIA, gIC, gIG, gII));
        if (dot(tie45, vec4(1.0)) > 0.5)
        {
          ensureDiagColor();
          for (int i = 0; i < 4; i++)
          {
            vec2 c = cornerOff(i);
            vec4 m = vtxCorner(c);
            if (dot(tie45, m) < 0.5) continue;
            bool sec = dot(sec45, m) > 0.5;
            vec2 pOff, qOff;
            paintPairOffsets(i, c, sec, pOff, qOff);
            vec3 Pc = cardColor(pOff), Qc = cardColor(qOff), X = diagColor(c);
            float sEPSq = dot(sEP4, m), sEQSq = dot(sEQ4, m), pSq = dot(pairSq, m);
            if (withinY255(Pc, X, XBRZ_SAME_M) && !withinY255(Qc, X, 20.0)
                && withinY255(nE, diagColor(qOff - pOff), XBRZ_SAME_M)
                && triGt(sEPSq, pSq, 1.15 * 1.15, sEQSq))
              res += (sec ? -BIT_SEC : BIT_SEC) * m;
          }
        }
      }
    }
  }

  // ---- Phase 4: Late Geometric Completions (44, 49, 42b) ----
  if (nE.x <= 0.35 && maxSideSq >= SQ255(XBRZ_END44) && !loneE) res = strokeEnd44(res);
  res = applyRule49(res, res0, pairSq, minSideSq, maxSideSq);
  if (!loneE && maxSideSq >= mincSq) res = applyRule42b(res, pairSq, minCornerSq);
  if (dot(cut4(res), vec4(1.0)) > 0.0) res = pruneSolitaryNorm(res, pairSq, minCornerSq, minSideSq);

  // ---- Phase 5: Precompute C1 curve tags ----
  if (dot(cut4(res), vec4(1.0)) > 0.0)
  {
    TagXY txy = TagXY(false, vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0));
    res = tagArc45(res, pairSq, minCornerSq, maxCornerSq, txy);
    if (dot(cut4(res), vec4(1.0)) > 0.0)
    {
      res = pruneIso45(res, pairSq, maxCornerSq);
      vec4 samePair5 = vec4(lessThan(pairSq, vec4(SQ255(XBRZ_SAME_M))));
      res = tagArc45Chord(res, samePair5, txy);
      // Unpartnered converging opposite 2:1 pinch into an uncut corner (STEEP at k+1 & SHALLOW at k-1):
      // without any cardinal-edge line partner, the two 2:1 slopes collapse into a sharp 37-deg needle;
      // downgrade both to straight 45 deg for a balanced diagonal silhouette.
      if (max(max(res.x, res.y), max(res.z, res.w)) >= BIT_STEEP)
      {
        vec4 p21 = rIsPure21(res);
        vec4 pinchTip = (p21 * FLAG(res, BIT_STEEP)).yzwx * (p21 * FLAG(res, BIT_SHALLOW)).wxyz * (1.0 - cut4(res));
        if (dot(pinchTip, vec4(1.0)) > 0.5)
        {
          ensureCardInfo();
          vec4 noCL = (1.0 - rDrawsLine(cardOppH(gIB, gID, gIF, gIH)))
                    * (1.0 - rDrawsLine(cardOppV(gIB, gID, gIF, gIH)));
          pinchTip *= noCL.yzwx * noCL.wxyz;
          res -= BIT_STEEP * pinchTip.wxyz + BIT_SHALLOW * pinchTip.yzwx;
        }
      }
      res = tagArc21(res, samePair5, txy);
    }
  }

  FRAG_OUT = res / 255.0;
}

#endif
