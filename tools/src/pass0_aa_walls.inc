// ============================================================================================
// 8. Line through an antialiasing pixel
// ============================================================================================
vec4 lineThroughAA(vec4 res, vec4 xbrz, vec4 contrast, vec3 B, vec3 D, vec3 F, vec3 H,
                   vec4 pairDist, float dEB, float dED, float dEF, float dEH)
{
  if (XBRZ_MINC <= 0.0)
    return res;
  vec4 bl = BLEND(res);
  vec4 cut = vec4(greaterThan(bl, vec4(0.0))) * vec4(lessThan(bl, vec4(3.0))) * FLAG(res, BIT_LINE) * vec4(lessThan(res, vec4(BIT_BLOCKED)));
  vec4 sq = vec4(lessThan(contrast, vec4(XBRZ_MINC))) * vec4(greaterThan(BLEND(xbrz), vec4(0.0))) * FLAG(xbrz, BIT_LINE)
          * vec4(notEqual(bl, vec4(1.0))) * vec4(notEqual(bl, vec4(2.0))) * vec4(lessThan(res, vec4(BIT_BLOCKED)));
  vec4 pair = sq * cut.zwxy;
  if (dot(pair, vec4(1.0)) <= 0.0)
    return res;
  vec4 sc = FLAG(xbrz, BIT_SEC);
  // Reuse precomputed cardinal distances (dEB..dEH) and diagonal pair distances (pairDist):
  // when st8 checks the first neighbor against C (or sh8 checks the second against C), it is non-trivial only when
  // that neighbor is Q != C, whose distances to C and E are already pairDist and dQE (0 sqrt calls).
  vec4 dE1 = vec4(dED, dEB, dEF, dEH);
  vec4 dE2 = vec4(dEB, dEF, dEH, dED);
  vec4 dPE = mix(dE1, dE2, sc);
  vec4 dQE = mix(dE2, dE1, sc);
  vec4 st8 = FLAG(xbrz, BIT_STEEP), sh8 = FLAG(xbrz, BIT_SHALLOW);
  vec4 thirdCond = vec4(greaterThanEqual(min(pairDist, dQE) * 255.0, vec4(XBRZ_MINC)))
                 * vec4(greaterThan(dPE + pairDist, XBRZ_AA_OFF * dQE))
                 * vec4(greaterThan(dPE + dQE, XBRZ_AA_OFF * pairDist));
  pair *= 1.0 - (st8 * sc + sh8 * (1.0 - sc)) * thirdCond;
  float bxz = 0.0;
  if (pair.x + pair.z > 0.0)
  {
    vec3 Cx = sc.x > 0.5 ? B : D, Cz = sc.z > 0.5 ? H : F;
    float dXZSq = distSqY(Cx, Cz);
    float s = dPE.x + dPE.z;
    bxz = float(s * s <= (XBRZ_AA_LINE * XBRZ_AA_LINE) * dXZSq && dXZSq >= SQ255(XBRZ_AA_EDGE));
  }
  float byw = 0.0;
  if (pair.y + pair.w > 0.0)
  {
    vec3 Cy = sc.y > 0.5 ? F : B, Cw = sc.w > 0.5 ? D : H;
    float dYWSq = distSqY(Cy, Cw);
    float s = dPE.y + dPE.w;
    byw = float(s * s <= (XBRZ_AA_LINE * XBRZ_AA_LINE) * dYWSq && dYWSq >= SQ255(XBRZ_AA_EDGE));
  }
  return mix(res, xbrz, pair * vec4(bxz, byw, bxz, byw));
}

