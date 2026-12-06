// ============================================================================================
// 9. Line shapes
// ============================================================================================
// the extra distance for the shallow and steep line tests with the crisp rules on (a line passes with
// it or with xBRZ's): hue weighs 1.2x more than lightness, scaled so that as many neighbour pairs pass
// the thresholds (inputs are linear YCbCr)
float DistShapeSq(vec3 a, vec3 b)
{
  vec3 d = vec3(0.937, 1.125, 1.125) * (a - b);
  return dot(d, d);
}

// a line xBRZ finds that the hue-weighted test does not is kept too, except where it would bring
// back a corner blocked by the diagonal limit (rule 2), or where the line's color runs on along a
// 45-degree diagonal in the same color while the line test pairs it with a different one (alt45)
bool plainLineSq(float abSq, float cdSq, float st2, float pairDSq, bool alt45)
{
  return st2 * abSq <= cdSq && pairDSq <= diagSq && !alt45;
}

// a shallow or steep line found only because hue weighs more (DistShape) between two different
// colors is flagged +32, so the resolve pass can drop it where it runs into the neighbour's line
float toneLineSq(float abSq, float cdSq, float st2)
{
  return float(abSq >= tolSq && st2 * abSq > cdSq);
}

// a line found only because hue weighs more (+32) is dropped where the pixel at its far end is closer
// to E than to the line's color: that pixel belongs to E's side, so the line would cut into E's run.
// It is also dropped where its two colors clearly differ (more than XBRZ_FAR_TONE) and the line's color runs on
// along a 45-degree diagonal in the same color (alt45, as for plainLine): the line would bend that
// diagonal toward another stroke (the tip of Goku's nose in Buu's Fury)
bool farToneSq(vec3 b, float abSq, float tone, vec3 E, bool alt45)
{
  return !(tone > 0.5 && (distSqY(E, b) < abSq || (alt45 && abSq > SQ255(XBRZ_FAR_TONE))));
}

// the shallow (x) and steep (y) line tests of a corner, a line along a-b against one along c-d, as
// the flags they add (+16 and +64, and +32 for a line found only because hue weighs more): xBRZ's own
// test (STEEP_E * d(a, b) <= d(c, d)) without the crisp rules, the hue-weighted one with them
vec2 lineTests(vec3 a, vec3 b, vec3 c, vec3 d, vec3 E, float pairDSq, bool alt45s, bool alt45t)
{
  float abSq = distSqY(a, b), cdSq = distSqY(c, d), st2 = STEEP_E * STEEP_E;
  if (!CRISP_RULES)
    return vec2(st2 * abSq <= cdSq ? 16.0 : 0.0, st2 * cdSq <= abSq ? 64.0 : 0.0);
  float sabSq = DistShapeSq(a, b), scdSq = DistShapeSq(c, d);
  float toneSh = toneLineSq(abSq, cdSq, st2), toneSt = toneLineSq(cdSq, abSq, st2);
  float shallow = (((st2 * sabSq <= scdSq) && farToneSq(b, abSq, toneSh, E, alt45s)) || plainLineSq(abSq, cdSq, st2, pairDSq, alt45s)) ? 16.0 + 32.0 * toneSh : 0.0;
  float steep = (((st2 * scdSq <= sabSq) && farToneSq(d, cdSq, toneSt, E, alt45t)) || plainLineSq(cdSq, abSq, st2, pairDSq, alt45t)) ? 64.0 + 32.0 * toneSt : 0.0;
  return vec2(shallow, steep);
}

