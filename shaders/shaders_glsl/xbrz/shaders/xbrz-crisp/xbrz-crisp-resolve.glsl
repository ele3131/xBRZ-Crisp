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
// Resolve pass of xbrz-crisp (OpenGL / GLES): once per input pixel, between pass 0 and pass 1

#pragma parameter XBRZ_MINC "xBRZ: minimum contrast to round a corner (x/255, 0 = off)" 20 0 80 2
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
#else
#define XBRZ_MINC 20.0
#endif

// the point pass (two passes back), whose color is xBRZ's input: the original image unless other shaders run before xBRZ
uniform sampler2D PassPrev2Texture;
uniform COMPAT_PRECISION vec2 PassPrev2TextureSize;
uniform COMPAT_PRECISION vec2 PassPrev2InputSize;
#define OUT_SIZE OutputSize
#define ORIG_INPUT_SIZE PassPrev2InputSize
#if __VERSION__ >= 300
ivec2 gIpx = ivec2(0), gSrcMaxI = ivec2(0), gOrigMaxI = ivec2(0);
#define P(x,y) texelFetch(PassPrev2Texture, clamp(gIpx + ivec2(int(x), int(y)), ivec2(0), gOrigMaxI), 0).rgb
#define INFO_RAW(x, y) texelFetch(Texture, clamp(gIpx + ivec2(int(x), int(y)), ivec2(0), gSrcMaxI), 0)
#else
vec2 gSrcInv = vec2(0.0), gSrcMax = vec2(0.0);
vec2 gOrigInv = vec2(0.0), gOrigMax = vec2(0.0);
#define ORIG_SIZE vec4(PassPrev2TextureSize, gOrigInv)
// the first pass's texture and the original's can have different sizes (RetroArch rounds each one
// up to a power of two on its own, e.g. 256 and 512 with snes9x), so each one is read with its own
#define SRC_SIZE vec4(TextureSize, gSrcInv)
#define CLAMP_ORIG(uv) min((uv), gOrigMax)
#define CLAMP_SRC(uv) min((uv), gSrcMax)
#define P(x,y) COMPAT_TEXTURE(PassPrev2Texture, CLAMP_ORIG(ocoord + gOrigInv * vec2(x, y))).rgb
#define INFO(uv) COMPAT_TEXTURE(Texture, CLAMP_SRC(uv))
#define INFO_STEP gSrcInv
#endif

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
// the first pass's decisions for the four corners of the pixel at (x, y) from E
#ifndef INFO_RAW
#define INFO_RAW(x, y) INFO(coord + vec2(x, y) * INFO_STEP)
#endif
#define INFO_AT(x, y) floor(INFO_RAW(x, y) * 255.0 + 0.5)

#if __VERSION__ < 300
vec2 coord = vec2(0.0), ocoord = vec2(0.0);
#endif

vec4 gIB, gID, gIF, gIH;
vec4 gIA, gIC, gIG, gII;
vec3 gCE, gCA, gCC, gCG, gCI;
bool gHaveCardI, gHaveDiagI, gHaveE, gHaveDiagC;

void ensureCardInfo()
{
  if (!gHaveCardI)
  {
    gIB = INFO_AT( 0.0, -1.0); gID = INFO_AT(-1.0,  0.0);
    gIF = INFO_AT( 1.0,  0.0); gIH = INFO_AT( 0.0,  1.0);
    gHaveCardI = true;
  }
}
void ensureDiagInfo()
{
  if (!gHaveDiagI)
  {
    gIA = INFO_AT(-1.0, -1.0); gIC = INFO_AT( 1.0, -1.0);
    gIG = INFO_AT(-1.0,  1.0); gII = INFO_AT( 1.0,  1.0);
    gHaveDiagI = true;
  }
}
void ensureE()
{
  if (!gHaveE) { gCE = toYCbCr(P(0.0, 0.0)); gHaveE = true; }
}
void ensureDiagPix()
{
  if (!gHaveDiagC)
  {
    gCA = toYCbCr(P(-1.0, -1.0)); gCC = toYCbCr(P( 1.0, -1.0));
    gCG = toYCbCr(P(-1.0,  1.0)); gCI = toYCbCr(P( 1.0,  1.0));
    gHaveDiagC = true;
  }
}

// ---- Tunables of rules 14 and 17 to 25 (distances in x/255, like XBRZ_MINC), in rule order ----
#define XBRZ_SAME XBRZ_TIER_SAME         // the tolerance of sameColor (the default tolerance, fixed here)
#define XBRZ_TONE XBRZ_TIER_TONE         // 14. the tolerance of sameTone, the colors of one stroke
#define XBRZ_STRAIGHT XBRZ_TIER_STRONG   // 14. minimum contrast of a straightened edge
#define XBRZ_THIN_TONE XBRZ_TIER_DISTINCT // 14. a pixel this close to the step pixel may take the thin end of its line
#define XBRZ_DARK 0.3                    // 14. a stroke this dark (luma) or darker may have two lighter side colors
#define XBRZ_LONE_RAMP 1.4               // 17. not a ramp: d(L,E) + d(E,O) above this times d(L,O)
#define XBRZ_ISO XBRZ_TIER_DISTINCT      // 19. a pixel this far from all 8 of its neighbors keeps out of their corners
#define XBRZ_ISO_FAR 60.0                // 19. a lone pixel keeps out of a plain cut whose other neighbor is this far from it
#define XBRZ_JUNCTION XBRZ_TIER_DISTINCT // 20. two neighbors this far apart do not make one edge across a corner
#define XBRZ_JUNC_NEAR XBRZ_TIER_TONE    // 20. a color this close to the next pixel goes on along the cut
#define XBRZ_JUNC_RAMP 1.06              // 20. not a junction but a ramp (aa20)
#define XBRZ_JUNC_RAMP3 1.15             // 19. not a ramp on an isolated non-line bevel
#define XBRZ_JUNC_AA_MIN XBRZ_TIER_DISTINCT // 20. dark outline with an antialiasing pixel: min distance
#define XBRZ_JUNC_AA_MAX 70.0            // 20. and max distance
#define XBRZ_JUNC_AA_DARK 0.35           // 20. and the darkest of the three is darker than this (luma)
#define XBRZ_JUNC_MID 0.4                // 20. the middle step of a strong ramp is more than this times the whole
#define XBRZ_JUNC_FAR 100.0              // 20. a ramp is strong when its far end differs from E by more than this
#define XBRZ_JUNC_GRAY 12.0              // 20. a color this close to gray (Cb and Cr, x/255) is nearly gray
#define XBRZ_JUNC_HUE 8.0                // 20. two colors this close in hue (Cb and Cr only) are shades of one hue
#define XBRZ_JUNC_SHADE 0.65             // 20. two shades are one outline when this much closer to each other than to E
#define XBRZ_JUNC_TONE 0.25              // 20. E is a shade of a neighbor this much closer to it than the two neighbors are apart
#define XBRZ_LINE_SIDE 25.0              // 21. the other neighbor of a corner differs from a straight line by this
#define XBRZ_LINE_TONE 0.4               // 21. p and q are close shades when they differ by less than this times E's difference
#define XBRZ_LINE_STRONG XBRZ_TIER_STRONG // 21. a line this far from E is strong
#define XBRZ_LINE_ALONG XBRZ_TIER_TONE   // 21. E's color goes on along the cut when a pixel beside the corner is closer than this
#define XBRZ_LINE_PAST XBRZ_TIER_DISTINCT // 21. tip in an area: q differs from the pixel past E by this
#define XBRZ_LINE_BACK 0.5     // 21. tip in an area: p and q are one background
#define XBRZ_LONE23 100.0      // 23b. a dot this far from all 8 neighbors is far from everything
#define XBRZ_LOOSE 60.0        // 23. a pixel this far from each of its 4 side neighbors is loose
#define XBRZ_HOOK 90.0         // 24. a line between two colors this far apart needs a corner to go on to

// ---- Helpers of the Crisp rules ----
vec3 gCB, gCD, gCF, gCH;
bool gHaveCardC;

void ensureCardPix()
{
  if (!gHaveCardC)
  {
    gCB = toYCbCr(P( 0.0, -1.0)); gCD = toYCbCr(P(-1.0,  0.0));
    gCF = toYCbCr(P( 1.0,  0.0)); gCH = toYCbCr(P( 0.0,  1.0));
    gHaveCardC = true;
  }
}

const vec2 vX = vec2(0., -1.), hX = vec2(-1., 0.), vY = vec2(1., 0.), hY = vec2(0., -1.);
const vec2 vZ = vec2(0., 1.), hZ = vec2(1., 0.), vW = vec2(-1., 0.), hW = vec2(0., 1.);

bool sameColor(vec3 a, vec3 b) { return withinY255(a, b, XBRZ_SAME); }
float chromaSqY(vec3 a, vec3 b)
{
  vec2 dc = a.yz - b.yz;
  return dot(dc, dc);
}
bool sameTone(vec3 a, vec3 b) { return withinEqY255(a, b, XBRZ_TONE); }
// The original pixel at an offset from E (in linear YCbCr)
#define at(o) toYCbCr(P((o).x, (o).y))
float sameF(vec3 a, vec3 b) { return float(sameColor(a, b)); }
vec4 isCut(vec4 blend) { return vec4(greaterThan(blend, vec4(0.0))); }
bool anyCut(vec4 blend) { return any(greaterThan(blend, vec4(0.0))); }
float junctionNear(vec3 a, vec3 b) { return withinY255(a, b, XBRZ_JUNC_NEAR) ? 1.0 : 0.0; }
float sameAsOne(vec3 c, vec3 a, vec3 b) { return (sameColor(c, a) || sameColor(c, b)) ? 1.0 : 0.0; }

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
// ============================================================================================
// Resolve pass — Straight steps (Rule 14)
// ============================================================================================

#define XBRZ_STRAIGHT_LONG 48.0 // 14. minimum contrast for paired 3:1/4:1 steps
bool lighterSide(vec3 side, vec3 stroke) { return side.x > stroke.x && !withinY255(side, stroke, XBRZ_STRAIGHT); }
float sideTones(inout vec3 t1, inout vec3 t2, float n, vec3 c)
{
  if (n < 0.5) { t1 = c; return 1.0; }
  if (sameTone(c, t1)) return n;
  if (n < 1.5) { t2 = c; return 2.0; }
  return sameTone(c, t2) ? n : 3.0;
}

// State for walking one straight step along an edge in Rule 14:
//   n    : pixel count along the current step (valid range 2..6)
//   thin : stroke stays 1px wide (far side != stroke color X)
//   nu   : near side stays uniform in tone Y
//   fu   : far side stays uniform in its initial tone farC
//   dk   : dark stroke (X.x <= XBRZ_DARK) with both sides strictly lighter and >= XBRZ_STRAIGHT apart
//   farC : initial far-side tone; t1/t2 + nt track up to 2 distinct lighter side tones when dk holds
struct Walk { float n; bool thin, nu, fu, dk; vec3 farC, t1, t2; float nt; };