// ============================================================================================
// 10. Pixel closed between outlines
// ============================================================================================
vec4 closedPixel(vec4 res, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I)
{
  vec4 line = min(FLAG(res, BIT_SHALLOW) + FLAG(res, BIT_STEEP), 1.0) * vec4(greaterThan(BLEND(res), vec4(0.0)));
  if (XBRZ_DIAG <= 0.0 || dot(line, vec4(1.0)) <= 0.0)
    return res;
  vec4 sc = FLAG(res, BIT_SEC);
  vec3 Px = sc.x > 0.5 ? B : D, Py = sc.y > 0.5 ? F : B, Pz = sc.z > 0.5 ? H : F, Pw = sc.w > 0.5 ? D : H;
  vec4 lQ = vec4(A.x, C.x, I.x, G.x);
  vec4 lP = vec4(Px.x, Py.x, Pz.x, Pw.x);
  vec4 dark = vec4(lessThan(lQ + XBRZ_BLACK_GAP, lP)) * vec4(lessThan(lQ + XBRZ_BLACK_GAP, vec4(E.x)))
            * vec4(lessThan(lQ, vec4(XBRZ_BLACK))) * vec4(greaterThan(lP - lQ, 0.22 * (vec4(E.x) - lQ)));
  vec4 closed = dark * line;
  if (dot(closed, vec4(1.0)) <= 0.0)
    return res;
  // dark already guarantees luma gap > 0.1 (25.5/255 > XBRZ_ALIKE = 20/255), so !alike(Q, P) and !alike(Q, E) always hold
  bool sx = sc.x > 0.5 ? (alike(A, C) && alike(A, D)) : (alike(A, G) && alike(A, B));
  bool sy = sc.y > 0.5 ? (alike(C, I) && alike(B, C)) : (alike(A, C) && alike(C, F));
  bool sz = sc.z > 0.5 ? (alike(G, I) && alike(F, I)) : (alike(C, I) && alike(H, I));
  bool sw = sc.w > 0.5 ? (alike(A, G) && alike(G, H)) : (alike(G, I) && alike(D, G));
  closed *= vec4(sx, sy, sz, sw);
  return res * (1.0 - closed);
}

// ============================================================================================
// 11. Lines in a larger window
// ============================================================================================
float onTone(vec3 X, vec3 a, vec3 b)
{
  float daSq = distSqY(X, a);
  return float(daSq < distSqY(X, b) && daSq <= SQ255(XBRZ_ALIKE));
}
#define RP(o) at5x5(coord, rot * (o))

// the pixel at offset o (components -1, 0 or 1) of the 3x3
vec3 at3x3(vec2 o, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I)
{
  if (o.y < -0.5)
    return o.x < -0.5 ? A : (o.x > 0.5 ? C : B);
  if (o.y > 0.5)
    return o.x < -0.5 ? G : (o.x > 0.5 ? I : H);
  return o.x < -0.5 ? D : (o.x > 0.5 ? F : E);
}

// one corner, in its own frame: Fa, Fb, O1, eStrong and pStrong are already evaluated from 3x3 registers
float stripeLine(vec2 coord, mat2 rot, vec3 E, vec3 Pc, float shape, vec3 Fa, vec3 Fb, vec3 O1, float eStrong, float pStrong)
{
  vec2 e3, e4, p1, p2, p3, p4, p5, o2, o3;
  if (shape < 0.5)
  {
    e3 = vec2(2., -2.); e4 = vec2(-2., 2.);
    p1 = vec2(2., -1.); p2 = vec2(-1., 2.); p3 = p1; p4 = vec2(3., -2.); p5 = vec2(-2., 3.);
    o2 = vec2(2., 0.); o3 = vec2(0., 2.);
  }
  else if (shape < 1.5)
  {
    e3 = vec2(2., -1.); e4 = vec2(-2., 1.);
    p1 = vec2(-1., 1.); p2 = vec2(2., 0.); p3 = vec2(-2., 2.); p4 = vec2(3., -1.); p5 = vec2(-3., 2.);
    o2 = vec2(0., 2.); o3 = vec2(2., 1.);
  }
  else
  {
    e3 = vec2(-1., 2.); e4 = vec2(1., -2.);
    p1 = vec2(1., -1.); p2 = vec2(0., 2.); p3 = vec2(2., -2.); p4 = vec2(-1., 3.); p5 = vec2(2., -3.);
    o2 = vec2(2., 0.); o3 = vec2(1., 2.);
  }
  if (onTone(Fa, Pc, E) + onTone(Fb, Pc, E) > 0.5
      || onTone(RP(p1), Pc, E) * onTone(RP(p2), Pc, E) <= 0.0
      || onTone(RP(e3), E, Pc) * onTone(RP(e4), E, Pc) <= 0.0
      || (shape >= 0.5 && onTone(RP(p3), Pc, E) <= 0.0)
      || onTone(RP(p4), Pc, E) * onTone(RP(p5), Pc, E) <= 0.0)
    return 0.0;
  // eStrong already enforces dist(Fa/Fb, E) >= 40 > XBRZ_ALIKE (so !onTone(Fa/Fb, E, Pc)) and runs > 0 enforces !onTone(Fa/Fb, Pc, E)
  if (eStrong > 0.5)
    return 1.0;
  // pStrong already enforces dist(O1, Pc) >= 40 > XBRZ_ALIKE (so !onTone(O1, Pc, E))
  return pStrong * (1.0 - onTone(O1, E, Pc)) * (1.0 - onTone(RP(o2), Pc, E)) * (1.0 - onTone(RP(o3), Pc, E));
}

