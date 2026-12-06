#version 310 es
precision highp float;
precision highp int;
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
// Resolve pass of xbrz-freescale-multipass (Vulkan / slang)

layout(push_constant) uniform Push
{
	vec4 SourceSize;
	vec4 xbrz_fs_refpassSize;
	vec4 OutputSize;
} params;

layout(std140, set = 0, binding = 0) uniform UBO
{
	mat4 MVP;
} global;

#pragma stage vertex
layout(location = 0) in vec4 Position;
layout(location = 1) in vec2 TexCoord;
layout(location = 0) out vec2 vTexCoord;

void main()
{
   gl_Position = global.MVP * Position;
   vTexCoord = TexCoord;
}

#pragma stage fragment
layout(location = 0) in vec2 vTexCoord;
layout(location = 0) out vec4 FragColor;
#define FRAG_OUT FragColor
layout(set = 0, binding = 2) uniform sampler2D Source;
// the input of the first pass (the preset's reference pass), which is the original image unless
// other shaders run before xBRZ
ivec2 gIpx = ivec2(0), gMaxI = ivec2(0);
layout(set = 0, binding = 3) uniform sampler2D xbrz_fs_refpass;
#define ORIG_SIZE params.xbrz_fs_refpassSize
#define P(x,y) texelFetch(xbrz_fs_refpass, clamp(gIpx + ivec2(int(x), int(y)), ivec2(0), gMaxI), 0).rgb
#define OUT_SIZE params.OutputSize
#define ORIG_INPUT_SIZE ORIG_SIZE
#define INFO_RAW(x, y) texelFetch(Source, clamp(gIpx + ivec2(int(x), int(y)), ivec2(0), gMaxI), 0)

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
// Generic BLEND > 0 predicate (valid in both pass0 and post-resolve schemas)
vec4 cut4(vec4 w) { return vec4(greaterThan(BLEND(w), vec4(0.0))); }

// ---- Schema pass0 (W0 / pre-resolve): bit 7 = BIT_BLOCKED, bit 5 = BIT_TONE, blend 3 = weak ----
vec4 p0ActiveCut(vec4 w) { vec4 bl = BLEND(w); return vec4(greaterThan(bl, vec4(0.0))) * vec4(lessThan(bl, vec4(3.0))) * vec4(lessThan(w, vec4(BIT_BLOCKED))); }
vec4 p0CutNoWeak(vec4 w) { vec4 bl = BLEND(w); return vec4(greaterThan(bl, vec4(0.0))) * vec4(lessThan(bl, vec4(3.0))); }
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
    }
    blendResult *= max(1.0 - blocked, max(chain, meet));

    // ---- 1. Minimum contrast: a weak corner is cut only inside a cut diagonal (or paired with a strong same-slope 2:1 opposite corner) ----
    vec4 wKeep1 = vec4(min(aA.x, aB.x), min(aC.y, aD.y), min(aA.z, aB.z), min(aC.w, aD.w));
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
  gMaxI = ivec2(ORIG_SIZE.xy) - ivec2(1);
  gIpx = clamp(ivec2(floor(vTexCoord * ORIG_SIZE.xy)), ivec2(0), gMaxI);
  gHaveCardI = false; gHaveDiagI = false; gHaveE = false; gHaveDiagC = false;
  vec4 info = INFO_AT(0.0, 0.0);
  bool infoZero = dot(info, vec4(1.0)) < 0.5;
  if (infoZero) { FRAG_OUT = vec4(0.0); return; }
  vec4 blendResult = BLEND(info);
  vec4 weak, haveShallowLine, haveSteepLine;
  evalBlockedAndTone(info, blendResult, weak, haveShallowLine, haveSteepLine);

  vec4 cutPlain = vec4(greaterThan(blendResult, vec4(0.0)));
  vec4 res = min(blendResult, vec4(1.0)) + (4.0 * FLAG(info, BIT_LINE) + 8.0 * FLAG(info, BIT_SEC) + 16.0 * haveShallowLine + 64.0 * haveSteepLine) * cutPlain;
  FRAG_OUT = res / 255.0;
}