bool walkCell(inout Walk w, vec3 X, vec3 Y, vec2 o, vec2 n, bool first, bool knownX)
{
  if (!knownX && !sameTone(at(o), X)) return false;
  vec3 nr = at(o + n);
  if (sameTone(nr, X)) return false;
  w.n += 1.0;
  w.nu = w.nu && sameTone(nr, Y);
  if (w.thin)
  {
    vec3 fr = at(o - n);
    if (first) w.farC = fr;
    w.thin = !sameTone(fr, X);
    w.fu = w.fu && sameTone(fr, w.farC);
    w.dk = w.dk && lighterSide(nr, X) && lighterSide(fr, X);
    if (w.dk) { w.nt = sideTones(w.t1, w.t2, w.nt, nr); w.nt = sideTones(w.t1, w.t2, w.nt, fr); }
  }
  return w.nu || (w.thin && (w.fu || (w.dk && w.nt < 2.5)));
}
vec2 stepSide(vec3 X, vec3 Y, vec2 row1, vec2 row2, vec2 a, vec2 n, bool skipFirst)
{
  Walk w = Walk(0.0, true, true, true, X.x <= XBRZ_DARK, X, X, X, 0.0);
  for (int k = 0; k < 7; k++) { if (!walkCell(w, X, Y, row1 - float(k) * a, n, k == 0, k == 0 && skipFirst)) break; }
  float n1 = w.n;
  if (n1 >= 7.0 && w.nu && !w.thin)
  {
    for (int k = 7; k < 11; k++) { if (!walkCell(w, X, Y, row1 - float(k) * a, n, false, false)) break; }
    n1 = w.n;
  }
  if (n1 >= 5.0 && n1 <= 10.0 && w.nu && !w.thin)
  {
    vec2 pEnd = row1 - n1 * a;
    if (sameTone(at(pEnd), Y) && sameTone(at(pEnd - n), X))
      n1 = floor((n1 + 1.0) * 0.5);
  }
  if (n1 < 2.0 || n1 > 6.0 || !(w.nu || (w.thin && (w.fu || (w.dk && w.nt < 2.5))))) return vec2(0.0);
  w.n = 0.0;
  for (int k = 1; k < 8; k++) { if (w.n > n1 + 1.5 || !walkCell(w, X, Y, row2 + float(k) * a, n, false, false)) break; }
  float run = (w.n <= 6.0 && abs(n1 - w.n) <= 1.0) ? min(4.0, min(n1, w.n)) : 0.0;
  bool dark = w.dk && w.nt < 2.5;
  return vec2((w.thin && (w.nu || w.fu || dark)) ? run : 0.0, w.nu ? run : 0.0);
}
vec2 stepRun(vec3 X, vec3 Y, vec2 s, vec2 a, vec2 b, bool tryRy, bool rySkipFirst)
{
  vec2 rx = stepSide(X, Y, s, s - b, a, b, true);
  if (!tryRy) return rx;
  vec2 ry = stepSide(Y, X, s + b, s, a, -b, rySkipFirst);
  return vec2(max(rx.x, ry.x), max(rx.y, ry.y));
}
vec2 stepSlope(vec2 st, vec2 sh, float xs, float xh)
{
  if (st.x >= 2.0 && sh.x < 2.0) return vec2(st.x, 1.0);
  if (sh.x >= 2.0 && st.x < 2.0) return vec2(sh.x, 2.0);
  bool ys = xs > 0.0 && st.y >= 3.0 && sh.x < 2.0;
  bool yh = xh > 0.0 && sh.y >= 3.0 && st.x < 2.0;
  if (ys && !yh) return vec2(st.y, 1.0);
  if (yh && !ys) return vec2(sh.y, 2.0);
  return vec2(0.0);
}
float thinEnd(vec2 r, vec2 other, bool steep, float xLine)
{
  if (max(r.x, r.y * xLine) < 3.0) return 0.0;
  r = steep ? stepSlope(r, other, xLine, 0.0) : stepSlope(other, r, 0.0, xLine);
  return (r.x >= 3.0 && r.y == (steep ? 1.0 : 2.0)) ? r.x : 0.0;
}
vec3 pix3x3(vec2 o)
{
  float d1 = abs(o.x) + abs(o.y);
  if (d1 < 0.5) return gCE;
  if (d1 < 1.5 && gHaveCardC) return o.y < -0.5 ? gCB : (o.y > 0.5 ? gCH : (o.x < 0.0 ? gCD : gCF));
  if (abs(o.x) < 1.5 && abs(o.y) < 1.5 && gHaveDiagC)
    return o.y < 0.0 ? (o.x < 0.0 ? gCA : gCC) : (o.x < 0.0 ? gCG : gCI);
  return at(o);
}
bool blockedByQ3(vec2 stepOff, vec2 h, vec2 v, bool steep, vec3 pStep, vec3 pH, vec3 pV)
{
  vec2 q3 = stepOff + (steep ? h - v : v - h);
  vec3 X3 = at(q3);
  if (withinY255(X3, pStep, XBRZ_STRAIGHT) || withinY255(X3, pH, XBRZ_STRAIGHT) || withinY255(X3, pV, XBRZ_STRAIGHT))
    return false;
  float solid3 = sameF(X3, pix3x3(q3 + vec2(1.0, 0.0))) + sameF(X3, pix3x3(q3 - vec2(1.0, 0.0)))
               + sameF(X3, pix3x3(q3 + vec2(0.0, 1.0))) + sameF(X3, pix3x3(q3 - vec2(0.0, 1.0)));
  return solid3 > 0.5;
}
vec2 evalStep14(vec3 X, vec3 Y, vec2 s, vec2 a, vec2 b, bool tryRy, bool rySkipFirst)
{
  float dSq = distSqY(X, Y);
  if (dSq < SQ255(XBRZ_STRAIGHT_LONG)) return vec2(0.0);
  vec2 rr = stepRun(X, Y, s, a, b, tryRy, rySkipFirst);
  if (dSq < SQ255(XBRZ_STRAIGHT)) rr *= vec2(greaterThanEqual(rr, vec2(3.0)));
  return rr;
}

void evalSteps14(vec4 blendResult, vec4 line, vec4 haveSteepLine, vec4 haveShallowLine,
                 vec4 dE1Sq, vec4 dLOSq,
                 out vec4 nn, out vec4 ty, out vec4 thinN, out vec4 thinSteep)
{
  nn = vec4(0.0); ty = vec4(0.0); thinN = vec4(0.0); thinSteep = vec4(0.0);
  vec4 dEv14Sq = dE1Sq.xzwy, dEh14Sq = dE1Sq.yxzw, minDE14Sq = min(dEv14Sq, dEh14Sq);
  vec4 lineOn = line * isCut(blendResult)
              * vec4(greaterThanEqual(max(dEv14Sq, dEh14Sq), vec4(SQ255(XBRZ_STRAIGHT_LONG))))
              * vec4(greaterThan(minDE14Sq, vec4(SQ255(XBRZ_TONE))));
  vec4 free = vec4(equal(blendResult, vec4(0.0)));
  if (anyCut(blendResult))
  {
    free = max(free, isCut(blendResult) * vec4(lessThan(minDE14Sq, (XBRZ_JUNC_TONE * XBRZ_JUNC_TONE) * dLOSq))
                   * vec4(greaterThan(dLOSq, vec4(SQ255(XBRZ_STRAIGHT)))));
  }
  if (!any(greaterThan(lineOn + free, vec4(0.0)))) return;
  ensureCardInfo();
  vec4 cSt = free * p0DrawsLine(cardSameV(gIB, gID, gIF, gIH));
  vec4 cSh = free * p0DrawsLine(cardSameH(gIB, gID, gIF, gIH));
  if (!any(greaterThan(lineOn + cSt + cSh, vec4(0.0)))) return;
  ensureE();
  vec3 E0 = gCE;
  if (any(greaterThan(lineOn, vec4(0.0))))
  {
    for (int k = 0; k < 4; k++)
    {
      vec4 m = vec4(float(k == 0), float(k == 1), float(k == 2), float(k == 3));
      if (dot(m, lineOn) <= 0.0) continue;
      vec2 v = k == 0 ? vX : (k == 1 ? vY : (k == 2 ? vZ : vW));
      vec2 h = k == 0 ? hX : (k == 1 ? hY : (k == 2 ? hZ : hW));
      bool ryOk = dot(m, dLOSq) <= SQ255(XBRZ_TONE);
      vec3 vPix = k == 0 ? gCB : (k == 1 ? gCF : (k == 2 ? gCH : gCD));
      vec3 hPix = k == 0 ? gCD : (k == 1 ? gCB : (k == 2 ? gCF : gCH));
      vec2 r0 = dot(m, dEv14Sq) >= SQ255(XBRZ_STRAIGHT_LONG) ? evalStep14(E0, vPix, vec2(0.0), v, h, ryOk, true) : vec2(0.0);
      vec2 r1 = dot(m, dEh14Sq) >= SQ255(XBRZ_STRAIGHT_LONG) ? evalStep14(E0, hPix, vec2(0.0), h, v, ryOk, true) : vec2(0.0);
      vec2 sl = stepSlope(r0, r1, dot(m, haveSteepLine), dot(m, haveShallowLine));
      if (sl.x > 0.0 && blockedByQ3(vec2(0.0), h, v, sl.y == 1.0, E0, hPix, vPix)) sl = vec2(0.0);
      nn += m * sl.x;
      ty += m * sl.y;
    }
  }
  if (any(greaterThan(cSt + cSh, vec4(0.0))))
  {
    vec4 xSt = vec4(FLAG(gIB.x, BIT_STEEP), FLAG(gIF.y, BIT_STEEP), FLAG(gIH.z, BIT_STEEP), FLAG(gID.w, BIT_STEEP));
    vec4 xSh = vec4(FLAG(gID.x, BIT_SHALLOW), FLAG(gIB.y, BIT_SHALLOW), FLAG(gIF.z, BIT_SHALLOW), FLAG(gIH.w, BIT_SHALLOW));
    for (int k = 0; k < 4; k++)
    {
      vec4 m = vec4(float(k == 0), float(k == 1), float(k == 2), float(k == 3));
      if (dot(m, cSt + cSh) <= 0.0) continue;
      vec2 v = k == 0 ? vX : (k == 1 ? vY : (k == 2 ? vZ : vW));
      vec2 h = k == 0 ? hX : (k == 1 ? hY : (k == 2 ? hZ : hW));
      float thinS = 0.0, thinSh = 0.0;
      if (dot(m, cSt) > 0.0)
      {
        vec3 vPix = gHaveCardC ? (k == 0 ? gCB : (k == 1 ? gCF : (k == 2 ? gCH : gCD))) : at(v);
        if (withinY255(vPix, E0, XBRZ_THIN_TONE))
        {
          float xs = dot(m, xSt);
          vec3 v2Pix = at(v + v);
          vec2 r2 = evalStep14(vPix, v2Pix, v, v, h, true, false);
          if (max(r2.x, r2.y * xs) >= 3.0)
          {
            vec3 vhPix = gHaveDiagC ? (k == 0 ? gCA : (k == 1 ? gCC : (k == 2 ? gCI : gCG))) : at(v + h);
            vec2 r3 = evalStep14(vPix, vhPix, v, h, v, true, false);
            thinS = thinEnd(r2, r3, true, xs);
            if (thinS > 0.0 && blockedByQ3(v, h, v, true, vPix, vhPix, v2Pix)) thinS = 0.0;
          }
        }
      }
      if (dot(m, cSh) > 0.0)
      {
        vec3 hPix = gHaveCardC ? (k == 0 ? gCD : (k == 1 ? gCB : (k == 2 ? gCF : gCH))) : at(h);
        if (withinY255(hPix, E0, XBRZ_THIN_TONE))
        {
          float xh = dot(m, xSh);
          vec3 h2Pix = at(h + h);
          vec2 r4 = evalStep14(hPix, h2Pix, h, h, v, true, false);
          if (max(r4.x, r4.y * xh) >= 3.0)
          {
            vec3 vhPix = gHaveDiagC ? (k == 0 ? gCA : (k == 1 ? gCC : (k == 2 ? gCI : gCG))) : at(h + v);
            vec2 r5 = evalStep14(hPix, vhPix, h, v, h, true, false);
            thinSh = thinEnd(r4, r5, false, xh);
            if (thinSh > 0.0 && blockedByQ3(h, h, v, false, hPix, h2Pix, vhPix)) thinSh = 0.0;
          }
        }
      }
      if (thinS > 0.0 && thinSh > 0.0) { thinS = 0.0; thinSh = 0.0; }
      thinN += m * (thinS + thinSh);
      thinSteep += m * (thinS > 0.0 ? 1.0 : 0.0);
    }
  }
}
// ============================================================================================
// Resolve pass — Isolated pixels, junctions, straight lines, crossed cuts, knight's move
// (Rules 19, 20, 21, 22, 37)
// ============================================================================================

// ---- 19. A pixel apart keeps to itself ----
float isoSqOf5(vec3 c, float baseSq, vec3 n0, vec3 n1, vec3 n2, vec3 n3, vec3 n4)
{
  if (baseSq < SQ255(XBRZ_SAME)) return baseSq;
  return min(baseSq, min(min(distSqY(c, n0), distSqY(c, n1)),
                         min(min(distSqY(c, n2), distSqY(c, n3)), distSqY(c, n4))));
}
float squareOf(vec4 word) { return dot(BLEND(word), vec4(1.0)) == 0.0 ? 1.0 : 0.0; }

// ---- 20. Strong-ramp midpoint helper ----
float aa20(vec3 Pc, vec3 O, vec3 P2, vec3 O2, float d1, float d2)
{
  if (!sameColor(P2, Pc) || !sameColor(O2, O)) return 0.0;
  float acSq = distSqY(Pc, O);
  if (acSq <= SQ255(XBRZ_JUNC_FAR)) return 0.0;
  float s = (d1 + d2) * (1.0 / 255.0);
  return float(s * s < (XBRZ_JUNC_RAMP * XBRZ_JUNC_RAMP) * acSq);
}

// ---- 37. Knight's-move contour kin & single-corner test ----
#define XBRZ_KIN37 0.6
bool kin37(vec3 O, vec3 K, vec3 Pc)
{
  float okSq = distSqY(O, K);
  return okSq < SQ255(XBRZ_SAME) || okSq < (XBRZ_KIN37 * XBRZ_KIN37) * min(distSqY(O, Pc), distSqY(K, Pc));
}
float knightFlip37(bool s1, vec3 E, vec3 cPri, vec3 cSec, vec3 kPri, vec3 kSec, float dPri, float dSec, float cand,
                   float cutPri, float secPri, float cutSec, float secSec)
{
  bool face = s1 ? (cutSec > 0.5 && secSec < 0.5) : (cutPri > 0.5 && secPri > 0.5);
  if (!face) return 0.0;
  vec3 Pc = s1 ? cSec : cPri, O = s1 ? cPri : cSec, K = s1 ? kSec : kPri;
  if (sameColor(E, K)) return 0.0;
  float dPcE = s1 ? dSec : dPri, dOE = s1 ? dPri : dSec;
  return float(dPcE >= XBRZ_JUNCTION && dOE >= XBRZ_JUNCTION && cand + dPcE >= 1.15 * dOE && kin37(O, K, Pc));
}