vec4 diagonalStripes(vec2 coord, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I,
                     vec4 xb, vec4 sq)
{
  vec4 shape = FLAG(xb, BIT_SHALLOW) + 2.0 * FLAG(xb, BIT_STEEP);
  vec4 sec11 = FLAG(xb, BIT_SEC);
  vec3 Px = sec11.x > 0.5 ? B : D, Qx = sec11.x > 0.5 ? D : B;
  vec3 Py = sec11.y > 0.5 ? F : B, Qy = sec11.y > 0.5 ? B : F;
  vec3 Pz = sec11.z > 0.5 ? H : F, Qz = sec11.z > 0.5 ? F : H;
  vec3 Pw = sec11.w > 0.5 ? D : H, Qw = sec11.w > 0.5 ? H : D;
  sq *= FLAG(xb, BIT_LINE) * vec4(lessThan(shape, vec4(2.5))) * vec4(onTone(Qx, Px, E), onTone(Qy, Py, E), onTone(Qz, Pz, E), onTone(Qw, Pw, E));
  vec4 r = vec4(0.0);
  for (int k = 0; k < 4; k++)
  {
    vec4 m = vec4(equal(vec4(float(k)), vec4(0., 1., 2., 3.)));
    if (dot(sq, m) <= 0.0) continue;
    mat2 rot = k == 0 ? mat2(-1., 0., 0., -1.) : (k == 1 ? mat2(0., -1., 1., 0.) : (k == 2 ? mat2(1., 0., 0., 1.) : mat2(0., 1., -1., 0.)));
    vec3 Pc = k == 0 ? Px : (k == 1 ? Py : (k == 2 ? Pz : Pw));
    float sh = dot(shape, m);
    vec3 Fa = at3x3(rot * (sh > 1.5 ? vec2(-1., 0.) : vec2(0., -1.)), A, B, C, D, E, F, G, H, I);
    vec3 Fb = at3x3(rot * (sh < 0.5 ? vec2(-1., 0.) : vec2(-1., -1.)), A, B, C, D, E, F, G, H, I);
    vec3 O1 = at3x3(rot * vec2(1., 1.), A, B, C, D, E, F, G, H, I);
    float eStrong = float(!withinY255(Fa, E, XBRZ_STRONG) && !withinY255(Fb, E, XBRZ_STRONG));
    float pStrong = float(!withinY255(O1, Pc, XBRZ_STRONG));
    if (eStrong + pStrong <= 0.0) continue;
    vec2 e1 = sh < 0.5 ? vec2(1., -1.) : (sh < 1.5 ? vec2(-1., 0.) : vec2(0., -1.));
    vec2 e2 = sh < 0.5 ? vec2(-1., 1.) : (sh < 1.5 ? vec2(1., -1.) : vec2(-1., 1.));
    if (onTone(at3x3(rot * e1, A, B, C, D, E, F, G, H, I), E, Pc) * onTone(at3x3(rot * e2, A, B, C, D, E, F, G, H, I), E, Pc) <= 0.0)
      continue;
    r += m * stripeLine(coord, rot, E, Pc, sh, Fa, Fb, O1, eStrong, pStrong);
  }
  return r;
}

vec4 largerWindowLines(vec4 res, vec2 coord, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I,
                       vec4 xbrz, vec4 sq, inout vec4 weak)
{
  if (XBRZ_MINC > 0.0 && dot(sq, vec4(1.0)) > 0.0)
  {
    sq *= diagonalStripes(coord, A, B, C, D, E, F, G, H, I, xbrz, sq);
    res = mix(res, xbrz, sq);
    weak *= 1.0 - sq;
  }
  return res;
}