// Lazy corner line tests: evaluates shape + tone and only fetches alt45 texels when needed.
vec2 lineTestsLazy(vec3 a, vec3 b, vec3 c, vec3 d, vec3 E, float pairDSq,
                   bool needSh, bool needSt, vec2 coord, vec2 altSOff, vec2 altTOff)
{
  float abSq = distSqY(a, b), cdSq = distSqY(c, d), st2 = STEEP_E * STEEP_E;
  if (!CRISP_RULES)
    return vec2(st2 * abSq <= cdSq ? 16.0 : 0.0, st2 * cdSq <= abSq ? 64.0 : 0.0);
  float sabSq = DistShapeSq(a, b), scdSq = DistShapeSq(c, d);
  float shallow = 0.0;
  if (needSh)
  {
    float toneSh = toneLineSq(abSq, cdSq, st2);
    bool shH0 = (st2 * sabSq <= scdSq) && !(toneSh > 0.5 && distSqY(E, b) < abSq);
    bool shH1 = toneSh > 0.5 && abSq > SQ255(XBRZ_FAR_TONE);
    bool shPlain = st2 * abSq <= cdSq && pairDSq <= diagSq;
    bool shOk = shH0 && !shH1;
    if (!shOk && (shH0 || shPlain))
      shOk = eq(b, c) || !eq(PY(altSOff.x, altSOff.y), c);
    shallow = shOk ? 16.0 + 32.0 * toneSh : 0.0;
  }
  float steep = 0.0;
  if (needSt)
  {
    float toneSt = toneLineSq(cdSq, abSq, st2);
    bool stH0 = (st2 * scdSq <= sabSq) && !(toneSt > 0.5 && distSqY(E, d) < cdSq);
    bool stH1 = toneSt > 0.5 && cdSq > SQ255(XBRZ_FAR_TONE);
    bool stPlain = st2 * cdSq <= abSq && pairDSq <= diagSq;
    bool stOk = stH0 && !stH1;
    if (!stOk && (stH0 || stPlain))
      stOk = eq(d, a) || !eq(PY(altTOff.x, altTOff.y), a);
    steep = stOk ? 64.0 + 32.0 * toneSt : 0.0;
  }
  return vec2(shallow, steep);
}

// ============================================================================================
// 30. Diagonal bands
// ============================================================================================
float bandSide(vec2 coord, vec2 o, vec2 t, vec3 e, vec3 cp, vec3 cpq,
               vec3 cPt, vec3 cMt, vec3 c2p, vec3 c2q, vec3 cOpp, bool fetchOpp, vec2 oppOff,
               vec3 cPpt, vec3 cQmt, bool fetchQmt, vec2 qmtOff)
{
  if (eq(cp, cpq))
  {
    bool a = eq(e, cPt), b = eq(e, cMt);
    if (!a && !b) return 0.0;
    vec3 opp = fetchOpp ? at5x5(coord, oppOff) : cOpp;
    float dSq = distSqY(opp, cp);
    if (dSq <= distSqY(opp, e) || dSq < SQ255(XBRZ_BAND_FAR)) return 0.0;
    if (dSq >= SQ255(XBRZ_BAND_FAR2) || (a && b)) return 1.0;
    return (a ? eq(e, at5x5(coord, o + 2.0 * t)) : eq(e, at5x5(coord, o - 2.0 * t))) ? 1.0 : 0.0;
  }
  float dAESq = distSqY(cpq, e);
  if (dAESq <= distSqY(cpq, cp) || dAESq < SQ255(XBRZ_BAND_FAR)) return 0.0;
  if (!eq(cpq, c2p) && !eq(cpq, c2q)) return 0.0;
  if (!eq(e, cPt) && !eq(e, cMt)) return 0.0;
  if (dAESq >= SQ255(XBRZ_BAND_FAR2)) return 1.0;
  return (eq(cp, cPpt) || eq(cp, (fetchQmt ? at5x5(coord, qmtOff) : cQmt))) ? 1.0 : 0.0;
}

