@include "header_short.inc"
@include "license.inc"

// Resolve pass of xbrz-crisp (@BACKEND_LABEL@): once per input pixel, between pass 0 and pass 1
@STAGE_RESOLVE@

@include "color.inc"
@include "bits.inc"
@include "geom_d4.inc"

// the first pass's decisions for the four corners of the pixel at (x, y) from E
#ifndef INFO_RAW
#define INFO_RAW(x, y) INFO(coord + vec2(x, y) * INFO_STEP)
#endif
#define INFO_AT(x, y) floor(INFO_RAW(x, y) * 255.0 + 0.5)

@RESOLVE_GLOBALS@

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

@include "hold28.inc"
@include "resolve_steps14.inc"
@include "resolve_junc20.inc"
@include "resolve_outer.inc"
@include "resolve_post.inc"

@include "resolve_blocked.inc"

void main()
{
@RESOLVE_COORDS@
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

