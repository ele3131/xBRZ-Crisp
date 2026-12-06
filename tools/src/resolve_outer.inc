bool evalOuterRules(vec4 line, vec4 dE1Sq, vec4 dLOSq, vec4 sECard,
                    vec4 cB, vec4 cD, vec4 cF, vec4 cH, vec4 oSh17, vec4 oSt17,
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
    vec4 o17 = mix(oSt17, oSh17, sh);
    hit17 = on17 * p0DrawsLine(o17)
          * mix(FLAG(o17, BIT_STEEP), FLAG(o17, BIT_SHALLOW), sh) * vec4(equal(FLAG(o17, BIT_SEC), sh));
  }
  float sqB = squareOf(gIB), sqD = squareOf(gID), sqF = squareOf(gIF), sqH = squareOf(gIH);
  vec4 sq19 = vec4(sec.x > 0.5 ? sqB : sqD, sec.y > 0.5 ? sqF : sqB, sec.z > 0.5 ? sqH : sqF, sec.w > 0.5 ? sqD : sqH);
  bool needRing = any(greaterThan(
    cutInit * (vec4(greaterThanEqual(dLOSq, vec4(SQ255(24.0)))) + sq19) + hit17, vec4(0.0)));
  if (!needRing) return false;

  ensureDiagCut();
  ensureDiagPix();
  vec4 dE1_raw = sqrt(dE1Sq);
  vec4 dLO_raw = sqrt(dLOSq);
  dE4 = dE1_raw * 255.0;
  cand20 = dLO_raw * 255.0;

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
  if (!needOuter)
  {
    vec4 c21Pre = cutInit * vec4(greaterThan(cand20, vec4(XBRZ_LINE_SIDE)));
    if (any(greaterThan(c21Pre, vec4(0.0))))
    {
      if ((c21Pre.x > 0.0 && line21Seed(sec.x > 0.5 ? gCB : gCD, gCA, sec.x > 0.5 ? gCC : gCG))
       || (c21Pre.y > 0.0 && line21Seed(sec.y > 0.5 ? gCF : gCB, gCC, sec.y > 0.5 ? gCI : gCA))
       || (c21Pre.z > 0.0 && line21Seed(sec.z > 0.5 ? gCH : gCF, gCI, sec.z > 0.5 ? gCG : gCC))
       || (c21Pre.w > 0.0 && line21Seed(sec.w > 0.5 ? gCD : gCH, gCG, sec.w > 0.5 ? gCA : gCI)))
        needOuter = true;
    }
  }
  if (!needOuter) return true;

  vec3 luu = toYCbCr(P(-1., -2.)), uu = toYCbCr(P(0., -2.)), ruu = toYCbCr(P(1., -2.));
  vec3 llu = toYCbCr(P(-2., -1.)), ll = toYCbCr(P(-2., 0.)), lld = toYCbCr(P(-2., 1.));
  vec3 rru = toYCbCr(P( 2., -1.)), rr = toYCbCr(P( 2., 0.)), rrd = toYCbCr(P( 2., 1.));
  vec3 ldd = toYCbCr(P(-1.,  2.)), dd = toYCbCr(P( 0., 2.)), rdd = toYCbCr(P( 1., 2.));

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
    vec4 dLE = dE1_raw.yxzw;
    vec4 dOE = dE1_raw.xzwy;
    vec4 notRamp17 = vec4(greaterThan(dLE + dOE, XBRZ_LONE_RAMP * dLO_raw));
    if (any(greaterThan(oDraw * (1.0 - notRamp17), vec4(0.0))))
    {
      // Also block when the line's paint pixel is non-black (>= 0.18), 8-neighbor isolated (>= XBRZ_ISO),
      // >= 50 from E alongside the other neighbor, and E fails the unified geometric AA-ramp test.
      vec4 a2 = dE1Sq.yxzw, b2 = dE1Sq.xzwy;
      vec4 offRamp17 = 1.0 - geomRamp4(a2, b2, dLOSq, 0.35, 20.0);
      vec4 iso17 = vec4(
        sec.x > 0.5 ? isoSqOf5(gCB, min(dE1Sq.x, min(dLOSq.x, dLOSq.y)), luu, uu, ruu, gCA, gCC)
                    : isoSqOf5(gCD, min(dE1Sq.y, min(dLOSq.x, dLOSq.w)), llu, gCA, ll, lld, gCG),
        sec.y > 0.5 ? isoSqOf5(gCF, min(dE1Sq.z, min(dLOSq.y, dLOSq.z)), gCC, rru, rr, gCI, rrd)
                    : isoSqOf5(gCB, min(dE1Sq.x, min(dLOSq.x, dLOSq.y)), luu, uu, ruu, gCA, gCC),
        sec.z > 0.5 ? isoSqOf5(gCH, min(dE1Sq.w, min(dLOSq.z, dLOSq.w)), gCG, gCI, ldd, dd, rdd)
                    : isoSqOf5(gCF, min(dE1Sq.z, min(dLOSq.y, dLOSq.z)), gCC, rru, rr, gCI, rrd),
        sec.w > 0.5 ? isoSqOf5(gCD, min(dE1Sq.y, min(dLOSq.x, dLOSq.w)), llu, gCA, ll, lld, gCG)
                    : isoSqOf5(gCH, min(dE1Sq.w, min(dLOSq.z, dLOSq.w)), gCG, gCI, ldd, dd, rdd));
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
      float isoB = 0.0, isoD = 0.0, isoF = 0.0, isoH = 0.0;
      if (need19.x + need19.y > 0.0) isoB = isoSqOf5(gCB, min(dE1Sq.x, min(dLOSq.x, dLOSq.y)), luu, uu, ruu, gCA, gCC);
      if (need19.x + need19.w > 0.0) isoD = isoSqOf5(gCD, min(dE1Sq.y, min(dLOSq.x, dLOSq.w)), llu, gCA, ll, lld, gCG);
      if (need19.y + need19.z > 0.0) isoF = isoSqOf5(gCF, min(dE1Sq.z, min(dLOSq.y, dLOSq.z)), gCC, rru, rr, gCI, rrd);
      if (need19.z + need19.w > 0.0) isoH = isoSqOf5(gCH, min(dE1Sq.w, min(dLOSq.z, dLOSq.w)), gCG, gCI, ldd, dd, rdd);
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
          vec4 run21St = stPaint20 * p0DrawsLine(vec4(gIB.z, gIF.w, gIH.x, gID.y)) * (1.0 - orthoBlock);
          vec4 run21Sh = shPaint20 * p0DrawsLine(vec4(gID.z, gIB.w, gIF.x, gIH.y)) * (1.0 - orthoBlock);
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
            vec4 acA = p0ActiveCut(gIA), acC = p0ActiveCut(gIC), acG = p0ActiveCut(gIG), acI = p0ActiveCut(gII);
            vec4 tipH = vec4(sNbB.x * cB.z * acA.w, sNbA.y * cB.w * acC.z, sNbB.z * cH.x * acI.y, sNbA.w * cH.y * acG.x);
            vec4 tipV = vec4(sNbA.x * cD.z * acA.y, sNbB.y * cF.w * acC.x, sNbA.z * cF.x * acI.w, sNbB.w * cD.y * acG.z);
            on20 *= 1.0 - mix(tipV, tipH, vec4(1.0 - sec.x, sec.y, 1.0 - sec.z, sec.w));
            vec4 half20 = max(mix(vec4(cD.z, cB.w, cF.x, cH.y), vec4(cB.z, cF.w, cH.x, cD.y), sec),
                              max(p0DrawsLine(vec4(gID.z, gIB.w, gIF.x, gIH.y)), p0DrawsLine(vec4(gIB.z, gIF.w, gIH.x, gID.y))));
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
            vec4 m2 = (fetch20.y * gCutA.y * (1.0 - gCutI.y) + fetch20.w * gCutA.w * (1.0 - gCutI.w) > 0.0) ? p0CutNoWeak(INFO_AT(-2.0, -2.0)) : vec4(0.0);
            vec4 p2 = (fetch20.y * gCutI.y * (1.0 - gCutA.y) + fetch20.w * gCutI.w * (1.0 - gCutA.w) > 0.0) ? p0CutNoWeak(INFO_AT( 2.0,  2.0)) : vec4(0.0);
            vec4 u2 = (fetch20.x * gCutC.x * (1.0 - gCutG.x) + fetch20.z * gCutC.z * (1.0 - gCutG.z) > 0.0) ? p0CutNoWeak(INFO_AT( 2.0, -2.0)) : vec4(0.0);
            vec4 d2 = (fetch20.x * gCutG.x * (1.0 - gCutC.x) + fetch20.z * gCutG.z * (1.0 - gCutC.z) > 0.0) ? p0CutNoWeak(INFO_AT(-2.0,  2.0)) : vec4(0.0);
            vec4 runA = vec4(gCutC.x + gCutC.x * u2.x, gCutA.y + gCutA.y * m2.y, gCutC.z + gCutC.z * u2.z, gCutA.w + gCutA.w * m2.w);
            vec4 runB = vec4(gCutG.x + gCutG.x * d2.x, gCutI.y + gCutI.y * p2.y, gCutG.z + gCutG.z * d2.z, gCutI.w + gCutI.w * p2.w);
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
              vec4 frame20 = vec4(sNbA.y * sameF(gCB, rru) * sNbB.w * sameF(gCD, ldd) * gCutA.z * max(sameF(gCA, uu), sameF(gCA, ll)),
                                  sNbB.x * sameF(gCB, llu) * sNbA.z * sameF(gCF, rdd) * gCutC.w * max(sameF(gCC, uu), sameF(gCC, rr)),
                                  sNbB.y * sameF(gCF, ruu) * sNbA.w * sameF(gCH, lld) * gCutI.x * max(sameF(gCI, rr), sameF(gCI, dd)),
                                  sNbA.x * sameF(gCD, luu) * sNbB.z * sameF(gCH, rrd) * gCutG.y * max(sameF(gCG, ll), sameF(gCG, dd)))
                           * (1.0 - sDgE);
              on20 *= 1.0 - frame20;
              if (any(greaterThan(on20, vec4(0.0))))
              {
                float aaV = aa20(gCB, gCH, uu, dd, dE1_raw.x, dE1_raw.w);
                float aaH = aa20(gCD, gCF, ll, rr, dE1_raw.y, dE1_raw.z);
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
    if (cand21.x > 0.0 && !line21Seed(sec.x > 0.5 ? gCB : gCD, gCA, sec.x > 0.5 ? gCC : gCG)) cand21.x = 0.0;
    if (cand21.y > 0.0 && !line21Seed(sec.y > 0.5 ? gCF : gCB, gCC, sec.y > 0.5 ? gCI : gCA)) cand21.y = 0.0;
    if (cand21.z > 0.0 && !line21Seed(sec.z > 0.5 ? gCH : gCF, gCI, sec.z > 0.5 ? gCG : gCC)) cand21.z = 0.0;
    if (cand21.w > 0.0 && !line21Seed(sec.w > 0.5 ? gCD : gCH, gCG, sec.w > 0.5 ? gCA : gCI)) cand21.w = 0.0;
    if (any(greaterThan(cand21, vec4(0.0))))
    {
      vec4 line21 = vec4(0.0), on21 = vec4(0.0);
      vec4 partSh = vec4(max(cD.z, gCutC.z), max(cF.w, gCutA.w), max(cF.x, gCutG.x), max(cD.y, gCutI.y));
      vec4 partSt = vec4(max(cB.z, gCutG.z), max(cB.w, gCutI.w), max(cH.x, gCutC.x), max(cH.y, gCutA.y));
      vec4 shOn = line * vec4(haveShallowLine.x, haveSteepLine.y, haveShallowLine.z, haveSteepLine.w);
      vec4 stOn = line * vec4(haveSteepLine.x, haveShallowLine.y, haveSteepLine.z, haveShallowLine.w);
      vec4 part21 = max(partSh * (1.0 - stOn * (1.0 - shOn)), partSt * (1.0 - shOn * (1.0 - stOn)));
      vec4 run21 = max(part21, vec4(max(gCutC.x, gCutG.x), max(gCutA.y, gCutI.y), max(gCutC.z, gCutG.z), max(gCutA.w, gCutI.w)));
      if (cand21.x > 0.0) { vec2 t = straight21(ROLES_0(sec.x), gCE, run21.x, dLOSq.x, sec.x > 0.5 ? dE1Sq.x : dE1Sq.y, sec.x > 0.5 ? dE1Sq.y : dE1Sq.x); line21.x = t.x; on21.x = t.y; }
      if (cand21.y > 0.0) { vec2 t = straight21(ROLES_1(sec.y), gCE, run21.y, dLOSq.y, sec.y > 0.5 ? dE1Sq.z : dE1Sq.x, sec.y > 0.5 ? dE1Sq.x : dE1Sq.z); line21.y = t.x; on21.y = t.y; }
      if (cand21.z > 0.0) { vec2 t = straight21(ROLES_2(sec.z), gCE, run21.z, dLOSq.z, sec.z > 0.5 ? dE1Sq.w : dE1Sq.z, sec.z > 0.5 ? dE1Sq.z : dE1Sq.w); line21.z = t.x; on21.z = t.y; }
      if (cand21.w > 0.0) { vec2 t = straight21(ROLES_3(sec.w), gCE, run21.w, dLOSq.w, sec.w > 0.5 ? dE1Sq.y : dE1Sq.w, sec.w > 0.5 ? dE1Sq.w : dE1Sq.y); line21.w = t.x; on21.w = t.y; }
      sec = abs(sec - on21);
      haveShallowLine *= 1.0 - on21;
      haveSteepLine *= 1.0 - on21;
      blendResult *= 1.0 - line21 * (1.0 - on21);
    }
  }
  return true;
}
