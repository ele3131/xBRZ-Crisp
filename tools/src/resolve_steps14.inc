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
  if (withinY255(X, Y, XBRZ_STRAIGHT_LONG)) return vec2(0.0);
  vec2 rr = stepRun(X, Y, s, a, b, tryRy, rySkipFirst);
  if (withinY255(X, Y, XBRZ_STRAIGHT)) rr *= vec2(greaterThanEqual(rr, vec2(3.0)));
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
      vec3 vPix = gHaveCardC ? (k == 0 ? gCB : (k == 1 ? gCF : (k == 2 ? gCH : gCD))) : at(v);
      vec3 hPix = gHaveCardC ? (k == 0 ? gCD : (k == 1 ? gCB : (k == 2 ? gCF : gCH))) : at(h);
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
          vec2 r3 = vec2(0.0);
          if (max(r2.x, r2.y * xs) >= 3.0)
          {
            vec3 vhPix = gHaveDiagC ? (k == 0 ? gCA : (k == 1 ? gCC : (k == 2 ? gCI : gCG))) : at(v + h);
            r3 = evalStep14(vPix, vhPix, v, h, v, true, false);
          }
          thinS = thinEnd(r2, r3, true, xs);
          if (thinS > 0.0)
          {
            vec3 vhPix = gHaveDiagC ? (k == 0 ? gCA : (k == 1 ? gCC : (k == 2 ? gCI : gCG))) : at(v + h);
            if (blockedByQ3(v, h, v, true, vPix, vhPix, v2Pix)) thinS = 0.0;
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
          vec2 r5 = vec2(0.0);
          if (max(r4.x, r4.y * xh) >= 3.0)
          {
            vec3 vhPix = gHaveDiagC ? (k == 0 ? gCA : (k == 1 ? gCC : (k == 2 ? gCI : gCG))) : at(h + v);
            r5 = evalStep14(hPix, vhPix, h, v, h, true, false);
          }
          thinSh = thinEnd(r4, r5, false, xh);
          if (thinSh > 0.0)
          {
            vec3 vhPix = gHaveDiagC ? (k == 0 ? gCA : (k == 1 ? gCC : (k == 2 ? gCI : gCG))) : at(h + v);
            if (blockedByQ3(h, h, v, false, hPix, h2Pix, vhPix)) thinSh = 0.0;
          }
        }
      }
      if (thinS > 0.0 && thinSh > 0.0) { thinS = 0.0; thinSh = 0.0; }
      thinN += m * (thinS + thinSh);
      thinSteep += m * (thinS > 0.0 ? 1.0 : 0.0);
    }
  }
}