// ---- 21: corner-local neighborhood frame ----
// Oriented around a corner's chosen paint direction p (color u) and unchosen side q (color w):
//   p, q   : unit cardinal offsets to painted neighbor u and unchosen neighbor w
//   u, w   : colors at +p and +q; mu, mw = colors at -p and -q; opp = diagonal pixel at -p-q
//   uw     : corner diagonal pixel at +p+q; umw = +p-q; wmu = +q-p
//   u2, w2 : two steps along +p and +q; u2mw = +2p-q; w2mu = +2q-p; uw2 = +p+2q
struct Roles
{
  vec2 p, q;
  vec3 u, w, mu, mw, opp, uw, umw, wmu, u2, w2, u2mw, w2mu, uw2;
};
Roles makeRoles(vec2 v, vec2 h, vec3 cv, vec3 ch, vec3 cvh, vec3 cvmh, vec3 chmv,
                vec3 cv2, vec3 ch2, vec3 cv2mh, vec3 ch2mv, vec3 cvp2h, vec3 chp2v,
                vec3 cmv, vec3 cmh, vec3 copp, float s)
{
  bool sv = s > 0.5;
  Roles r;
  r.p = sv ? v : h;            r.q = sv ? h : v;
  r.u = sv ? cv : ch;          r.w = sv ? ch : cv;
  r.mu = sv ? cmv : cmh;       r.mw = sv ? cmh : cmv;
  r.opp = copp;                r.uw = cvh;
  r.umw = sv ? cvmh : chmv;    r.wmu = sv ? chmv : cvmh;
  r.u2 = sv ? cv2 : ch2;       r.w2 = sv ? ch2 : cv2;
  r.u2mw = sv ? cv2mh : ch2mv; r.w2mu = sv ? ch2mv : cv2mh;
  r.uw2 = sv ? cvp2h : chp2v;
  return r;
}

// 3x3 pre-gate for Rule 21 so outer-ring fetches can be skipped when no corner matches a straight/shaded line.
// Returns 2.0 for a shaded-line seed, 1.0 for a same-color seed, 0.0 otherwise.
float line21SeedCode(vec3 u, vec3 uw, vec3 umw)
{
  float dUuwSq = distSqY(u, uw);
  if (dUuwSq < SQ255(XBRZ_TONE) && withinY255(u, umw, XBRZ_TONE) && sameColor(uw, umw)) return 2.0;
  return dUuwSq < SQ255(XBRZ_SAME) ? 1.0 : 0.0;
}

// ---- 21. A straight line does not bend ----
vec2 straight21(Roles r, vec3 E, float ln, float uwSq, float euSq, float ewSq, bool shadedLine)
{
  float minESq = min(euSq, ewSq);
  float dEwmuSq = distSqY(E, r.wmu);
  bool sEwmu = dEwmuSq < SQ255(XBRZ_SAME);
  float dEmuSq = distSqY(E, r.mu);
  bool sEmu = dEmuSq < SQ255(XBRZ_SAME);
  bool sEmw = sameColor(E, r.mw);
  if (minESq >= SQ255(XBRZ_LINE_STRONG) && sEwmu && sEmw && !sEmu && !sameColor(E, r.opp))
    return vec2(0.0);
  if (uwSq < (XBRZ_LINE_TONE * XBRZ_LINE_TONE) * minESq
      && (ln > 0.5 || sameColor(r.w, r.mw))
      && (sEmu || sEwmu
          || dEmuSq < (XBRZ_LINE_TONE * XBRZ_LINE_TONE) * distSqY(r.mu, r.u)
          || dEwmuSq < (XBRZ_LINE_TONE * XBRZ_LINE_TONE) * distSqY(r.wmu, r.u))) return vec2(0.0);
  if (minESq >= SQ255(XBRZ_LINE_STRONG) && sameColor(r.u, r.u2) && sEwmu && !withinY255(r.w, r.mw, XBRZ_LINE_PAST))
  {
    bool tipE = !sEmu && !sEmw;
    if (uwSq < (XBRZ_LINE_BACK * XBRZ_LINE_BACK) * minESq) { if (tipE) return vec2(0.0); }
    else if ((tipE || sameColor(r.w, r.w2mu)) && !(sameColor(r.u, r.mu) && sameColor(r.u, r.mw))) return vec2(1.0, 1.0);
  }
  bool middle = sameColor(r.u, r.umw) || shadedLine;
  bool four = !middle && euSq >= SQ255(XBRZ_LINE_STRONG) && !sameColor(r.w, r.umw)
           && distSqY(r.u2, r.u) > distSqY(r.u2, E)
           && sameColor(r.u, r.uw2)
           && distSqY(r.u2mw, E) < min(distSqY(r.u2mw, r.u), distSqY(r.u2mw, r.w))
           && dEwmuSq >= SQ255(XBRZ_LINE_ALONG) && !withinY255(E, r.umw, XBRZ_LINE_ALONG)
           && sameColor(r.u, at(r.p + 3.0 * r.q));
  if (!middle && !four) return vec2(0.0);
  bool takes = sameColor(r.w, r.w2) && euSq >= SQ255(XBRZ_LINE_STRONG) && sameColor(r.w, r.w2mu)
            && dEwmuSq < distSqY(r.wmu, r.w) && r.w.x < E.x;
  return vec2(1.0, takes ? 1.0 : 0.0);
}

