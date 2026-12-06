void evalBlockedAndTone(inout vec4 info, inout vec4 blendResult,
                        out vec4 weak, out vec4 haveShallowLine, out vec4 haveSteepLine)
{
  weak = vec4(equal(blendResult, vec4(3.0)));
  if (max(max(info.x, info.y), max(info.z, info.w)) >= 128.0 || dot(weak, vec4(1.0)) > 0.0)
  {
    vec4 blocked = floor(info / 128.0);
    info = mod(info, 128.0);
    ensureDiagInfo();
    vec4 aA = p0ActiveCut(gIC);
    vec4 aB = p0ActiveCut(gIG);
    vec4 aC = p0ActiveCut(gII);
    vec4 aD = p0ActiveCut(gIA);

    // ---- 2. Diagonal limit: a blocked corner is cut only where it continues a cut ----
    vec4 chain = vec4(max(aA.x, aB.x), max(aC.y, aD.y), max(aA.z, aB.z), max(aC.w, aD.w));
//#crisp{
    if (XBRZ_MINC > 0.0)
    {
      // A blocked 45-deg cut must not chain off a diagonal neighbor's 2:1 cut whose short edge
      // faces the shared cardinal neighbor when that diagonal neighbor belongs to the shared
      // cardinal's region (< 45) rather than E's region (>= 60).
      vec4 b45 = blocked * p0IsLine45(info);
      vec4 oppCut = p0CutNoWeak(vec4(gIA.z, gIC.w, gII.x, gIG.y));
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
//#crisp}
    vec4 lineB = blocked * FLAG(info, BIT_LINE) * vec4(greaterThan(blendResult, vec4(0.0))) * (1.0 - chain);
    vec4 meet = vec4(0.0);
    if (dot(lineB, vec4(1.0)) > 0.0)
    {
      ensureE();
      ensureCardInfo();
      vec4 sec2 = FLAG(info, BIT_SEC);
      vec4 nO = vec4(mix(gID.z, gIB.z, sec2.x), mix(gIB.w, gIF.w, sec2.y), mix(gIF.x, gIH.x, sec2.z), mix(gIH.y, gID.y, sec2.w));
      ensureDiagPix();
      vec3 dX = sec2.x > 0.5 ? gCC : gCG, dY = sec2.y > 0.5 ? gCI : gCA;
      vec3 dZ = sec2.z > 0.5 ? gCG : gCC, dW = sec2.w > 0.5 ? gCA : gCI;
      vec4 sameE = vec4(float(withinEqY255(gCE, dX, 20.0)), float(withinEqY255(gCE, dY, 20.0)),
                        float(withinEqY255(gCE, dZ, 20.0)), float(withinEqY255(gCE, dW, 20.0)));
      meet = p0ActiveCut(nO) * FLAG(nO, BIT_LINE)
           * max(1.0 - abs(FLAG(nO, BIT_SEC) - sec2), abs(FLAG(nO, BIT_SEC) - sec2) * sameE)
           * FLAG(info, BIT_LINE);
//#crisp{
      if (XBRZ_MINC > 0.0)
      {
        // A blocked line corner whose 2:1 partner (iB.z/iD.z) draws a steep/shallow 2:1 line
        // along E's own color (E ~ C for steep x, E ~ G for shallow x) continues that 2:1 edge,
        // unless E is a flat 2D background corner bridging two unrelated foreground colors.
        vec4 sEC2 = vec4(float(withinEqY255(gCE, gCC, 20.0)), float(withinEqY255(gCE, gCI, 20.0)),
                         float(withinEqY255(gCE, gCG, 20.0)), float(withinEqY255(gCE, gCA, 20.0)));
        vec4 sEG2 = sEC2.zwxy;
        vec4 wSt2 = vec4(gIB.z, gIF.w, gIH.x, gID.y);
        vec4 wSh2 = vec4(gID.z, gIB.w, gIF.x, gIH.y);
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
          float dLB2 = gCB.x - gCE.x, dLD2 = gCD.x - gCE.x;
          float dLF2 = gCF.x - gCE.x, dLH2 = gCH.x - gCE.x;
          vec4 samePol2 = vec4(greaterThanEqual(vec4(dLB2 * dLD2, dLB2 * dLF2, dLF2 * dLH2, dLH2 * dLD2), vec4(0.0)));
          meet = max(meet, m21 * max((1.0 - flatOpp2) * samePol2, samePair2));
        }
      }
//#crisp}
    }
//#crisp{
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
//#crisp}
    blendResult *= max(1.0 - blocked, max(chain, meet));

    // ---- 1. Minimum contrast: a weak corner is cut only inside a cut diagonal (or paired with a strong same-slope 2:1 opposite corner) ----
    vec4 wKeep1 = vec4(min(aA.x, aB.x), min(aC.y, aD.y), min(aA.z, aB.z), min(aC.w, aD.w));
//#crisp{
    if (XBRZ_MINC > 0.0 && dot(weak, vec4(1.0)) > 0.5)
    {
      vec4 st1 = FLAG(info, BIT_STEEP), sh1 = FLAG(info, BIT_SHALLOW), ln1 = FLAG(info, BIT_LINE);
      vec4 is21_1 = ln1 * abs(st1 - sh1);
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
//#crisp}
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
