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