// ============================================================================================
// 13. Tiles between walls
// ============================================================================================
float tileStripeReg(vec3 E, vec3 P1, vec3 Q, vec3 Q2, vec3 O, vec3 O2, vec3 T0, vec3 T3,
                    vec3 qPrev, vec3 qNext, vec3 oPrev, vec3 oNext)
{
  float lE = E.x, lP = P1.x, lQ = Q.x, lO = O.x;
  bool light = min(lE, lP) > max(lQ, lO) + XBRZ_OUTLINE, dark = max(lE, lP) + XBRZ_OUTLINE < min(lQ, lO);
  if (!((light || dark) && alike(Q, Q2) && alike(O, O2) && !alike(E, T0) && !alike(T0, Q) && !alike(T0, O)))
    return 0.0;
  bool wallQ = alike(Q, qPrev) || alike(Q, qNext);
  bool wallO = alike(O, oPrev) || alike(O, oNext);
  bool tiles = !alike(P1, T3) && !alike(T3, Q) && !alike(T3, O) && (alike(T0, P1) || alike(E, T3));
  return float(wallQ && wallO && tiles);
}

vec4 tilesBetweenWalls(vec4 res, vec2 coord, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I)
{
  if (!(CRISP_RULES && max(max(res.x, res.y), max(res.z, res.w)) >= 128.0))
    return res;
  vec4 blk = vec4(greaterThanEqual(res, vec4(128.0))) * vec4(greaterThan(BLEND(res), vec4(0.0)));
  if (dot(blk, vec4(1.0)) <= 0.0)
    return res;
  vec4 sc = FLAG(mod(res, BIT_BLOCKED), BIT_SEC);
  vec4 needDir = vec4(
    blk.x * (1.0 - sc.x) + blk.w * sc.w,
    blk.x * sc.x + blk.y * (1.0 - sc.y),
    blk.y * sc.y + blk.z * (1.0 - sc.z),
    blk.z * sc.z + blk.w * (1.0 - sc.w));
  float tL = needDir.x > 0.5 ? tileStripeReg(E, D, B, A, H, G, F, N_m2_p0, C, N_m2_m1, I, N_m2_p1) : 0.0;
  float tU = needDir.y > 0.5 ? tileStripeReg(E, B, D, A, F, C, H, N_p0_m2, G, N_m1_m2, I, N_p1_m2) : 0.0;
  float tR = needDir.z > 0.5 ? tileStripeReg(E, F, B, C, H, I, D, N_p2_p0, A, N_p2_m1, G, N_p2_p1) : 0.0;
  float tD = needDir.w > 0.5 ? tileStripeReg(E, H, D, G, F, I, B, N_p0_p2, A, N_m1_p2, C, N_p1_p2) : 0.0;
  vec4 tile = blk * vec4(sc.x > 0.5 ? tU : tL, sc.y > 0.5 ? tR : tU, sc.z > 0.5 ? tD : tR, sc.w > 0.5 ? tL : tD);
  res *= 1.0 - tile;
  return res;
}

