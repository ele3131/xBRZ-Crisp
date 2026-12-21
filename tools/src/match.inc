@include "header_short.inc"
@include "license.inc"

// Matching pass of xbrz-crisp (@BACKEND_LABEL@): once per input pixel, between resolve and pass 1 (rules 26, 28, 38-45, 48, 49)
@STAGE_MATCH@

@include "bits.inc"
#define INFO_AT(x, y) stripResolveRaw(INFO_FETCH(x, y))
@include "geom_d4.inc"
@include "color.inc"
@include "match_geom.inc"
@include "hold28.inc"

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

@include "match_strokes.inc"
@include "match_junctions.inc"
@include "match_r26.inc"
@include "match_r28.inc"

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
@MATCH_COORDS@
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