#define ROLES_0(s) makeRoles(vX, hX, gCB, gCD, gCA, gCC, gCG, uu, ll, ruu, lld, llu, luu, gCH, gCF, gCI, s)
#define ROLES_1(s) makeRoles(vY, hY, gCF, gCB, gCC, gCI, gCA, rr, uu, rrd, luu, ruu, rru, gCD, gCH, gCG, s)
#define ROLES_2(s) makeRoles(vZ, hZ, gCH, gCF, gCI, gCG, gCC, dd, rr, ldd, rru, rrd, rdd, gCB, gCD, gCA, s)
#define ROLES_3(s) makeRoles(vW, hW, gCD, gCH, gCG, gCA, gCI, ll, dd, llu, rdd, ldd, lld, gCF, gCB, gCC, s)
bool evalOuterRules(vec4 line, vec4 dE1Sq, vec4 dLOSq, vec4 sECard,
                    inout vec4 blendResult, inout vec4 sec,
                    inout vec4 haveShallowLine, inout vec4 haveSteepLine,
                    out vec4 dE4, out vec4 cand20)
{
  dE4 = vec4(0.0);
  cand20 = vec4(0.0);

  // Exact 0-fetch gate: skip the 12 outer-ring fetches (luu..rdd) and rules 17/19/20/21/37/29
  // whenever none of those rules can fire (clean smooth edges with dLO < 24 and no special flags).
  // Diagonal INFO_AT/colors and sqrt() also defer off clean non-ring 2:1 edges.
  vec4 cutInit = isCut(blendResult);
  vec4 sh = haveShallowLine, st = haveSteepLine;
  vec4 on17 = cutInit * line * abs(sh - st) * vec4(equal(sec, st));
  vec4 hit17 = vec4(0.0);
  if (any(greaterThan(on17, vec4(0.0))))
  {
    vec4 o17 = mix(cardOppH(gIB, gID, gIF, gIH), cardOppV(gIB, gID, gIF, gIH), sh);
    hit17 = on17 * p0DrawsLine(o17)
          * mix(FLAG(o17, BIT_STEEP), FLAG(o17, BIT_SHALLOW), sh) * vec4(equal(FLAG(o17, BIT_SEC), sh));
  }
  float sqB = squareOf(gIB), sqD = squareOf(gID), sqF = squareOf(gIF), sqH = squareOf(gIH);
  vec4 sq19 = vec4(sec.x > 0.5 ? sqB : sqD, sec.y > 0.5 ? sqF : sqB, sec.z > 0.5 ? sqH : sqF, sec.w > 0.5 ? sqD : sqH);
  bool needRing = any(greaterThan(
    cutInit * (vec4(greaterThanEqual(dLOSq, vec4(SQ255(24.0)))) + sq19) + hit17, vec4(0.0)));
  if (!needRing) return false;

  ensureDiagPix();
  dE4 = sqrt(dE1Sq) * 255.0;
  cand20 = sqrt(dLOSq) * 255.0;

  // Single non-duplicated outer-ring guard (Idea 4): load luu..rdd once when any of
  // rules 17, 19, 20 or 21 can fire; rules 37 and 29 below stay outside and skip all 12 fetches.
  vec4 sqOther19 = vec4(sec.x > 0.5 ? sqD : sqB, sec.y > 0.5 ? sqB : sqF, sec.z > 0.5 ? sqF : sqH, sec.w > 0.5 ? sqH : sqD);
  vec4 need19Pre = cutInit * max(sq19, max(sqOther19 * vec4(greaterThanEqual(cand20, vec4(XBRZ_ISO_FAR))),
                                           (1.0 - line) * vec4(greaterThanEqual(cand20, vec4(XBRZ_ISO_FAR)))));
  vec4 dE1_20 = dE4.yxzw, dE2_20 = dE1_20.yzwx;
  vec4 gate20Pre = cutInit * vec4(greaterThan(cand20, vec4(XBRZ_JUNCTION))) * vec4(greaterThanEqual(min(dE1_20, dE2_20), XBRZ_JUNC_TONE * cand20));
  bool needOuter = any(greaterThan(hit17, vec4(0.0)))
                || any(greaterThan(need19Pre, vec4(0.0)))
                || any(greaterThan(gate20Pre, vec4(0.0)));
  bool haveSeed21 = false;
  vec4 seed21 = vec4(0.0);
  if (!needOuter)
  {
    vec4 c21Pre = cutInit * vec4(greaterThan(cand20, vec4(XBRZ_LINE_SIDE)));
    if (any(greaterThan(c21Pre, vec4(0.0))))
    {
      if (c21Pre.x > 0.0) seed21.x = line21SeedCode(sec.x > 0.5 ? gCB : gCD, gCA, sec.x > 0.5 ? gCC : gCG);
      if (c21Pre.y > 0.0) seed21.y = line21SeedCode(sec.y > 0.5 ? gCF : gCB, gCC, sec.y > 0.5 ? gCI : gCA);
      if (c21Pre.z > 0.0) seed21.z = line21SeedCode(sec.z > 0.5 ? gCH : gCF, gCI, sec.z > 0.5 ? gCG : gCC);
      if (c21Pre.w > 0.0) seed21.w = line21SeedCode(sec.w > 0.5 ? gCD : gCH, gCG, sec.w > 0.5 ? gCA : gCI);
      haveSeed21 = true;
      if (any(greaterThan(seed21, vec4(0.5)))) needOuter = true;
    }
  }
  if (!needOuter) return true;

  vec3 luu = toYCbCr(P(-1., -2.)), uu = toYCbCr(P(0., -2.)), ruu = toYCbCr(P(1., -2.));
  vec3 llu = toYCbCr(P(-2., -1.)), ll = toYCbCr(P(-2., 0.)), lld = toYCbCr(P(-2., 1.));
  vec3 rru = toYCbCr(P( 2., -1.)), rr = toYCbCr(P( 2., 0.)), rrd = toYCbCr(P( 2., 1.));
  vec3 ldd = toYCbCr(P(-1.,  2.)), dd = toYCbCr(P( 0., 2.)), rdd = toYCbCr(P( 1., 2.));

  float isoB = -1.0, isoD = -1.0, isoF = -1.0, isoH = -1.0;

  // ---- 17. A line drawn on one side only ----
  if (any(greaterThan(hit17, vec4(0.0))))
  {
    vec4 oDraw = hit17;
    vec4 cSh = vec4(max(max(float(sameTone(gCD, ll)), float(sameTone(gCD, lld))), max(float(sameTone(gCC, rru)), float(sameTone(gCC, ruu)))),
                    max(max(float(sameTone(gCB, uu)), float(sameTone(gCB, luu))), max(float(sameTone(gCI, rdd)), float(sameTone(gCI, rrd)))),
                    max(max(float(sameTone(gCF, rr)), float(sameTone(gCF, rru))), max(float(sameTone(gCG, lld)), float(sameTone(gCG, ldd)))),
                    max(max(float(sameTone(gCH, dd)), float(sameTone(gCH, rdd))), max(float(sameTone(gCA, luu)), float(sameTone(gCA, llu)))));
    vec4 cSt = vec4(max(max(float(sameTone(gCB, uu)), float(sameTone(gCB, ruu))), max(float(sameTone(gCG, ldd)), float(sameTone(gCG, lld)))),
                    max(max(float(sameTone(gCF, rr)), float(sameTone(gCF, rrd))), max(float(sameTone(gCA, llu)), float(sameTone(gCA, luu)))),
                    max(max(float(sameTone(gCH, dd)), float(sameTone(gCH, ldd))), max(float(sameTone(gCC, ruu)), float(sameTone(gCC, rru)))),
                    max(max(float(sameTone(gCD, ll)), float(sameTone(gCD, llu))), max(float(sameTone(gCI, rrd)), float(sameTone(gCI, rdd)))));
    oDraw *= 1.0 - mix(cSt, cSh, sh);
    vec4 rSh = vec4(sameAsOne(gCE, rru, lld), sameAsOne(gCE, rdd, luu), sameAsOne(gCE, rru, lld), sameAsOne(gCE, rdd, luu));
    vec4 rSt = vec4(sameAsOne(gCE, ruu, ldd), sameAsOne(gCE, rrd, llu), sameAsOne(gCE, ruu, ldd), sameAsOne(gCE, rrd, llu));
    oDraw *= 1.0 - mix(rSt, rSh, sh);
    vec4 notRamp17 = vec4(greaterThan(dE4.yxzw + dE4.xzwy, XBRZ_LONE_RAMP * cand20));
    vec4 need17Iso = oDraw * (1.0 - notRamp17);
    if (any(greaterThan(need17Iso, vec4(0.0))))
    {
      // Also block when the line's paint pixel is non-black (>= 0.18), 8-neighbor isolated (>= XBRZ_ISO),
      // >= 50 from E alongside the other neighbor, and E fails the unified geometric AA-ramp test.
      vec4 a2 = dE1Sq.yxzw, b2 = dE1Sq.xzwy;
      vec4 offRamp17 = 1.0 - geomRamp4(a2, b2, dLOSq, 0.35, 20.0);
      if (need17Iso.x * sec.x + need17Iso.y * (1.0 - sec.y) > 0.0)
        isoB = isoSqOf5(gCB, min(dE1Sq.x, min(dLOSq.x, dLOSq.y)), luu, uu, ruu, gCA, gCC);
      if (need17Iso.x * (1.0 - sec.x) + need17Iso.w * sec.w > 0.0)
        isoD = isoSqOf5(gCD, min(dE1Sq.y, min(dLOSq.x, dLOSq.w)), llu, gCA, ll, lld, gCG);
      if (need17Iso.y * sec.y + need17Iso.z * (1.0 - sec.z) > 0.0)
        isoF = isoSqOf5(gCF, min(dE1Sq.z, min(dLOSq.y, dLOSq.z)), gCC, rru, rr, gCI, rrd);
      if (need17Iso.z * sec.z + need17Iso.w * (1.0 - sec.w) > 0.0)
        isoH = isoSqOf5(gCH, min(dE1Sq.w, min(dLOSq.z, dLOSq.w)), gCG, gCI, ldd, dd, rdd);
      vec4 iso17 = vec4(sec.x > 0.5 ? isoB : isoD, sec.y > 0.5 ? isoF : isoB,
                        sec.z > 0.5 ? isoH : isoF, sec.w > 0.5 ? isoD : isoH);
      vec4 lumP17 = vec4(sec.x > 0.5 ? gCB.x : gCD.x, sec.y > 0.5 ? gCF.x : gCB.x,
                         sec.z > 0.5 ? gCH.x : gCF.x, sec.w > 0.5 ? gCD.x : gCH.x);
      notRamp17 = max(notRamp17, vec4(greaterThanEqual(iso17, vec4(SQ255(XBRZ_ISO))))
                               * offRamp17
                               * vec4(greaterThanEqual(lumP17, vec4(0.18)))
                               * vec4(greaterThanEqual(min(a2, b2), vec4(SQ255(50.0)))));
    }
    oDraw *= notRamp17;
    blendResult *= 1.0 - oDraw;
  }

  // ---- 19. A pixel apart keeps to itself ----
  if (anyCut(blendResult))
  {
    vec4 need19 = isCut(blendResult) * need19Pre;
    if (any(greaterThan(need19, vec4(0.0))))
    {
      if (isoB < 0.0 && need19.x + need19.y > 0.0) isoB = isoSqOf5(gCB, min(dE1Sq.x, min(dLOSq.x, dLOSq.y)), luu, uu, ruu, gCA, gCC);
      if (isoD < 0.0 && need19.x + need19.w > 0.0) isoD = isoSqOf5(gCD, min(dE1Sq.y, min(dLOSq.x, dLOSq.w)), llu, gCA, ll, lld, gCG);
      if (isoF < 0.0 && need19.y + need19.z > 0.0) isoF = isoSqOf5(gCF, min(dE1Sq.z, min(dLOSq.y, dLOSq.z)), gCC, rru, rr, gCI, rrd);
      if (isoH < 0.0 && need19.z + need19.w > 0.0) isoH = isoSqOf5(gCH, min(dE1Sq.w, min(dLOSq.z, dLOSq.w)), gCG, gCI, ldd, dd, rdd);
      vec4 near19 = vec4(sec.x > 0.5 ? isoB : isoD, sec.y > 0.5 ? isoF : isoB, sec.z > 0.5 ? isoH : isoF, sec.w > 0.5 ? isoD : isoH);
      vec4 otherNear19 = vec4(sec.x > 0.5 ? isoD : isoB, sec.y > 0.5 ? isoB : isoF, sec.z > 0.5 ? isoF : isoH, sec.w > 0.5 ? isoH : isoD);
      vec4 dEP19 = mix(dE4.yxzw, dE4.xzwy, sec), dEQ19 = mix(dE4.xzwy, dE4.yxzw, sec);
      vec4 notRamp19 = vec4(greaterThan(dEP19 + cand20, XBRZ_JUNC_RAMP3 * dEQ19));
      vec4 iso = vec4(greaterThanEqual(near19, vec4(SQ255(XBRZ_ISO))))
               * max(sq19, (1.0 - line) * vec4(greaterThanEqual(cand20, vec4(XBRZ_ISO_FAR))) * notRamp19);
      vec4 otherIso = vec4(greaterThanEqual(otherNear19, vec4(SQ255(XBRZ_ISO)))) * sqOther19
                    * vec4(greaterThanEqual(cand20, vec4(XBRZ_ISO_FAR)));
      vec4 blockP = vec4(
        sec.x > 0.5 ? (sameF(gCB, uu) * sameF(gCB, gCA)) : (sameF(gCD, ll) * sameF(gCD, gCA)),
        sec.y > 0.5 ? (sameF(gCF, rr) * sameF(gCF, gCC)) : (sameF(gCB, uu) * sameF(gCB, gCC)),
        sec.z > 0.5 ? (sameF(gCH, dd) * sameF(gCH, gCI)) : (sameF(gCF, rr) * sameF(gCF, gCI)),
        sec.w > 0.5 ? (sameF(gCD, ll) * sameF(gCD, gCG)) : (sameF(gCH, dd) * sameF(gCH, gCG)));
      otherIso *= max(blockP, vec4(
        sec.x > 0.5 ? (sameF(gCB, gCC) * (1.0 - sameF(gCB, gCA))) : (sameF(gCD, gCG) * (1.0 - sameF(gCD, gCA))),
        sec.y > 0.5 ? (sameF(gCF, gCI) * (1.0 - sameF(gCF, gCC))) : (sameF(gCB, gCA) * (1.0 - sameF(gCB, gCC))),
        sec.z > 0.5 ? (sameF(gCH, gCG) * (1.0 - sameF(gCH, gCI))) : (sameF(gCF, gCC) * (1.0 - sameF(gCF, gCI))),
        sec.w > 0.5 ? (sameF(gCD, gCA) * (1.0 - sameF(gCD, gCG))) : (sameF(gCH, gCI) * (1.0 - sameF(gCH, gCG)))));
      vec4 lone = vec4(greaterThanEqual(near19, vec4(SQ255(XBRZ_SAME)))) * (1.0 - line)
                * vec4(greaterThanEqual(cand20, vec4(XBRZ_ISO_FAR)))
                * vec4(greaterThanEqual(vec4(min(distSqY(gCA, gCB), distSqY(gCA, gCD)), min(distSqY(gCC, gCF), distSqY(gCC, gCB)),
                                             min(distSqY(gCI, gCH), distSqY(gCI, gCF)), min(distSqY(gCG, gCD), distSqY(gCG, gCH))), vec4(SQ255(XBRZ_SAME))));
      blendResult *= 1.0 - max(max(iso, otherIso), lone);
    }
  }

  // ---- 20. A corner where no edge runs ----
  {
    vec4 dE1 = dE1_20, dE2 = dE2_20;
    vec4 curCut20 = isCut(blendResult);
    vec4 gate20 = curCut20 * gate20Pre;
    if (any(greaterThan(gate20, vec4(0.0))))
    {
      vec4 nbASq = vec4(distSqY(gCD, gCA), distSqY(gCB, gCC), distSqY(gCF, gCI), distSqY(gCH, gCG));
      vec4 nbBSq = vec4(distSqY(gCB, gCA), distSqY(gCF, gCC), distSqY(gCH, gCI), distSqY(gCD, gCG));
      vec4 dgESq = vec4(distSqY(gCE, gCA), distSqY(gCE, gCC), distSqY(gCE, gCI), distSqY(gCE, gCG));
      vec4 sNbA = vec4(lessThan(nbASq, vec4(SQ255(XBRZ_SAME))));
      vec4 sNbB = vec4(lessThan(nbBSq, vec4(SQ255(XBRZ_SAME))));
      vec4 d4_20 = gate20 * vec4(greaterThan(min(min(nbASq, nbBSq), dgESq), vec4(SQ255(XBRZ_JUNCTION))));
      bool doD4_20 = any(greaterThan(d4_20, vec4(0.0)));
      {
        vec4 blkC20 = vec4(0.0), blk1_20 = vec4(0.0), blk2_20 = vec4(0.0), vOrtho = vec4(0.0);
        float sDll = 0.0, sBuu = 0.0, sFrr = 0.0, sHdd = 0.0;
        if (doD4_20)
        {
          sDll = sameF(gCD, ll); sBuu = sameF(gCB, uu); sFrr = sameF(gCF, rr); sHdd = sameF(gCH, dd);
          blkC20 = vec4(sameF(gCA, llu) * sameF(gCA, luu), sameF(gCC, ruu) * sameF(gCC, rru), sameF(gCI, rrd) * sameF(gCI, rdd), sameF(gCG, ldd) * sameF(gCG, lld));
          blk1_20 = sNbB.wxyz * vec4(sDll, sBuu, sFrr, sHdd);
          blk2_20 = sNbA.yzwx * vec4(sBuu, sFrr, sHdd, sDll);
          vOrtho = vec4(sBuu * sECard.w, sFrr * sECard.y, sHdd * sECard.x, sDll * sECard.z);
        }
        {
          vec4 sE1_20 = dE1Sq.yxzw, sE2_20 = dE1Sq.xzwy, sC_20 = dLOSq;
          vec4 lo12 = min(sE1_20, sE2_20), hi12 = max(sE1_20, sE2_20);
          vec4 maxS20 = max(hi12, sC_20);
          vec4 aS20   = min(lo12, sC_20);
          vec4 bS20   = max(lo12, min(hi12, sC_20));
          vec4 diff20 = aS20 - bS20;
          vec4 mono20 = vec4(lessThan(abs(diff20), maxS20));
          vec4 perpSq20 = max(vec4(0.0), 0.5 * (aS20 + bS20) - 0.25 * maxS20 - 0.25 * diff20 * (diff20 / max(maxS20, vec4(SAFE_EPS))));
          vec4 ramp20 = mono20 * vec4(lessThanEqual(perpSq20, min(vec4(SQ255(16.0)), (0.16 * 0.16) * maxS20)));
          vec4 cr20 = max(vec4(junctionNear(gCB, lld), junctionNear(gCF, luu), junctionNear(gCH, rru), junctionNear(gCD, rdd)),
                          vec4(junctionNear(gCD, ruu), junctionNear(gCB, rrd), junctionNear(gCF, ldd), junctionNear(gCH, llu)));
          vec4 lu20 = vec4(gCD.x, gCB.x, gCF.x, gCH.x);
          vec4 lmin20 = min(min(lu20, lu20.yzwx), vec4(gCE.x));
          vec4 ext1 = vec4(junctionNear(gCD, lld), junctionNear(gCB, luu), junctionNear(gCF, rru), junctionNear(gCH, rdd));
          vec4 ext2 = vec4(junctionNear(gCB, ruu), junctionNear(gCF, rrd), junctionNear(gCH, ldd), junctionNear(gCD, llu));
          vec4 sDgE = vec4(lessThan(dgESq, vec4(SQ255(XBRZ_SAME))));
          vec4 orthoBlock = vec4(0.0);
          if (doD4_20)
          {
            vec4 cross20 = vec4(0.0);
            if (gCE.x <= XBRZ_DARK)
            {
              cross20 = d4_20 * vec4(greaterThan(min(dE1, dE2), vec4(XBRZ_JUNCTION)))
                      * vec4(lessThan(vec4(gCE.x), min(lu20, lu20.yzwx))) * line;
              float loD = 1.0 - max(sNbA.x, max(sNbB.w, sDll)), loB = 1.0 - max(sNbB.x, max(sNbA.y, sBuu));
              float loF = 1.0 - max(sNbB.y, max(sNbA.z, sFrr)), loH = 1.0 - max(sNbA.w, max(sNbB.z, sHdd));
              cross20 *= vec4(mix(loD, loB, sec.x), mix(loB, loF, sec.y), mix(loF, loH, sec.z), mix(loH, loD, sec.w));
            }
            vec4 ortho1 = d4_20 * blkC20 * vOrtho;
            vec4 ortho2 = d4_20 * blkC20 * vOrtho.wxyz;
            ext1 *= 1.0 - max(cross20, ortho1) * blk1_20;
            ext2 *= 1.0 - max(cross20, ortho2) * blk2_20;
            orthoBlock = max(ortho1 * blk1_20, ortho2 * blk2_20);
          }
          vec4 jnDgE = vec4(lessThan(dgESq, vec4(SQ255(XBRZ_JUNC_NEAR))));
          float eAcross = max(jnDgE.w, jnDgE.y), eAlong = max(jnDgE.x, jnDgE.z);
          bool grayE = dot(gCE.yz, gCE.yz) < SQ255(XBRZ_JUNC_GRAY);
          float sC = grayE && chromaSqY(gCE, gCC) < SQ255(XBRZ_JUNC_HUE) ? dgESq.y : 4.0, sG = grayE && chromaSqY(gCE, gCG) < SQ255(XBRZ_JUNC_HUE) ? dgESq.w : 4.0;
          float sA = grayE && chromaSqY(gCE, gCA) < SQ255(XBRZ_JUNC_HUE) ? dgESq.x : 4.0, sI = grayE && chromaSqY(gCE, gCI) < SQ255(XBRZ_JUNC_HUE) ? dgESq.z : 4.0;
          vec4 shadeLimSq = (XBRZ_JUNC_SHADE * XBRZ_JUNC_SHADE) * min(sE1_20, sE2_20);
          vec4 extE = max(vec4(eAcross, eAlong, eAcross, eAlong), vec4(lessThan(vec4(min(sC, sG), min(sA, sI), min(sC, sG), min(sA, sI)), shadeLimSq)));
          vec4 sSt20 = vec4(sameF(gCB, gCG), sameF(gCF, gCA), sameF(gCH, gCC), sameF(gCD, gCI));
          vec4 sSh20 = vec4(sameF(gCD, gCC), sameF(gCB, gCI), sameF(gCF, gCG), sameF(gCH, gCA));
          vec4 stPaint20 = haveSteepLine * (1.0 - haveShallowLine) * line * sec * sSt20;
          vec4 shPaint20 = haveShallowLine * (1.0 - haveSteepLine) * line * (1.0 - sec) * sSh20;
          vec4 hiE21 = vec4(greaterThanEqual(min(dE1, dE2), vec4(XBRZ_STRAIGHT)));
          vec4 extE21St = stPaint20 * hiE21 * vec4(sECard.w * sameF(gCE, ldd), sECard.y * sameF(gCE, llu), sECard.x * sameF(gCE, ruu), sECard.z * sameF(gCE, rrd));
          vec4 extE21Sh = shPaint20 * hiE21 * vec4(sECard.z * sameF(gCE, rru), sECard.w * sameF(gCE, rdd), sECard.y * sameF(gCE, lld), sECard.x * sameF(gCE, luu));
          vec4 run21St = stPaint20 * p0DrawsLine(cardOppV(gIB, gID, gIF, gIH)) * (1.0 - orthoBlock);
          vec4 run21Sh = shPaint20 * p0DrawsLine(cardOppH(gIB, gID, gIF, gIH)) * (1.0 - orthoBlock);
          extE = max(extE, max(max(extE21St, extE21Sh), max(run21St, run21Sh)));
          vec4 chr20Sq = vec4(chromaSqY(gCB, gCD), chromaSqY(gCB, gCF), chromaSqY(gCF, gCH), chromaSqY(gCD, gCH));
          float gB20 = dot(gCB.yz, gCB.yz), gD20 = dot(gCD.yz, gCD.yz), gF20 = dot(gCF.yz, gCF.yz), gH20 = dot(gCH.yz, gCH.yz);
          vec4 gray20 = vec4(lessThan(vec4(max(gB20, gD20), max(gB20, gF20), max(gF20, gH20), max(gD20, gH20)), vec4(SQ255(XBRZ_JUNC_GRAY))));
          vec4 on20 = gate20
                    * (1.0 - vec4(lessThan(cand20, XBRZ_JUNC_SHADE * min(dE1, dE2))) * vec4(lessThan(chr20Sq, vec4(SQ255(XBRZ_JUNC_HUE)))) * gray20)
                    * (1.0 - ramp20 * cr20 * vec4(greaterThan(min(dE1, dE2), vec4(XBRZ_JUNC_AA_MIN))) * vec4(lessThan(min(dE1, dE2), vec4(XBRZ_JUNC_AA_MAX))) * vec4(lessThan(lmin20, vec4(XBRZ_JUNC_AA_DARK))))
                    * (1.0 - ext1) * (1.0 - ext2) * (1.0 - extE);
          if (any(greaterThan(on20, vec4(0.0))))
          {
            ensureDiagInfo();
            vec4 cB = p0CutNoWeak(gIB), cD = p0CutNoWeak(gID), cF = p0CutNoWeak(gIF), cH = p0CutNoWeak(gIH);
            vec4 cutA20 = p0CutNoWeak(gIA), cutC20 = p0CutNoWeak(gIC), cutG20 = p0CutNoWeak(gIG), cutI20 = p0CutNoWeak(gII);
            vec4 acA = cutA20 * vec4(lessThan(gIA, vec4(BIT_BLOCKED)));
            vec4 acC = cutC20 * vec4(lessThan(gIC, vec4(BIT_BLOCKED)));
            vec4 acG = cutG20 * vec4(lessThan(gIG, vec4(BIT_BLOCKED)));
            vec4 acI = cutI20 * vec4(lessThan(gII, vec4(BIT_BLOCKED)));
            vec4 tipH = vec4(sNbB.x * cB.z * acA.w, sNbA.y * cB.w * acC.z, sNbB.z * cH.x * acI.y, sNbA.w * cH.y * acG.x);
            vec4 tipV = vec4(sNbA.x * cD.z * acA.y, sNbB.y * cF.w * acC.x, sNbA.z * cF.x * acI.w, sNbB.w * cD.y * acG.z);
            on20 *= 1.0 - mix(tipV, tipH, vec4(1.0 - sec.x, sec.y, 1.0 - sec.z, sec.w));
            vec4 half20 = max(pickCard4(cB, cD, cF, cH, sec), p0DrawsLine(pickCard4(gIB, gID, gIF, gIH, 1.0 - sec)));
            vec4 w20 = mix(vec4(gIG.z, gIA.w, gIC.x, gII.y), vec4(gIC.z, gII.w, gIG.x, gIA.y), haveShallowLine);
            vec4 w20Tie = mix(vec4(sameF(gCH, ldd), sameF(gCD, llu), sameF(gCB, ruu), sameF(gCF, rrd)),
                              vec4(sameF(gCF, rru), sameF(gCH, rdd), sameF(gCD, lld), sameF(gCB, luu)), haveShallowLine);
            vec4 far20 = line * abs(haveShallowLine - haveSteepLine) * mix(sECard.wyxz, sECard.zwyx, haveShallowLine)
                       * p0DrawsLine(w20)
                       * max(vec4(equal(FLAG(w20, BIT_SEC), haveShallowLine)), w20Tie)
                       * vec4(equal(FLAG(w20, BIT_SHALLOW), haveShallowLine))
                       * vec4(equal(FLAG(w20, BIT_STEEP), haveSteepLine))
                       * (1.0 - orthoBlock);
            on20 *= 1.0 - max(half20, far20) * vec4(lessThan(cand20, 0.5 * min(dE1, dE2)));
            vec4 fetch20 = on20 * (1.0 - orthoBlock);
            vec4 m2 = (fetch20.y * cutA20.y * (1.0 - cutI20.y) + fetch20.w * cutA20.w * (1.0 - cutI20.w) > 0.0) ? p0CutNoWeak(INFO_AT(-2.0, -2.0)) : vec4(0.0);
            vec4 p2 = (fetch20.y * cutI20.y * (1.0 - cutA20.y) + fetch20.w * cutI20.w * (1.0 - cutA20.w) > 0.0) ? p0CutNoWeak(INFO_AT( 2.0,  2.0)) : vec4(0.0);
            vec4 u2 = (fetch20.x * cutC20.x * (1.0 - cutG20.x) + fetch20.z * cutC20.z * (1.0 - cutG20.z) > 0.0) ? p0CutNoWeak(INFO_AT( 2.0, -2.0)) : vec4(0.0);
            vec4 d2 = (fetch20.x * cutG20.x * (1.0 - cutC20.x) + fetch20.z * cutG20.z * (1.0 - cutC20.z) > 0.0) ? p0CutNoWeak(INFO_AT(-2.0,  2.0)) : vec4(0.0);
            vec4 runA = vec4(cutC20.x + cutC20.x * u2.x, cutA20.y + cutA20.y * m2.y, cutC20.z + cutC20.z * u2.z, cutA20.w + cutA20.w * m2.w);
            vec4 runB = vec4(cutG20.x + cutG20.x * d2.x, cutI20.y + cutI20.y * p2.y, cutG20.z + cutG20.z * d2.z, cutI20.w + cutI20.w * p2.w);
            on20 *= max(vec4(lessThan(1.0 + runA + runB, vec4(3.0))), orthoBlock);
            vec4 maxE20 = max(dE1, dE2);
            vec4 wide20 = mono20 * max(vec4(lessThanEqual(perpSq20, min(vec4(SQ255(22.0)), (0.22 * 0.22) * maxS20))),
                                       vec4(lessThanEqual(perpSq20, min(vec4(SQ255(26.0)), (0.26 * 0.26) * maxS20)))
                                       * vec4(lessThan(cand20, maxE20))
                                       * vec4(greaterThan(min(cand20, min(dE1, dE2)), XBRZ_JUNC_MID * maxE20)) * vec4(greaterThan(maxE20, vec4(XBRZ_JUNC_FAR))));
            vec4 keep20 = max(vec4(greaterThan(runA + runB, vec4(0.5))), (isCut(blendResult) * (1.0 - on20)).zwxy);
            on20 *= 1.0 - keep20 * wide20 * (1.0 - orthoBlock);
            if (any(greaterThan(on20, vec4(0.0))))
            {
              vec4 frame20 = vec4(sNbA.y * sameF(gCB, rru) * sNbB.w * sameF(gCD, ldd) * cutA20.z * max(sameF(gCA, uu), sameF(gCA, ll)),
                                  sNbB.x * sameF(gCB, llu) * sNbA.z * sameF(gCF, rdd) * cutC20.w * max(sameF(gCC, uu), sameF(gCC, rr)),
                                  sNbB.y * sameF(gCF, ruu) * sNbA.w * sameF(gCH, lld) * cutI20.x * max(sameF(gCI, rr), sameF(gCI, dd)),
                                  sNbA.x * sameF(gCD, luu) * sNbB.z * sameF(gCH, rrd) * cutG20.y * max(sameF(gCG, ll), sameF(gCG, dd)))
                           * (1.0 - sDgE);
              on20 *= 1.0 - frame20;
              if (any(greaterThan(on20, vec4(0.0))))
              {
                float aaV = aa20(gCB, gCH, uu, dd, dE4.x, dE4.w);
                float aaH = aa20(gCD, gCF, ll, rr, dE4.y, dE4.z);
                vec4 aa = vec4(mix(aaH, aaV, sec.x), mix(aaV, aaH, sec.y), mix(aaH, aaV, sec.z), mix(aaV, aaH, sec.w));
                vec4 c20 = isCut(blendResult);
                vec4 tip1 = sDgE.zwxy * (1.0 - sDgE) * vec4(c20.y * c20.w, c20.x * c20.z, c20.y * c20.w, c20.x * c20.z);
                on20 *= (1.0 - aa) * (1.0 - tip1);
                blendResult *= 1.0 - on20;
              }
            }
          }
        }
      }
    }
  }

  // ---- 21. A straight line does not bend ----
  vec4 cand21 = isCut(blendResult) * vec4(greaterThan(cand20, vec4(XBRZ_LINE_SIDE)));
  if (any(greaterThan(cand21, vec4(0.0))))
  {
    if (!haveSeed21)
    {
      if (cand21.x > 0.0) seed21.x = line21SeedCode(sec.x > 0.5 ? gCB : gCD, gCA, sec.x > 0.5 ? gCC : gCG);
      if (cand21.y > 0.0) seed21.y = line21SeedCode(sec.y > 0.5 ? gCF : gCB, gCC, sec.y > 0.5 ? gCI : gCA);
      if (cand21.z > 0.0) seed21.z = line21SeedCode(sec.z > 0.5 ? gCH : gCF, gCI, sec.z > 0.5 ? gCG : gCC);
      if (cand21.w > 0.0) seed21.w = line21SeedCode(sec.w > 0.5 ? gCD : gCH, gCG, sec.w > 0.5 ? gCA : gCI);
    }
    cand21 *= vec4(greaterThan(seed21, vec4(0.5)));
    if (any(greaterThan(cand21, vec4(0.0))))
    {
      ensureDiagInfo();
      vec4 cutA21 = p0CutNoWeak(gIA), cutC21 = p0CutNoWeak(gIC), cutG21 = p0CutNoWeak(gIG), cutI21 = p0CutNoWeak(gII);
      vec4 line21 = vec4(0.0), on21 = vec4(0.0);
      vec4 partSh = max(p0CutNoWeak(vec4(gID.z, gIF.w, gIF.x, gID.y)), vec4(cutC21.z, cutA21.w, cutG21.x, cutI21.y));
      vec4 partSt = max(p0CutNoWeak(vec4(gIB.z, gIB.w, gIH.x, gIH.y)), vec4(cutG21.z, cutI21.w, cutC21.x, cutA21.y));
      vec4 shOn = line * vec4(haveShallowLine.x, haveSteepLine.y, haveShallowLine.z, haveSteepLine.w);
      vec4 stOn = line * vec4(haveSteepLine.x, haveShallowLine.y, haveSteepLine.z, haveShallowLine.w);
      vec4 part21 = max(partSh * (1.0 - stOn * (1.0 - shOn)), partSt * (1.0 - shOn * (1.0 - stOn)));
      vec4 run21 = max(part21, vec4(max(cutC21.x, cutG21.x), max(cutA21.y, cutI21.y), max(cutC21.z, cutG21.z), max(cutA21.w, cutI21.w)));
      if (cand21.x > 0.0) { vec2 t = straight21(ROLES_0(sec.x), gCE, run21.x, dLOSq.x, sec.x > 0.5 ? dE1Sq.x : dE1Sq.y, sec.x > 0.5 ? dE1Sq.y : dE1Sq.x, seed21.x > 1.5); line21.x = t.x; on21.x = t.y; }
      if (cand21.y > 0.0) { vec2 t = straight21(ROLES_1(sec.y), gCE, run21.y, dLOSq.y, sec.y > 0.5 ? dE1Sq.z : dE1Sq.x, sec.y > 0.5 ? dE1Sq.x : dE1Sq.z, seed21.y > 1.5); line21.y = t.x; on21.y = t.y; }
      if (cand21.z > 0.0) { vec2 t = straight21(ROLES_2(sec.z), gCE, run21.z, dLOSq.z, sec.z > 0.5 ? dE1Sq.w : dE1Sq.z, sec.z > 0.5 ? dE1Sq.z : dE1Sq.w, seed21.z > 1.5); line21.z = t.x; on21.z = t.y; }
      if (cand21.w > 0.0) { vec2 t = straight21(ROLES_3(sec.w), gCE, run21.w, dLOSq.w, sec.w > 0.5 ? dE1Sq.y : dE1Sq.w, sec.w > 0.5 ? dE1Sq.w : dE1Sq.y, seed21.w > 1.5); line21.w = t.x; on21.w = t.y; }
      sec = abs(sec - on21);
      haveShallowLine *= 1.0 - on21;
      haveSteepLine *= 1.0 - on21;
      blendResult *= 1.0 - line21 * (1.0 - on21);
    }
  }
  return true;
}
void evalKnightAndBurr(vec4 line, vec4 sECard, vec4 dE4, vec4 cand20,
                       inout vec4 blendResult, inout vec4 sec,
                       inout vec4 haveShallowLine, inout vec4 haveSteepLine)
{
  // ---- 37. A contour by a knight's move ----
  if (any(greaterThan(isCut(blendResult) * vec4(greaterThanEqual(cand20, vec4(24.0))), vec4(0.0))))
  {
    vec4 cutK = isCut(blendResult);
    vec4 cV37 = p0CutNoWeak(cardOppV(gIB, gID, gIF, gIH));
    vec4 cH37 = p0CutNoWeak(cardOppH(gIB, gID, gIF, gIH));
    vec4 sB = FLAG(gIB, BIT_SEC), sD = FLAG(gID, BIT_SEC), sF = FLAG(gIF, BIT_SEC), sH = FLAG(gIH, BIT_SEC);
    vec4 flipK = vec4(0.0);
    if (cutK.x > 0.5 && cand20.x >= 24.0) flipK.x = knightFlip37(sec.x > 0.5, gCE, gCD, gCB, gCG, gCC, dE4.y, dE4.x, cand20.x, cH37.x, sD.z, cV37.x, sB.z);
    if (cutK.y > 0.5 && cand20.y >= 24.0) flipK.y = knightFlip37(sec.y > 0.5, gCE, gCB, gCF, gCA, gCI, dE4.x, dE4.z, cand20.y, cH37.y, sB.w, cV37.y, sF.w);
    if (cutK.z > 0.5 && cand20.z >= 24.0) flipK.z = knightFlip37(sec.z > 0.5, gCE, gCF, gCH, gCC, gCG, dE4.z, dE4.w, cand20.z, cH37.z, sF.x, cV37.z, sH.x);
    if (cutK.w > 0.5 && cand20.w >= 24.0) flipK.w = knightFlip37(sec.w > 0.5, gCE, gCH, gCD, gCI, gCA, dE4.w, dE4.y, cand20.w, cH37.w, sH.y, cV37.w, sD.y);
    if (any(greaterThan(flipK, vec4(0.0))))
    {
      vec4 straightO = vec4(sameF(gCA, sec.x > 0.5 ? gCD : gCB), sameF(gCC, sec.y > 0.5 ? gCB : gCF), sameF(gCI, sec.z > 0.5 ? gCF : gCH), sameF(gCG, sec.w > 0.5 ? gCH : gCD));
      vec4 lineO = vec4(sec.x > 0.5 ? sameF(gCG, gCD) : sameF(gCC, gCB), sec.y > 0.5 ? sameF(gCA, gCB) : sameF(gCI, gCF),
                        sec.z > 0.5 ? sameF(gCC, gCF) : sameF(gCG, gCH), sec.w > 0.5 ? sameF(gCI, gCH) : sameF(gCA, gCD));
      vec4 block37 = vec4(sECard.z * sECard.w * sameF(gCE, gCI), sECard.y * sECard.w * sameF(gCE, gCG),
                          sECard.x * sECard.y * sameF(gCE, gCA), sECard.x * sECard.z * sameF(gCE, gCC));
      blendResult *= 1.0 - flipK * straightO * lineO * block37;
      flipK *= 1.0 - straightO;
      sec = abs(sec - flipK);
      haveShallowLine *= 1.0 - flipK * sec;
      haveSteepLine   *= 1.0 - flipK * (1.0 - sec);
    }
  }

  // ---- 29. The burr of a square stroke ----
  if (gCE.x <= XBRZ_DARK && dot(sECard, vec4(1.0)) == 1.0
      && any(greaterThan(isCut(blendResult) * line * vec4(greaterThan(cand20, vec4(XBRZ_JUNCTION))), vec4(0.0))))
  {
    ensureDiagInfo();
    vec4 nC = p0CutNoWeak(mix(rotCW(cardOppV(gIB, gID, gIF, gIH)), rotCCW(cardOppH(gIB, gID, gIF, gIH)), sec));
    vec4 dEN = mix(dE4.yxzw, dE4.xzwy, sec);
    vec4 cP = p0CutNoWeak(diagOpp(gIA, gIC, gIG, gII));
    vec4 oA = mix(vec4(sameF(gCA, gCB), sameF(gCC, gCF), sameF(gCI, gCH), sameF(gCG, gCD)), vec4(sameF(gCA, gCD), sameF(gCC, gCB), sameF(gCI, gCF), sameF(gCG, gCH)), sec);
    vec4 ok1_29 = vec4(gIC.x, gIA.y, gIC.z, gIA.w), ok2_29 = vec4(gIG.x, gII.y, gIG.z, gII.w);
    vec4 ok = p0ActiveCut(ok1_29) + p0ActiveCut(ok2_29);
    vec4 tip = vec4(sECard.z + sECard.w, sECard.y + sECard.w, sECard.x + sECard.y, sECard.x + sECard.z);
    vec4 lN = mix(vec4(gCD.x, gCB.x, gCF.x, gCH.x), vec4(gCB.x, gCF.x, gCH.x, gCD.x), sec);
    float sA = sameF(gCE, gCA), sC = sameF(gCE, gCC), sG = sameF(gCE, gCG), sI = sameF(gCE, gCI);
    tip *= 1.0 - min(vec4(sA + sC + sG, sC + sA + sI, sI + sC + sG, sG + sA + sI), vec4(1.0));
    tip *= vec4(greaterThan(lN, vec4(gCE.x)));
    vec4 burr = tip * vec4(lessThan(ok, vec4(0.5))) * isCut(blendResult) * line * oA * (1.0 - nC) * (1.0 - cP)
              * vec4(greaterThan(cand20, vec4(XBRZ_JUNCTION))) * vec4(greaterThanEqual(dEN, vec4(XBRZ_STRAIGHT)));
    blendResult *= 1.0 - burr;
  }
}