// ============================================================================================
// 16 and 18. Line in another color
// ============================================================================================
vec4 lineInOtherColor(vec4 res, vec2 coord, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I,
                      vec4 pair, float dEB, float dED, float dEF, float dEH)
{
  if (XBRZ_MINC <= 0.0)
    return res;
  vec4 r = res;
  vec4 sh = FLAG(r, BIT_SHALLOW), st = FLAG(r, BIT_STEEP), sec = FLAG(r, BIT_SEC);
  vec4 tint = vec4(greaterThan(BLEND(r), vec4(0.0))) * FLAG(r, BIT_LINE) *
              abs(sh - st) * (sh * sec + st * (1.0 - sec)) * vec4(greaterThan(pair * 255.0, vec4(XBRZ_TINT)));
  if (dot(tint, vec4(1.0)) <= 0.0)
    return res;
  vec4 pShSq = vec4(distSqY(C, D), distSqY(B, I), distSqY(F, G), distSqY(A, H));
  vec4 pStSq = vec4(distSqY(B, G), distSqY(A, F), distSqY(C, H), distSqY(D, I));
  tint *= vec4(lessThan(sh * pShSq + st * pStSq, vec4(tolSq)));
  vec4 dE1 = vec4(dED, dEB, dEF, dEH);
  vec4 dE2 = vec4(dEB, dEF, dEH, dED);
  vec4 dP = mix(dE1, dE2, sec), dL = mix(dE2, dE1, sec);
  tint *= (1.0 - geomRamp4(dP * dP, pair * pair, dL * dL, 0.24, 24.0));
  if (dot(tint, vec4(1.0)) <= 0.0)
    return res;
  bool lone = !(IsPixEqual(A, E) || IsPixEqual(B, E) || IsPixEqual(C, E) || IsPixEqual(D, E) ||
                IsPixEqual(E, F) || IsPixEqual(E, G) || IsPixEqual(E, H) || IsPixEqual(E, I));
  bool straight = IsPixEqual(D, F) || IsPixEqual(B, H);
  vec3 pX = st.x > 0.5 ? D : B, pY = st.y > 0.5 ? B : F, pZ = st.z > 0.5 ? F : H, pW = st.w > 0.5 ? H : D;
  vec4 eOnSq = vec4(min(distSqY(E, st.x > 0.5 ? N_m1_p2 : N_p2_m1), distSqY(E, st.x > 0.5 ? N_p1_m2 : N_m2_p1)),
                    min(distSqY(E, st.y > 0.5 ? N_m2_m1 : N_p1_p2), distSqY(E, st.y > 0.5 ? N_p2_p1 : N_m1_m2)),
                    min(distSqY(E, st.z > 0.5 ? N_p1_m2 : N_m2_p1), distSqY(E, st.z > 0.5 ? N_m1_p2 : N_p2_m1)),
                    min(distSqY(E, st.w > 0.5 ? N_p2_p1 : N_m1_m2), distSqY(E, st.w > 0.5 ? N_m2_m1 : N_p1_p2)));
  vec4 pOnSq = vec4(distSqY(pX, st.x > 0.5 ? N_p0_m2 : N_m2_p0), distSqY(pY, st.y > 0.5 ? N_p2_p0 : N_p0_m2),
                    distSqY(pZ, st.z > 0.5 ? N_p0_p2 : N_p2_p0), distSqY(pW, st.w > 0.5 ? N_m2_p0 : N_p0_p2));
  vec4 dDiagShSq = vec4(distSqY(A, D), distSqY(C, B), distSqY(I, F), distSqY(G, H));
  vec4 dDiagStSq = vec4(distSqY(A, B), distSqY(C, F), distSqY(I, H), distSqY(G, D));
  vec4 notWrap = vec4(greaterThanEqual(sh * dDiagShSq + st * dDiagStSq, vec4(tolSq)));
  vec4 pWallSq = vec4(distSqY(pX, st.x > 0.5 ? N_m2_p0 : N_p0_m2), distSqY(pY, st.y > 0.5 ? N_p0_m2 : N_p2_p0),
                      distSqY(pZ, st.z > 0.5 ? N_p2_p0 : N_p0_p2), distSqY(pW, st.w > 0.5 ? N_p0_p2 : N_m2_p0));
  vec4 stripes = vec4(lessThan(eOnSq, vec4(tolSq))) * vec4(lessThan(pOnSq, vec4(tolSq)))
               * max(notWrap, vec4(greaterThanEqual(pWallSq, vec4(tolSq)))) * (straight ? 0.0 : 1.0);
  tint *= max(vec4(lessThan(r, vec4(128.0))), stripes);
  vec4 tint0 = tint;
  vec4 lumC1 = vec4(D.x, B.x, F.x, H.x);
  vec4 lumC2 = lumC1.yzwx;
  vec4 lumLine = mix(lumC1, lumC2, st);
  vec4 dark = vec4(lessThan(lumLine, vec4(E.x))) * (straight ? 0.0 : 1.0);
  if (!lone)
  {
    vec4 lumOther = mix(lumC2, lumC1, st);
    vec4 r18 = vec4(lessThan(lumLine, vec4(XBRZ_TINT_DARK)));
    vec4 contour = notWrap * vec4(lessThan(lumLine, vec4(XBRZ_TINT_CONTOUR)))
                 * vec4(lessThan(lumLine + XBRZ_TINT_GAP, min(vec4(E.x), lumOther)));
    dark *= max(r18, contour) * vec4(greaterThanEqual(lumOther, vec4(XBRZ_TINT_DARK)));
    tint *= dark;
  }
  dark = max(dark, stripes);
  tint = max(tint, tint0 * stripes);
  vec4 flip = st - sec;
  vec4 minOpp18 = vec4(min(dEF, dEH), min(dED, dEH), min(dEB, dED), min(dEB, dEF));
  vec4 keepShape18 = vec4(lessThan(minOpp18, 0.6 * min(dE1, dE2)));
  vec4 shape = lone ? (16.0 * sh + 64.0 * st + 32.0 * FLAG(r, BIT_TONE)) * (1.0 - max(stripes, keepShape18)) : vec4(0.0);
  res -= tint * dark * (shape - 8.0 * flip);
  res *= 1.0 - tint * (1.0 - dark);
  res -= 128.0 * vec4(greaterThanEqual(r, vec4(128.0))) * tint * dark;
  return res;
}