vec4 diagonalBands(vec4 xbrz, vec4 mask, vec2 coord, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I)
{
  vec4 band = vec4(0.0);
  vec4 cut = vec4(greaterThan(BLEND(xbrz), vec4(0.0))) * mask;
  if (XBRZ_MINC <= 0.0 || dot(cut, vec4(1.0)) <= 0.0)
    return band;
  for (int k = 0; k < 4; k++)
  {
    vec4 m = vec4(float(k == 0), float(k == 1), float(k == 2), float(k == 3));
    if (dot(cut, m) < 0.5) continue;
    vec2 v = vec2(0.0, k < 2 ? -1.0 : 1.0), h = vec2(k == 1 || k == 2 ? 1.0 : -1.0, 0.0);
    vec3 cV = k < 2 ? B : H, cH = k == 1 || k == 2 ? F : D;
    vec3 cVH = k == 0 ? A : (k == 1 ? C : (k == 2 ? I : G));
    bool vh = eq(cV, cH);
    if (!vh && !eq(E, cVH)) continue;
    ensureRing5x5(coord);
    vec3 cVmH  = k == 0 ? C : (k == 1 ? A : (k == 2 ? G : I));
    vec3 cHmV  = k == 0 ? G : (k == 1 ? I : (k == 2 ? C : A));
    vec3 cOpp  = k == 0 ? I : (k == 1 ? G : (k == 2 ? A : C));
    vec3 cMV   = k < 2 ? H : B;
    vec3 cMH   = k == 1 || k == 2 ? D : F;
    vec3 c2V   = k < 2 ? N_p0_m2 : N_p0_p2;
    vec3 c2H   = k == 1 || k == 2 ? N_p2_p0 : N_m2_p0;
    vec3 c2VmH = k == 0 ? N_p1_m2 : (k == 1 ? N_m1_m2 : (k == 2 ? N_m1_p2 : N_p1_p2));
    vec3 c2HmV = k == 0 ? N_m2_p1 : (k == 1 ? N_p2_p1 : (k == 2 ? N_p2_m1 : N_m2_m1));
    vec3 c2VpH = k == 0 ? N_m1_m2 : (k == 1 ? N_p1_m2 : (k == 2 ? N_p1_p2 : N_m1_p2));
    vec3 c2HpV = k == 0 ? N_m2_m1 : (k == 1 ? N_p2_m1 : (k == 2 ? N_p2_p1 : N_m2_p1));
    vec2 far2  = 2.0 * (v + h);
    float f = 0.0;
    if (vh)
    {
      f = bandSide(coord, vec2(0.0), v - h, E, cV, cVH,
                   cVmH, cHmV, c2V, c2H, cOpp, false, vec2(0.0), c2VmH, c2HmV, false, vec2(0.0));
      if (f < 0.5)
        f = bandSide(coord, v + h, h - v, cVH, cH, E,
                     c2H, c2V, cHmV, cVmH, cOpp, true, far2, c2HmV, c2VmH, false, vec2(0.0));
    }
    else
    {
      f = bandSide(coord, v, -v - h, cV, E, cH,
                   cMH, c2VpH, cMV, c2HpV, c2VmH, false, vec2(0.0), cOpp, cOpp, true, far2);
      if (f < 0.5)
        f = bandSide(coord, h, v + h, cH, cVH, cV,
                     c2HpV, cMV, c2VpH, cMH, c2HmV, false, vec2(0.0), cOpp, cOpp, true, far2);
    }
    band += m * f;
  }
  return band;
}

// 30b. Outline around a strong shape
#define XBRZ_RING 64.0
float ringBand(vec3 Pc, vec3 Q, vec3 X, vec3 E)
{
  if (!alike(Pc, Q)) return 0.0;
  return float(!withinY255(Pc, X, XBRZ_RING) && !withinY255(Q, X, XBRZ_RING) && !withinY255(E, X, XBRZ_RING)
               && max(Pc.x, Q.x) < min(E.x, X.x));
}
float ringOutBand(vec3 E, vec3 K1, vec3 K2, vec3 X, vec3 N1, vec3 N2)
{
  if (!alike(E, K1) || !alike(E, K2)) return 0.0;
  float lE = E.x;
  return float(!withinY255(E, X, XBRZ_RING) && !withinY255(N1, X, XBRZ_RING) && !withinY255(N2, X, XBRZ_RING) && lE < X.x && lE < N1.x && lE < N2.x);
}