void evalPostRules(bool ranRing, vec4 blockedBit, vec4 weak, inout vec4 line, vec4 dE1Sq, vec4 dLOSq, vec4 sECard,
                   inout vec4 dE4, inout vec4 cand20, inout vec4 blendResult, inout vec4 sec,
                   inout vec4 haveShallowLine, inout vec4 haveSteepLine,
                   out vec4 small23, out vec4 hook24)
{
  small23 = vec4(0.0);
  hook24 = vec4(0.0);

  // ---- 28. Two 2:1 cuts that cross ----
  vec4 p28pre = isCut(blendResult) * line * mix(haveSteepLine, haveShallowLine, sec);
  if (any(greaterThan(p28pre, vec4(0.5))))
  {
    vec4 nW = pickCard4(gIB, gID, gIF, gIH, sec);
    vec4 pair = p28pre * p0DrawsLine(nW) * vec4(equal(FLAG(nW, BIT_SEC), sec))
              * mix(FLAG(nW, BIT_STEEP), FLAG(nW, BIT_SHALLOW), sec)
              * (1.0 - FLAG(nW, BIT_TONE) * (1.0 - blockedBit) * (1.0 - weak));
    if (any(greaterThan(pair, vec4(0.5))))
    {
      ensureDiagPix();
      blendResult *= 1.0 - dropCross28(pair, sec, gCE, gCA, gCB, gCC, gCD, gCF, gCG, gCH, gCI);
    }
  }

  // ---- 24. A line with nothing to go on to ----
  if (anyCut(blendResult))
  {
    vec4 pDistSq = mix(dE1Sq.yxzw, dE1Sq.xzwy, sec);
    vec4 lone24 = line * isCut(blendResult) * abs(haveShallowLine - haveSteepLine)
                * vec4(greaterThanEqual(pDistSq, vec4(SQ255(XBRZ_HOOK))));
    if (any(greaterThan(lone24, vec4(0.0))))
    {
      ensureDiagInfo();
      vec4 cSh24 = p0CutNoWeak(vec4(gID.z, gIF.w, gIF.x, gID.y));
      vec4 cSt24 = p0CutNoWeak(vec4(gIB.z, gIB.w, gIH.x, gIH.y));
      vec4 gSh24 = p0CutNoWeak(vec4(gIC.z, gIA.w, gIG.x, gII.y));
      vec4 gSt24 = p0CutNoWeak(vec4(gIG.z, gII.w, gIC.x, gIA.y));
      vec4 steepOnScreen = vec4(haveSteepLine.x, haveShallowLine.y, haveSteepLine.z, haveShallowLine.w);
      vec4 part = mix(max(cSh24, gSh24), max(cSt24, gSt24), steepOnScreen);
      vec4 dW24 = diagOpp(gIA, gIC, gIG, gII);
      vec4 diag24 = p0DrawsLine(dW24)
                  * vec4(equal(FLAG(dW24, BIT_SHALLOW), haveShallowLine))
                  * vec4(equal(FLAG(dW24, BIT_STEEP), haveSteepLine))
                  * vec4(lessThan(dLOSq, vec4(SQ255(XBRZ_SAME))));
      hook24 = lone24 * (1.0 - max(part, diag24));
      if (any(greaterThan(hook24, vec4(0.0))))
      {
        ensureDiagPix();
        vec4 wAdj24 = vec4(haveSteepLine.x > 0.5 ? gIC.z : gIG.z, haveSteepLine.y > 0.5 ? gII.w : gIA.w,
                           haveSteepLine.z > 0.5 ? gIG.x : gIC.x, haveSteepLine.w > 0.5 ? gIA.y : gII.y);
        vec4 sAdj24 = vec4(haveSteepLine.x > 0.5 ? sameF(gCB, gCC) : sameF(gCD, gCG), haveSteepLine.y > 0.5 ? sameF(gCF, gCI) : sameF(gCB, gCA),
                           haveSteepLine.z > 0.5 ? sameF(gCH, gCG) : sameF(gCF, gCC), haveSteepLine.w > 0.5 ? sameF(gCD, gCA) : sameF(gCH, gCI));
        hook24 *= 1.0 - p0DrawsLine(wAdj24) * sAdj24;
      }
    }
  }

  // ---- 23. A loose pixel is a square with rounded corners ----
  float minDE1Sq = min(min(dE1Sq.x, dE1Sq.y), min(dE1Sq.z, dE1Sq.w));
  float nCut23 = dot(isCut(blendResult), vec4(1.0));
  if (nCut23 > 3.5 && minDE1Sq >= SQ255(XBRZ_LOOSE))
  {
    ensureDiagPix();
    if (sameF(gCE, gCA) + sameF(gCE, gCC) + sameF(gCE, gCG) + sameF(gCE, gCI) < 0.5)
    {
      line = vec4(0.0); haveShallowLine = vec4(0.0); haveSteepLine = vec4(0.0);
      small23 = vec4(1.0);
    }
  }
  // ---- 23b. A loose pixel cut by different colors ----
  if (dot(small23, vec4(1.0)) < 0.5 && nCut23 > 2.5 && minDE1Sq >= SQ255(XBRZ_LONE23))
  {
    ensureDiagPix();
    if (!withinY255(gCE, gCA, XBRZ_LONE23) && !withinY255(gCE, gCC, XBRZ_LONE23) && !withinY255(gCE, gCG, XBRZ_LONE23) && !withinY255(gCE, gCI, XBRZ_LONE23))
    {
      vec4 cutB = isCut(blendResult);
      vec3 kx = sec.x > 0.5 ? gCB : gCD, ky = sec.y > 0.5 ? gCF : gCB, kz = sec.z > 0.5 ? gCH : gCF, kw = sec.w > 0.5 ? gCD : gCH;
      float farSq = 0.0;
      if (cutB.x * cutB.y > 0.5) farSq = max(farSq, distSqY(kx, ky));
      if (cutB.y * cutB.z > 0.5) farSq = max(farSq, distSqY(ky, kz));
      if (cutB.z * cutB.w > 0.5) farSq = max(farSq, distSqY(kz, kw));
      if (cutB.w * cutB.x > 0.5) farSq = max(farSq, distSqY(kw, kx));
      if (cutB.x * cutB.z > 0.5) farSq = max(farSq, distSqY(kx, kz));
      if (cutB.y * cutB.w > 0.5) farSq = max(farSq, distSqY(ky, kw));
      if (farSq >= SQ255(XBRZ_LOOSE))
      {
        vec4 pair = vec4(lessThan(dLOSq, vec4(SQ255(XBRZ_SAME))));
        blendResult *= pair;
        line = vec4(0.0); haveShallowLine = vec4(0.0); haveSteepLine = vec4(0.0);
        small23 = isCut(blendResult);
      }
    }
  }

  // ---- 15b & 14b. Lone-pixel stub recovery (45-deg bridge & dark 2:1 coupling) + 2-1-2 arc smoothing ----
  {
    vec4 cutB = isCut(blendResult);
    vec4 stub = cutB * (1.0 - line) * (1.0 - small23);
    vec4 dMinCSq = min(dE1Sq.yxzw, dE1Sq.xzwy);
    vec4 baseB = stub * vec4(lessThan(dLOSq, vec4(SQ255(XBRZ_SAME)))) * vec4(greaterThanEqual(dMinCSq, vec4(SQ255(XBRZ_STRAIGHT))));
    if (any(greaterThan(baseB, vec4(0.5))))
    {
      ensureDiagPix();
      ensureDiagInfo();
      vec4 dOppMaxSq = max(dE1Sq.yxzw, dE1Sq.xzwy).zwxy;
      vec4 oppLine = (line * (1.0 - hook24)).zwxy;
      vec4 diagE = vec4(sameF(gCE, gCA), sameF(gCE, gCC), sameF(gCE, gCI), sameF(gCE, gCG));
      float notDotE = float(minDE1Sq < SQ255(XBRZ_LOOSE)
                            || dot(diagE, vec4(1.0)) > 0.5);
      float isTwoCut = float(dot(cutB, vec4(1.0)) < 2.5);
      vec4 twoCutBridge = vec4(isTwoCut) * (1.0 - oppLine)
                        * vec4(greaterThanEqual(dLOSq.zwxy, vec4(SQ255(XBRZ_SAME))))
                        * vec4(lessThan(4.0 * dMinCSq.zwxy, dMinCSq));
      vec4 adjLine = cutB * line * (1.0 - hook24) * vec4(lessThan(dLOSq, vec4(SQ255(XBRZ_SAME)))) * diagE;
      vec4 adjBridge = vec4(isTwoCut) * diagE * max(adjLine.yzwx, adjLine.wxyz);
      vec4 adjWeak = cutB * (1.0 - line) * vec4(greaterThanEqual(dLOSq, vec4(SQ255(XBRZ_SAME))));
      vec4 oW15 = diagOpp(gIA, gIC, gIG, gII);
      vec4 oLine15 = p0DrawsLine(oW15);
      vec4 lDiag15 = 0.5 * (vec4(gCD.x, gCB.x, gCF.x, gCH.x) + vec4(gCB.x, gCF.x, gCH.x, gCD.x));
      vec4 lOpp15 = vec4(gCA.x, gCC.x, gCI.x, gCG.x);
      vec4 darkDiag15 = vec4(lessThanEqual(lDiag15, vec4(XBRZ_DARK)))
                      * vec4(greaterThanEqual(min(vec4(gCE.x), lOpp15), lDiag15 + 0.2));
      vec4 darkAdjBridge = vec4(isTwoCut * notDotE) * max(adjWeak.yzwx, adjWeak.wxyz) * oLine15 * darkDiag15;
      vec4 promB = baseB
                 * max(cutB.zwxy * max(vec4(notDotE) * max(1.0 - oppLine, vec4(lessThan(2.25 * dOppMaxSq, dMinCSq))), twoCutBridge),
                       max(adjBridge, darkAdjBridge));
      line = max(line, promB);
      stub *= 1.0 - promB;
    }
    if (gCE.x <= XBRZ_DARK && any(greaterThan(stub, vec4(0.5))))
    {
      ensureDiagPix();
      if (!ranRing)
      {
        dE4 = sqrt(dE1Sq) * 255.0;
        cand20 = sqrt(dLOSq) * 255.0;
      }
      // Exact D4 neighbor words along each corner's local h (shallow) and v (steep) axes:
      // x: h=D, v=B | y: h=B, v=F | z: h=F, v=H | w: h=H, v=D
      vec4 wSh = cardSameH(gIB, gID, gIF, gIH);
      vec4 wSt = cardSameV(gIB, gID, gIF, gIH);
      vec4 nSh = p0DrawsLine(wSh) * FLAG(wSh, BIT_SHALLOW) * (1.0 - FLAG(wSh, BIT_STEEP));
      vec4 nSt = p0DrawsLine(wSt) * FLAG(wSt, BIT_STEEP) * (1.0 - FLAG(wSt, BIT_SHALLOW));
      vec4 contE_sh = sECard.zwyx;
      vec4 contE_st = sECard.wyxz;
      vec4 wall_sh  = vec4(sameF(gCB, gCA) * sameF(gCB, gCC), sameF(gCF, gCC) * sameF(gCF, gCI),
                           sameF(gCH, gCI) * sameF(gCH, gCG), sameF(gCD, gCG) * sameF(gCD, gCA));
      vec4 wall_st  = wall_sh.wxyz;
      vec4 dEh5 = dE4.yxzw, dEv5 = dE4.xzwy;
      vec4 rampSh = vec4(lessThan(dEh5 + cand20, 1.30 * dEv5));
      vec4 rampSt = vec4(lessThan(dEv5 + cand20, 1.30 * dEh5));
      vec4 pSh = stub * nSh * (1.0 - nSt) * contE_sh * wall_sh * rampSh * (1.0 - sec);
      vec4 pSt = stub * nSt * (1.0 - nSh) * contE_st * wall_st * rampSt * sec;
      vec4 prom = max(pSh, pSt);
      line            = max(line, prom);
      haveShallowLine = max(haveShallowLine, pSh);
      haveSteepLine   = max(haveSteepLine,   pSt);
    }
  }
}
void evalBlockedAndTone(inout vec4 info, inout vec4 blendResult,
                        out vec4 weak, out vec4 haveShallowLine, out vec4 haveSteepLine)
{
  weak = vec4(equal(blendResult, vec4(3.0)));
  if (max(max(info.x, info.y), max(info.z, info.w)) >= BIT_BLOCKED || dot(weak, vec4(1.0)) > 0.0)
  {
    vec4 blocked = p0IsBlocked(info);
    info -= BIT_BLOCKED * blocked;
    ensureDiagInfo();
    vec4 aA = p0ActiveCut(gIC);
    vec4 aB = p0ActiveCut(gIG);
    vec4 aC = p0ActiveCut(gII);
    vec4 aD = p0ActiveCut(gIA);

    // ---- 2. Diagonal limit: a blocked corner is cut only where it continues a cut ----
    vec4 chain = vec4(max(aA.x, aB.x), max(aC.y, aD.y), max(aA.z, aB.z), max(aC.w, aD.w));
    if (XBRZ_MINC > 0.0)
    {
      // A blocked 45-deg cut must not chain off a diagonal neighbor's 2:1 cut whose short edge
      // faces the shared cardinal neighbor when that diagonal neighbor belongs to the shared
      // cardinal's region (< 45) rather than E's region (>= 60).
      vec4 b45 = blocked * p0IsLine45(info);
      vec4 oppCut = p0CutNoWeak(diagOpp(gIA, gIC, gIG, gII));
      vec4 farA = vec4(FLAG(gIC.x, BIT_SHALLOW), FLAG(gII.y, BIT_SHALLOW), FLAG(gIG.z, BIT_SHALLOW), FLAG(gIA.w, BIT_SHALLOW));
      vec4 farB = vec4(FLAG(gIG.x, BIT_STEEP),   FLAG(gIA.y, BIT_STEEP),   FLAG(gIC.z, BIT_STEEP),   FLAG(gII.w, BIT_STEEP));
      vec4 a1 = vec4(aA.x, aC.y, aB.z, aD.w);
      vec4 a2 = vec4(aB.x, aD.y, aA.z, aC.w);
      vec4 ln1 = vec4(FLAG(gIC.x, BIT_LINE), FLAG(gII.y, BIT_LINE), FLAG(gIG.z, BIT_LINE), FLAG(gIA.w, BIT_LINE));
      vec4 ln2 = vec4(FLAG(gIG.x, BIT_LINE), FLAG(gIA.y, BIT_LINE), FLAG(gIC.z, BIT_LINE), FLAG(gII.w, BIT_LINE));
      a1 *= mix(vec4(1.0), max(ln1, oppCut), b45);
      a2 *= mix(vec4(1.0), max(ln2, oppCut), b45);
      chain = mix(chain, max(a1, a2), b45);
      vec4 chSafe = max(a1 * (1.0 - farA), a2 * (1.0 - farB));
      vec4 chFarOnly = b45 * chain * (1.0 - chSafe);
      if (dot(chFarOnly, vec4(1.0)) > 0.5)
      {
        ensureE();
        ensureDiagPix();
        ensureCardPix();
        float sEC = float(withinY255(gCE, gCC, 60.0));
        float sEG = float(withinY255(gCE, gCG, 60.0));
        float sEI = float(withinY255(gCE, gCI, 60.0));
        float sEA = float(withinY255(gCE, gCA, 60.0));
        vec4 s1 = vec4(sEC, sEI, sEG, sEA);
        vec4 s2 = vec4(sEG, sEA, sEC, sEI);
        vec4 sameCard1 = vec4(float(withinY255(gCB, gCC, 45.0)), float(withinY255(gCF, gCI, 45.0)),
                              float(withinY255(gCH, gCG, 45.0)), float(withinY255(gCD, gCA, 45.0)));
        vec4 sameCard2 = vec4(float(withinY255(gCD, gCG, 45.0)), float(withinY255(gCB, gCA, 45.0)),
                              float(withinY255(gCF, gCC, 45.0)), float(withinY255(gCH, gCI, 45.0)));
        vec4 okFar = max(a1 * farA * max(s1, 1.0 - sameCard1), a2 * farB * max(s2, 1.0 - sameCard2));
        chain = mix(chain, max(chSafe, okFar), chFarOnly);
      }
    }
    vec4 ln0 = FLAG(info, BIT_LINE);
    vec4 lineB = blocked * ln0 * vec4(greaterThan(blendResult, vec4(0.0))) * (1.0 - chain);
    vec4 meet = vec4(0.0);
    if (dot(lineB, vec4(1.0)) > 0.0)
    {
      ensureE();
      ensureCardInfo();
      vec4 sec2 = FLAG(info, BIT_SEC);
      vec4 nO = pickCard4(gIB, gID, gIF, gIH, sec2);
      ensureDiagPix();
      vec3 dX = sec2.x > 0.5 ? gCC : gCG, dY = sec2.y > 0.5 ? gCI : gCA;
      vec3 dZ = sec2.z > 0.5 ? gCG : gCC, dW = sec2.w > 0.5 ? gCA : gCI;
      vec4 sameE = vec4(float(withinEqY255(gCE, dX, 20.0)), float(withinEqY255(gCE, dY, 20.0)),
                        float(withinEqY255(gCE, dZ, 20.0)), float(withinEqY255(gCE, dW, 20.0)));
      meet = p0ActiveCut(nO) * FLAG(nO, BIT_LINE)
           * max(1.0 - abs(FLAG(nO, BIT_SEC) - sec2), abs(FLAG(nO, BIT_SEC) - sec2) * sameE)
           * ln0;
      if (XBRZ_MINC > 0.0)
      {
        // A blocked line corner whose 2:1 partner (iB.z/iD.z) draws a steep/shallow 2:1 line
        // along E's own color (E ~ C for steep x, E ~ G for shallow x) continues that 2:1 edge,
        // unless E is a flat 2D background corner bridging two unrelated foreground colors.
        vec4 sEC2 = vec4(float(withinEqY255(gCE, gCC, 20.0)), float(withinEqY255(gCE, gCI, 20.0)),
                         float(withinEqY255(gCE, gCG, 20.0)), float(withinEqY255(gCE, gCA, 20.0)));
        vec4 sEG2 = sEC2.zwxy;
        vec4 wSt2 = cardOppV(gIB, gID, gIF, gIH);
        vec4 wSh2 = cardOppH(gIB, gID, gIF, gIH);
        vec4 mSt2 = lineB * p0ActiveCut(wSt2) * FLAG(wSt2, BIT_LINE) * FLAG(wSt2, BIT_STEEP) * (1.0 - FLAG(wSt2, BIT_SHALLOW)) * sEC2;
        vec4 mSh2 = lineB * p0ActiveCut(wSh2) * FLAG(wSh2, BIT_LINE) * FLAG(wSh2, BIT_SHALLOW) * (1.0 - FLAG(wSh2, BIT_STEEP)) * sEG2;
        vec4 m21 = max(mSt2, mSh2);
        if (dot(m21, vec4(1.0)) > 0.5)
        {
          ensureCardPix();
          float sEB2 = float(withinEqY255(gCE, gCB, 20.0)), sED2 = float(withinEqY255(gCE, gCD, 20.0));
          float sEF2 = float(withinEqY255(gCE, gCF, 20.0)), sEH2 = float(withinEqY255(gCE, gCH, 20.0));
          vec4 flatOpp2 = vec4(sEF2 * sEH2, sED2 * sEH2, sED2 * sEB2, sEF2 * sEB2);
          vec4 samePair2 = vec4(float(withinEqY255(gCB, gCD, 20.0)), float(withinEqY255(gCB, gCF, 20.0)),
                                float(withinEqY255(gCF, gCH, 20.0)), float(withinEqY255(gCH, gCD, 20.0)));
          float dLB2 = 16.0 * (gCB.x - gCE.x), dLD2 = 16.0 * (gCD.x - gCE.x);
          float dLF2 = 16.0 * (gCF.x - gCE.x), dLH2 = 16.0 * (gCH.x - gCE.x);
          vec4 samePol2 = vec4(greaterThanEqual(vec4(dLB2 * dLD2, dLB2 * dLF2, dLF2 * dLH2, dLH2 * dLD2), vec4(0.0)));
          meet = max(meet, m21 * max((1.0 - flatOpp2) * samePol2, samePair2));
        }
      }
    }
    if (XBRZ_MINC > 0.0 && dot(blocked * max(chain, meet), vec4(1.0)) > 0.5)
    {
      ensureE();
      ensureCardPix();
      float minS2 = min(min(distSqY(gCE, gCB), distSqY(gCE, gCD)),
                        min(distSqY(gCE, gCF), distSqY(gCE, gCH)));
      float minP2 = min(min(distSqY(gCB, gCD), distSqY(gCB, gCF)),
                        min(distSqY(gCF, gCH), distSqY(gCH, gCD)));
      if (minS2 >= SQ255(20.0) && withinY255(gCD, gCF, XBRZ_SAME)
          && withinY255(gCB, gCH, XBRZ_SAME) && minP2 > SQ255(100.0))
      {
        chain *= 1.0 - blocked;
        meet *= 1.0 - blocked;
      }
    }
    blendResult *= max(1.0 - blocked, max(chain, meet));

    // ---- 1. Minimum contrast: a weak corner is cut only inside a cut diagonal (or paired with a strong same-slope 2:1 opposite corner) ----
    vec4 wKeep1 = vec4(min(aA.x, aB.x), min(aC.y, aD.y), min(aA.z, aB.z), min(aC.w, aD.w));
    if (XBRZ_MINC > 0.0 && dot(weak, vec4(1.0)) > 0.5)
    {
      vec4 st1 = FLAG(info, BIT_STEEP), sh1 = FLAG(info, BIT_SHALLOW);
      vec4 is21_1 = ln0 * abs(st1 - sh1);
      vec4 oppWeak1 = weak * is21_1 * isCut(blendResult.zwxy) * (1.0 - weak.zwxy) * is21_1.zwxy
                    * vec4(equal(st1, st1.zwxy)) * vec4(equal(sh1, sh1.zwxy));
      if (dot(oppWeak1, vec4(1.0)) > 0.5)
      {
        ensureCardPix();
        vec4 sPair1 = vec4(float(sameColor(gCB, gCD)), float(sameColor(gCB, gCF)),
                           float(sameColor(gCF, gCH)), float(sameColor(gCH, gCD)));
        wKeep1 = max(wKeep1, oppWeak1 * sPair1);
      }
    }
    blendResult *= mix(vec4(1.0), wKeep1, weak);
  }

  haveShallowLine = FLAG(info, BIT_SHALLOW);
  haveSteepLine = FLAG(info, BIT_STEEP);

  // ---- 9. Line shapes, second part ----
  vec4 tone = p0IsTone(info) * vec4(greaterThan(blendResult, vec4(0.0)));
  if (tone.x + tone.y + tone.z + tone.w > 0.0)
  {
    ensureCardInfo();
    vec4 drawL = p0DrawsLine(gID), drawR = p0DrawsLine(gIF);
    vec4 drawU = p0DrawsLine(gIB), drawD = p0DrawsLine(gIH);
    vec4 steepN = vec4(drawL.z * FLAG(gID.z, BIT_STEEP), drawU.w * FLAG(gIB.w, BIT_STEEP),
                       drawR.x * FLAG(gIF.x, BIT_STEEP), drawD.y * FLAG(gIH.y, BIT_STEEP));
    vec4 shallowN = vec4(drawU.z * FLAG(gIB.z, BIT_SHALLOW), drawR.w * FLAG(gIF.w, BIT_SHALLOW),
                         drawD.x * FLAG(gIH.x, BIT_SHALLOW), drawL.y * FLAG(gID.y, BIT_SHALLOW));
    haveSteepLine *= 1.0 - tone * steepN;
    haveShallowLine *= 1.0 - tone * shallowN;
  }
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
  gOrigInv = 1.0 / PassPrev2TextureSize;
  gOrigMax = (ORIG_INPUT_SIZE - 0.5) * gOrigInv;
  vec2 pos = fract(vTexCoord * TextureSize) - vec2(0.5, 0.5);
  coord = vTexCoord - pos * gSrcInv;
  ocoord = coord * TextureSize * gOrigInv;
#endif
  gHaveCardI = false; gHaveDiagI = false; gHaveE = false; gHaveDiagC = false;
  gHaveCardC = false;
  vec4 info = INFO_AT(0.0, 0.0);
  bool infoZero = dot(info, vec4(1.0)) < 0.5;
  if (infoZero)
  {
    if (XBRZ_MINC <= 0.0) { FRAG_OUT = vec4(0.0); return; }
    ensureCardInfo();
    if (dot(p0DrawsLine(cardSameV(gIB, gID, gIF, gIH)) + p0DrawsLine(cardSameH(gIB, gID, gIF, gIH)), vec4(1.0)) < 0.5)
    { FRAG_OUT = vec4(0.0); return; }
  }
  vec4 blockedBit = p0IsBlocked(info);
  vec4 blendResult = BLEND(info);
  vec4 weak, haveShallowLine, haveSteepLine;
  evalBlockedAndTone(info, blendResult, weak, haveShallowLine, haveSteepLine);

  vec4 line = FLAG(info, BIT_LINE);
  vec4 sec = FLAG(info, BIT_SEC);
  vec4 small23 = vec4(0.0);
  vec4 hook24 = vec4(0.0);
  vec4 nn = vec4(0.0), ty = vec4(0.0), thinN = vec4(0.0), thinSteep = vec4(0.0);
  vec4 dE1Sq = vec4(0.0), dLOSq = vec4(0.0);
  vec4 dE4 = vec4(0.0), cand20 = vec4(0.0);
  if (XBRZ_MINC > 0.0)
  {
    if (anyCut(blendResult))
    {
      ensureCardInfo();
      ensureCardPix();
      ensureE();

      dE1Sq = vec4(distSqY(gCE, gCB), distSqY(gCE, gCD), distSqY(gCE, gCF), distSqY(gCE, gCH));
      dLOSq = vec4(distSqY(gCD, gCB), distSqY(gCB, gCF), distSqY(gCF, gCH), distSqY(gCH, gCD));
      vec4 sECard = vec4(lessThan(dE1Sq, vec4(SQ255(XBRZ_SAME))));

      bool ranRing = evalOuterRules(line, dE1Sq, dLOSq, sECard,
                                    blendResult, sec, haveShallowLine, haveSteepLine, dE4, cand20);
      if (ranRing)
      {
        evalKnightAndBurr(line, sECard, dE4, cand20,
                          blendResult, sec, haveShallowLine, haveSteepLine);
      }
      evalPostRules(ranRing, blockedBit, weak, line, dE1Sq, dLOSq, sECard,
                    dE4, cand20, blendResult, sec, haveShallowLine, haveSteepLine, small23, hook24);
    }

    // ---- 14. Straight steps ----
    evalSteps14(blendResult, line, haveSteepLine, haveShallowLine,
                dE1Sq, dLOSq,
                nn, ty, thinN, thinSteep);
  }
  vec4 over = vec4(greaterThan(nn, vec4(0.0)));
  haveSteepLine = mix(haveSteepLine, vec4(equal(ty, vec4(1.0))), over);
  haveShallowLine = mix(haveShallowLine, vec4(equal(ty, vec4(2.0))), over);
  hook24 *= 1.0 - over;
  line *= 1.0 - hook24; haveShallowLine *= 1.0 - hook24; haveSteepLine *= 1.0 - hook24;
  vec4 isThin = vec4(greaterThan(thinN, vec4(0.0)));
  vec4 slope = mix(nn, thinN, isThin);
  vec4 cutFinal = isCut(blendResult);
  vec4 res = min(blendResult, vec4(1.0)) + (2.0 * small23 + 4.0 * line + 8.0 * sec + 16.0 * haveShallowLine + 64.0 * haveSteepLine) * cutFinal;
  res = mix(res, 2.0 + 4.0 + 24.0 * (1.0 - thinSteep) + 64.0 * thinSteep, isThin);
  res += 32.0 * vec4(equal(slope, vec4(3.0))) + 128.0 * vec4(equal(slope, vec4(4.0)));
  if (XBRZ_MINC > 0.0)
  {
    vec4 isDead = 1.0 - max(cutFinal, isThin);
    // Dead corners (BLEND == 0): pack lossless pass-0 tombstone (0 if never cut)
    vec4 noWeak0 = p0CutNoWeak(info);
    vec4 act0 = noWeak0 * (1.0 - blockedBit);
    vec4 noWeakLine = noWeak0 * FLAG(info, BIT_LINE);
    vec4 noTone0 = 1.0 - FLAG(info, BIT_TONE);
    float hasLiveOrAct = float(dot(cutFinal + isThin + act0, vec4(1.0)) > 0.5);
    vec4 tomb = BIT_TOMB_CUT * max(hasLiveOrAct * cut4(info), noWeakLine)
              + BIT_LINE * noWeakLine
              + act0 * (BIT_TOMB_ACTIVE + BIT_SEC * FLAG(info, BIT_SEC)
                      + noTone0 * (BIT_SHALLOW * FLAG(info, BIT_SHALLOW) + BIT_STEEP * FLAG(info, BIT_STEEP)));
    // Live corners (BLEND > 0): pack provenance in guaranteed-unused bit slots
    vec4 liveNoSlope = (1.0 - isDead) * (1.0 - haveShallowLine) * (1.0 - haveSteepLine) * (1.0 - isThin);
    vec4 live45 = liveNoSlope * line;
    vec4 livePlain = liveNoSlope * (1.0 - line);
    vec4 livePure21 = (1.0 - isDead) * (1.0 - isThin) * line * abs(haveShallowLine - haveSteepLine) * vec4(equal(slope, vec4(0.0)));
    vec4 secFlipped = abs(sec - FLAG(info, BIT_SEC));
    vec4 prov = live45 * (BIT_TOMB_ACTIVE * secFlipped + BIT_BLOCKED * blockedBit)
              + livePlain * (BIT_TOMB_ACTIVE * FLAG(info, BIT_LINE))
              + livePure21 * (BIT_ARC21 * blockedBit);
    res = mix(res + prov, tomb, isDead);
  }
  FRAG_OUT = res / 255.0;
}

#endif
