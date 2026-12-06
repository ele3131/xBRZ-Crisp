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
    vec4 ok = vec4(lessThan(ok1_29, vec4(BIT_BLOCKED))) * p0CutNoWeak(ok1_29) + vec4(lessThan(ok2_29, vec4(BIT_BLOCKED))) * p0CutNoWeak(ok2_29);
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
