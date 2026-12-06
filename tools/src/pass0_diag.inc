// ============================================================================================
// helpers for rules 3 and 4
// ============================================================================================
float strokeEnds(vec3 p, vec3 q, vec3 T, vec3 Tplus, vec2 coord, vec2 oMinus)
{
  return float(!alike(p, T) && !alike(q, T) && !alike(p, Tplus) && !alike(p, at5x5(coord, oMinus)));
}

float wallAt(vec2 coord, vec2 t, vec3 T,
             vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I)
{
  bool l = alike(T, atRing(coord, vec2(t.x - 1.0, t.y), A, B, C, D, E, F, G, H, I)),
       r = alike(T, atRing(coord, vec2(t.x + 1.0, t.y), A, B, C, D, E, F, G, H, I)),
       u = alike(T, atRing(coord, vec2(t.x, t.y - 1.0), A, B, C, D, E, F, G, H, I)),
       d = alike(T, atRing(coord, vec2(t.x, t.y + 1.0), A, B, C, D, E, F, G, H, I));
  return float((l && (r || alike(T, atRing(coord, vec2(t.x - 2.0, t.y), A, B, C, D, E, F, G, H, I))))
            || (r && alike(T, atRing(coord, vec2(t.x + 2.0, t.y), A, B, C, D, E, F, G, H, I)))
            || (u && (d || alike(T, atRing(coord, vec2(t.x, t.y - 2.0), A, B, C, D, E, F, G, H, I))))
            || (d && alike(T, atRing(coord, vec2(t.x, t.y + 2.0), A, B, C, D, E, F, G, H, I))));
}

float runWall(vec3 E, vec2 coord, vec2 d, bool haveC2, vec3 c2in,
              vec3 A, vec3 B, vec3 C, vec3 D, vec3 F, vec3 G, vec3 H, vec3 I)
{
  // caller already confirmed alike(E, d) in 3x3 registers, so start at step 2
  vec3 c2 = haveC2 ? c2in : PY(2.0 * d.x, 2.0 * d.y);
  if (!alike(E, c2)) return wallAt(coord, 2.0 * d, c2, A, B, C, D, E, F, G, H, I);
  vec3 c3 = PY(3.0 * d.x, 3.0 * d.y);
  if (!alike(E, c3)) return wallAt(coord, 3.0 * d, c3, A, B, C, D, E, F, G, H, I);
  return 1.0;
}

// ============================================================================================
// helper for rule 7
// ============================================================================================
bool stripeEnd(vec2 coord, vec2 o1, vec2 o2, vec2 o3, bool thin, vec3 E, vec3 A, vec3 B, vec3 C, vec3 D, vec3 F, vec3 G, vec3 H, vec3 I,
               vec3 l2, vec3 r2, vec3 rt, vec3 rb)
{
  // check all cheap register conditions before fetching distant o1, o2, o3
  if (!(thin && alike(E, F) && !eq(E, D) && !eq(B, A) && !eq(H, G) && alike(B, C) && alike(H, I)
        && alike(E, r2) && alike(C, rt) && alike(I, rb)))
    return false;
  bool aAE = alike(A, E), aEG = alike(E, G);
  if ((aAE && alike(B, D)) || (aEG && alike(D, H)))
    return false;
  bool nDE = !alike(D, E);
  if (aAE && nDE && !alike(B, E) && alike(E, PY(o1.x, o1.y)))
    return false;
  if (aEG && nDE && !alike(E, H) && alike(E, PY(o2.x, o2.y)))
    return false;
  return !eq(D, l2) || alike(E, PY(o3.x, o3.y));
}

// ============================================================================================
// Rules 2 to 7 (XBRZ_DIAG)
// ============================================================================================
void computeLonePQ(vec4 sec, vec3 A, vec3 B, vec3 C, vec3 D, vec3 F, vec3 G, vec3 H, vec3 I,
                   out vec4 loneP, out vec4 loneQ)
{
  vec4 lone = vec4(float(!alike(A, B) && !alike(B, C) && !alike(B, N_p0_m2)), float(!alike(A, D) && !alike(D, G) && !alike(D, N_m2_p0)),
                   float(!alike(C, F) && !alike(F, I) && !alike(F, N_p2_p0)), float(!alike(G, H) && !alike(H, I) && !alike(H, N_p0_p2)));
  loneP = mix(lone.yxzw, lone.xzwy, sec);
  loneQ = mix(lone.xzwy, lone.yxzw, sec);
}

// ---- 2. Diagonal limit & 6. Antialiasing notch ----
vec4 diagLimitRule26(vec4 res, vec2 coord, vec4 cut, vec4 sec, vec4 pairSq, vec4 dE4Sq,
                     float lE, vec4 lP, vec4 lQ, vec4 notLighter, vec4 straight,
                     vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I,
                     vec3 Qx, vec3 Qy, vec3 Qz, vec3 Qw,
                     inout vec4 loneP, inout vec4 loneQ, inout bool haveLone,
                     inout vec4 eDiagSq, inout bool haveDiagDist, out vec4 kept)
{
  kept = vec4(0.0);
  vec4 dEP2 = dE4Sq.yxzw, dEQ2 = dE4Sq.xzwy;
  vec4 minEPQ2 = min(dEP2, dEQ2);
  vec4 onRamp2 = geomRamp4(minEPQ2, pairSq, max(dEP2, dEQ2), 0.22, 22.0);
  vec4 limit = mix(vec4(XBRZ_DIAG), vec4(XBRZ_DIAG * 0.92), onRamp2);
  vec4 lim255 = limit * (1.0 / 255.0);
  vec4 keep = max(vec4(lessThanEqual(pairSq, lim255 * lim255)), vec4(greaterThanEqual(res, vec4(BIT_SHALLOW))) * notLighter);
  if (dot((1.0 - keep) * cut, vec4(1.0)) <= 0.0)
    return res;
  vec3 Rx = sec.x > 0.5 ? N_p0_m2 : N_m2_p0, Ry = sec.y > 0.5 ? N_p2_p0 : N_p0_m2;
  vec3 Rz = sec.z > 0.5 ? N_p0_p2 : N_p2_p0, Rw = sec.w > 0.5 ? N_m2_p0 : N_p0_p2;
  vec4 tipLine;
  tipLine.x = sec.x > 0.5 ? float(alike(C, E) && min(distSqY(B, N_p0_m2), distSqY(B, N_p1_m2)) <= SQ255(XBRZ_STRIPE))
                          : float(alike(E, G) && min(distSqY(D, N_m2_p0), distSqY(D, N_m2_p1)) <= SQ255(XBRZ_STRIPE));
  tipLine.y = sec.y > 0.5 ? float(alike(E, I) && min(distSqY(F, N_p2_p0), distSqY(F, N_p2_p1)) <= SQ255(XBRZ_STRIPE))
                          : float(alike(A, E) && min(distSqY(B, N_p0_m2), distSqY(B, N_m1_m2)) <= SQ255(XBRZ_STRIPE));
  tipLine.z = sec.z > 0.5 ? float(alike(E, G) && min(distSqY(H, N_p0_p2), distSqY(H, N_m1_p2)) <= SQ255(XBRZ_STRIPE))
                          : float(alike(C, E) && min(distSqY(F, N_p2_p0), distSqY(F, N_p2_m1)) <= SQ255(XBRZ_STRIPE));
  tipLine.w = sec.w > 0.5 ? float(alike(A, E) && min(distSqY(D, N_m2_p0), distSqY(D, N_m2_m1)) <= SQ255(XBRZ_STRIPE))
                          : float(alike(E, I) && min(distSqY(H, N_p0_p2), distSqY(H, N_p1_p2)) <= SQ255(XBRZ_STRIPE));
  keep = max(keep, tipLine);
  vec4 wide = vec4(float(alike(E, sec.x > 0.5 ? F : H)), float(alike(E, sec.y > 0.5 ? H : D)),
                   float(alike(E, sec.z > 0.5 ? D : B)), float(alike(E, sec.w > 0.5 ? B : F)));
  vec4 block = wide * vec4(float(alike(E, sec.x > 0.5 ? H : F) && alike(E, I)), float(alike(E, sec.y > 0.5 ? D : H) && alike(E, G)),
                           float(alike(E, sec.z > 0.5 ? B : D) && alike(A, E)), float(alike(E, sec.w > 0.5 ? F : B) && alike(C, E)));
  vec3 Sx = sec.x > 0.5 ? C : G, Sy = sec.y > 0.5 ? I : A, Sz = sec.z > 0.5 ? G : C, Sw = sec.w > 0.5 ? A : I;
  vec3 Ux = sec.x > 0.5 ? N_p1_m2 : N_m2_p1, Uy = sec.y > 0.5 ? N_p2_p1 : N_m1_m2;
  vec3 Uz = sec.z > 0.5 ? N_m1_p2 : N_p2_m1, Uw = sec.w > 0.5 ? N_m2_m1 : N_p1_p2;
  vec4 lR = vec4(Rx.x, Ry.x, Rz.x, Rw.x);
  vec4 lU = vec4(Ux.x, Uy.x, Uz.x, Uw.x);
  vec4 inner = vec4(lessThanEqual(mix(dEP2, dEQ2, sec), vec4(diagSq))) * vec4(lessThan(lQ, min(lP, vec4(lE)) - XBRZ_OUTLINE))
             * notLighter * (1.0 - straight) * wide * (1.0 - block);
  vec4 bevel = vec4(float(alike(E, Sx)), float(alike(E, Sy)), float(alike(E, Sz)), float(alike(E, Sw)))
             * vec4(lessThan(max(lR, lU), min(lP, vec4(lE)) - XBRZ_OUTLINE));
  inner *= 1.0 - bevel;
  keep = max(keep, inner);

  // Rule 6: antialiasing notch (folded into rule 2's diagonal limit)
  vec4 blocked2 = (1.0 - keep) * cut;
  if (dot(blocked2, vec4(1.0)) > 0.0)
  {
    computeLonePQ(sec, A, B, C, D, F, G, H, I, loneP, loneQ);
    haveLone = true;
    vec4 notch = onRamp2
               * vec4(lessThanEqual(pairSq, vec4(SQ255(XBRZ_DIAG + XBRZ_NOTCH)))) * loneP * blocked2;
    if (dot(notch, vec4(1.0)) > 0.0)
    {
      float t2 = XBRZ_TONE_RATIO * XBRZ_TONE_RATIO;
      vec4 wrap = vec4(lessThan(vec4(distSqY(A, Qx), distSqY(C, Qy), distSqY(I, Qz), distSqY(G, Qw)), t2 * pairSq));
      eDiagSq = vec4(distSqY(A, E), distSqY(C, E), distSqY(E, G), distSqY(E, I));
      haveDiagDist = true;
      vec4 along = vec4(
        float(eDiagSq.y < t2 * min(distSqY(B, C), distSqY(C, D)) || eDiagSq.z < t2 * min(distSqY(B, G), distSqY(D, G))),
        float(eDiagSq.x < t2 * min(distSqY(A, B), distSqY(A, F)) || eDiagSq.w < t2 * min(distSqY(B, I), distSqY(F, I))),
        float(eDiagSq.y < t2 * min(distSqY(C, F), distSqY(C, H)) || eDiagSq.z < t2 * min(distSqY(F, G), distSqY(G, H))),
        float(eDiagSq.x < t2 * min(distSqY(A, D), distSqY(A, H)) || eDiagSq.w < t2 * min(distSqY(D, I), distSqY(H, I))));
      notch *= wrap * along;
      keep = max(keep, notch);
      kept = notch;
    }
  }
  res += BIT_BLOCKED * (1.0 - keep) * cut;
  vec4 dropStr = straight;
  if (XBRZ_MINC > 0.0)
  {
    vec4 diagP = vec4(float(sec.x > 0.5 ? alike(B, G) : alike(D, C)), float(sec.y > 0.5 ? alike(F, A) : alike(B, I)),
                      float(sec.z > 0.5 ? alike(H, C) : alike(F, G)), float(sec.w > 0.5 ? alike(D, I) : alike(H, A)));
    vec4 stepQ = vec4(float(sec.x > 0.5 ? (alike(D, A) && alike(D, N_p0_m2) && !alike(E, F)) : (alike(B, A) && alike(B, N_m2_p0) && !alike(E, H))),
                      float(sec.y > 0.5 ? (alike(B, C) && alike(B, N_p2_p0) && !alike(E, H)) : (alike(F, C) && alike(F, N_p0_m2) && !alike(E, D))),
                      float(sec.z > 0.5 ? (alike(F, I) && alike(F, N_p0_p2) && !alike(E, D)) : (alike(H, I) && alike(H, N_p2_p0) && !alike(E, B))),
                      float(sec.w > 0.5 ? (alike(H, G) && alike(H, N_m2_p0) && !alike(E, B)) : (alike(D, G) && alike(D, N_p0_p2) && !alike(E, F))))
               * vec4(greaterThanEqual(minEPQ2, vec4(SQ255(64.0))))
               * vec4(lessThan(lQ, vec4(XBRZ_BLACK))) * vec4(lessThan(lQ + XBRZ_OUTLINE, min(lP, vec4(lE))));
    dropStr *= 1.0 - max(diagP, stepQ);
  }
  res *= 1.0 - (1.0 - keep) * dropStr * cut;
  return res;
}

// ---- 3. Eye ----
vec4 eyeRule3(vec4 res, vec2 coord, vec4 cut, vec4 sec, vec4 straight, float lE, vec4 lP, vec4 lQ,
              vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I,
              vec3 Px, vec3 Py, vec3 Pz, vec3 Pw, vec3 Qx, vec3 Qy, vec3 Qz, vec3 Qw,
              inout vec4 eDiagSq, inout bool haveDiagDist)
{
  vec4 gate = straight * cut * vec4(lessThan(max(lP, lQ), vec4(lE - XBRZ_OUTLINE)));
  if (dot(gate, vec4(1.0)) <= 0.0) return res;
  vec3 Rx = sec.x > 0.5 ? N_p0_m2 : N_m2_p0, Ry = sec.y > 0.5 ? N_p2_p0 : N_p0_m2;
  vec3 Rz = sec.z > 0.5 ? N_p0_p2 : N_p2_p0, Rw = sec.w > 0.5 ? N_m2_p0 : N_p0_p2;
  vec4 eye = vec4(float(!alike(Px, Qx) && alike(Qx, A) && !alike(Px, A) && !alike(Px, Rx) && !alike(E, sec.x > 0.5 ? H : F)),
                  float(!alike(Py, Qy) && alike(Qy, C) && !alike(Py, C) && !alike(Py, Ry) && !alike(E, sec.y > 0.5 ? D : H)),
                  float(!alike(Pz, Qz) && alike(Qz, I) && !alike(Pz, I) && !alike(Pz, Rz) && !alike(E, sec.z > 0.5 ? B : D)),
                  float(!alike(Pw, Qw) && alike(Qw, G) && !alike(Pw, G) && !alike(Pw, Rw) && !alike(E, sec.w > 0.5 ? F : B)))
            * gate;
  if (dot(eye, vec4(1.0)) <= 0.0) return res;
  if (!haveDiagDist)
  {
    eDiagSq = vec4(distSqY(A, E), distSqY(C, E), distSqY(E, G), distSqY(E, I));
    haveDiagDist = true;
  }
  float stripeCG = float(min(eDiagSq.y, eDiagSq.z) <= SQ255(XBRZ_STRIPE));
  float stripeAI = float(min(eDiagSq.x, eDiagSq.w) <= SQ255(XBRZ_STRIPE));
  eye *= 1.0 - vec4(stripeCG, stripeAI, stripeCG, stripeAI);
  if (dot(eye, vec4(1.0)) <= 0.0) return res;
  eye *= vec4(eye.x > 0.5 ? (sec.x > 0.5 ? strokeEnds(Px, Qx, N_p2_m1, N_p2_p0, coord, vec2( 2.0,-2.0)) : strokeEnds(Px, Qx, N_m1_p2, N_p0_p2, coord, vec2(-2.0, 2.0))) : 0.0,
              eye.y > 0.5 ? (sec.y > 0.5 ? strokeEnds(Py, Qy, N_p1_p2, N_p0_p2, coord, vec2( 2.0, 2.0)) : strokeEnds(Py, Qy, N_m2_m1, N_m2_p0, coord, vec2(-2.0,-2.0))) : 0.0,
              eye.z > 0.5 ? (sec.z > 0.5 ? strokeEnds(Pz, Qz, N_m2_p1, N_m2_p0, coord, vec2(-2.0, 2.0)) : strokeEnds(Pz, Qz, N_p1_m2, N_p0_m2, coord, vec2( 2.0,-2.0))) : 0.0,
              eye.w > 0.5 ? (sec.w > 0.5 ? strokeEnds(Pw, Qw, N_m1_m2, N_p0_m2, coord, vec2(-2.0,-2.0)) : strokeEnds(Pw, Qw, N_p2_p1, N_p2_p0, coord, vec2( 2.0, 2.0))) : 0.0);
  return res * (1.0 - eye);
}

// ---- 4. Diagonal up to the wall ----
vec4 diagWallRule4(vec4 res, vec4 before, vec2 coord, vec4 cut, vec4 changed, vec4 sec, vec4 straight,
                   float lE, vec4 lP, vec4 loneP, vec4 loneQ,
                   vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I,
                   vec3 Qx, vec3 Qy, vec3 Qz, vec3 Qw, inout vec4 kept)
{
  // mask per corner by changed so unchanged corners do not waste runWall fetches or falsely set kept (suppressing rule 7)
  vec4 diagE = vec4(float(alike(C, E) || alike(E, G)), float(alike(A, E) || alike(E, I)),
                    float(alike(C, E) || alike(E, G)), float(alike(A, E) || alike(E, I))) * cut * changed;
  if (dot(diagE, vec4(1.0)) <= 0.0) return res;
  float lineR = float(alike(E, F) && alike(E, N_p2_p0)), lineL = float(alike(D, E) && alike(E, N_m2_p0));
  float lineD = float(alike(E, H) && alike(E, N_p0_p2)), lineU = float(alike(B, E) && alike(E, N_p0_m2));
  vec4 endLine = vec4(max(lineR, lineD), max(lineL, lineD), max(lineL, lineU), max(lineR, lineU));
  vec4 straightQ = vec4(float(sec.x > 0.5 ? alike(D, G) : alike(B, C)), float(sec.y > 0.5 ? alike(A, B) : alike(F, I)),
                        float(sec.z > 0.5 ? alike(C, F) : alike(G, H)), float(sec.w > 0.5 ? alike(H, I) : alike(A, D)));
  vec4 straightQ0 = max(straightQ, vec4(float(alike(Qx, A)), float(alike(Qy, C)), float(alike(Qz, I)), float(alike(Qw, G))));
  straightQ = max(straightQ, vec4(float(alike(Qx, A) && alike(Qx, sec.x > 0.5 ? N_m1_m2 : N_m2_m1)),
                                  float(alike(Qy, C) && alike(Qy, sec.y > 0.5 ? N_p2_m1 : N_p1_m2)),
                                  float(alike(Qz, I) && alike(Qz, sec.z > 0.5 ? N_p1_p2 : N_p2_p1)),
                                  float(alike(Qw, G) && alike(Qw, sec.w > 0.5 ? N_m2_p1 : N_m1_p2))));
  float sH = float(!alike(B, E) && !alike(E, H) && !alike(B, H)), sV = float(!alike(D, E) && !alike(E, F) && !alike(D, F));
  vec4 stripeE = vec4(sec.x > 0.5 ? sH : sV, sec.y > 0.5 ? sV : sH, sec.z > 0.5 ? sH : sV, sec.w > 0.5 ? sV : sH);
  vec4 bendQ = straightQ0 * (1.0 - straightQ) * stripeE;
  vec4 sQ = mix(straightQ0, straightQ, stripeE);
  vec3 Qnx = sec.x > 0.5 ? N_m2_p1 : N_p1_m2, Qny = sec.y > 0.5 ? N_m1_m2 : N_p2_p1;
  vec3 Qnz = sec.z > 0.5 ? N_p2_m1 : N_m1_p2, Qnw = sec.w > 0.5 ? N_p1_p2 : N_m2_m1;
  vec4 qRun = vec4(float(alike(Qx, Qnx)), float(alike(Qy, Qny)), float(alike(Qz, Qnz)), float(alike(Qw, Qnw)));
  vec4 runMask = (1.0 - straight * sQ) * (1.0 - straight * vec4(lessThan(lP, vec4(lE))) * (1.0 - bendQ))
               * (1.0 - endLine * straight * (1.0 - bendQ)) * (1.0 - straight * (1.0 - straightQ0) * (1.0 - qRun))
               * (1.0 - loneP * loneQ) * diagE;
  if (dot(runMask, vec4(1.0)) <= 0.0) return res;
  vec4 partner = vec4(
    float((alike(C, E) && !alike(B, C) && !alike(C, N_p1_m2)) || (alike(E, G) && !alike(G, N_m2_p1) && !alike(D, G))),
    float((alike(A, E) && !alike(A, N_m1_m2) && !alike(A, B)) || (alike(E, I) && !alike(F, I) && !alike(I, N_p2_p1))),
    float((alike(C, E) && !alike(C, N_p2_m1) && !alike(C, F)) || (alike(E, G) && !alike(G, H) && !alike(G, N_m1_p2))),
    float((alike(A, E) && !alike(A, D) && !alike(A, N_m2_m1)) || (alike(E, I) && !alike(I, N_p1_p2) && !alike(H, I))));
  bool hTR = false, hBL = false, hTL = false, hBR = false;
  vec3 c2TR = E, c2BL = E, c2TL = E, c2BR = E;
  float l3CG = 0.0;
  if (runMask.x * (1.0 - partner.x) + runMask.z * (1.0 - partner.z) > 0.5)
  {
    if (alike(C, E)) { c2TR = PY(2., -2.); hTR = true; l3CG = float(alike(E, c2TR)); }
    if (l3CG < 0.5 && alike(E, G)) { c2BL = PY(-2., 2.); hBL = true; l3CG = float(alike(E, c2BL)); }
  }
  float l3AI = 0.0;
  if (runMask.y * (1.0 - partner.y) + runMask.w * (1.0 - partner.w) > 0.5)
  {
    if (alike(A, E)) { c2TL = PY(-2., -2.); hTL = true; l3AI = float(alike(E, c2TL)); }
    if (l3AI < 0.5 && alike(E, I)) { c2BR = PY(2., 2.); hBR = true; l3AI = float(alike(E, c2BR)); }
  }
  vec4 run = max(partner, vec4(l3CG, l3AI, l3CG, l3AI)) * runMask;
  if (dot(run, vec4(1.0)) > 0.0)
  {
    float wCG = run.x + run.z > 0.0 ? max(alike(C, E) ? runWall(E, coord, vec2(1.0, -1.0), hTR, c2TR, A, B, C, D, F, G, H, I) : 0.0,
                                          alike(E, G) ? runWall(E, coord, vec2(-1.0, 1.0), hBL, c2BL, A, B, C, D, F, G, H, I) : 0.0) : 0.0;
    float wAI = run.y + run.w > 0.0 ? max(alike(E, I) ? runWall(E, coord, vec2(1.0, 1.0), hBR, c2BR, A, B, C, D, F, G, H, I) : 0.0,
                                          alike(A, E) ? runWall(E, coord, vec2(-1.0, -1.0), hTL, c2TL, A, B, C, D, F, G, H, I) : 0.0) : 0.0;
    run *= vec4(wCG, wAI, wCG, wAI);
  }
  kept = max(kept, run);
  return mix(res, before, run);
}

// ---- 5. Thin light stroke ----
vec4 thinLightRule5(vec4 res, vec4 before, vec4 cut, float lE, vec4 lP, vec4 lQ, vec4 dEP, vec4 dEQ,
                    vec4 loneP, vec4 loneQ, float dEB, float dED, float dEF, float dEH,
                    vec3 A, vec3 C, vec3 E, vec3 G, vec3 I,
                    inout vec4 eDiagSq, inout bool haveDiagDist, inout vec4 kept)
{
  vec4 back = vec4(greaterThan(vec4(lE) - max(lP, lQ), vec4(XBRZ_THIN_LIGHT))) * cut * vec4(notEqual(res, before)) * (1.0 - loneP * loneQ);
  if (dot(back, vec4(1.0)) <= 0.0) return res;
  vec4 dPQmin = min(dEP, dEQ);
  if (!haveDiagDist)
  {
    eDiagSq = vec4(distSqY(A, E), distSqY(C, E), distSqY(E, G), distSqY(E, I));
    haveDiagDist = true;
  }
  vec4 tE = XBRZ_TONE_RATIO * dPQmin;
  vec4 tESq = tE * tE;
  bvec4 aD = bvec4(alike(C, E), alike(E, G), alike(A, E), alike(E, I));
  bvec4 nD = bvec4(aD.x || eDiagSq.y < tESq.x, aD.y || eDiagSq.z < tESq.x, aD.z || eDiagSq.x < tESq.y, aD.w || eDiagSq.w < tESq.y);
  bvec4 nD2 = bvec4(aD.x || eDiagSq.y < tESq.z, aD.y || eDiagSq.z < tESq.z, aD.z || eDiagSq.x < tESq.w, aD.w || eDiagSq.w < tESq.w);
  vec4 sideA = vec4(float(aD.x && !(dEF < tE.x)) + float(aD.y && !(dEH < tE.x)), float(aD.z && !(dED < tE.y)) + float(aD.w && !(dEH < tE.y)),
                    float(aD.x && !(dEB < tE.z)) + float(aD.y && !(dED < tE.z)), float(aD.z && !(dEB < tE.w)) + float(aD.w && !(dEF < tE.w)));
  vec4 sideN = vec4(float(nD.x && !(dEF < tE.x)) + float(nD.y && !(dEH < tE.x)), float(nD.z && !(dED < tE.y)) + float(nD.w && !(dEH < tE.y)),
                    float(nD2.x && !(dEB < tE.z)) + float(nD2.y && !(dED < tE.z)), float(nD2.z && !(dEB < tE.w)) + float(nD2.w && !(dEF < tE.w)));
  sideA = min(sideA, vec4(1.0)); sideN = min(sideN, vec4(1.0));
  vec4 farOff = vec4(float(!alike(E, I)), float(!alike(E, G)), float(!alike(A, E)), float(!alike(C, E)));
  vec4 along = max(sideA * vec4(lessThan(max(lP, lQ), vec4(XBRZ_THIN_DARK))), sideN * farOff);
  back *= along;
  kept = max(kept, back);
  return mix(res, before, back);
}

// ---- 7. Stripe ends ----
vec4 stripeEndsRule7(vec4 res, vec2 coord, vec4 pairSq, vec4 kept, float lE, vec4 lP, vec4 lQ,
                     vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I)
{
  vec4 tipMask = vec4(greaterThan(pairSq, vec4(SQ255(XBRZ_TIP))));
  vec4 open4 = cut4(res) * tipMask * (1.0 - kept);
  if (dot(open4, vec4(1.0)) <= 0.0) return res;
  bool eB = eq(E, B), eD = eq(E, D), eF = eq(E, F), eH = eq(E, H);
  vec3 fB = eB ? N_p0_m2 : N_p0_p2, fD = eD ? N_m2_p0 : N_p2_p0;
  bool thinH = !eq(B, H) && ((!eB && !eH) || (eB != eH && !eq(fB, E)));
  bool thinV = !eq(D, F) && ((!eD && !eF) || (eD != eF && !eq(fD, E)));
  if (!thinH && !thinV) return res;
  float endL = float(stripeEnd(coord, vec2(-2., -2.), vec2(-2., 2.), vec2(3., 0.), thinH && (open4.x + open4.w > 0.0), E, A, B, C, D, F, G, H, I, N_m2_p0, N_p2_p0, N_p2_m1, N_p2_p1));
  float endR = float(stripeEnd(coord, vec2(2., -2.), vec2(2., 2.), vec2(-3., 0.), thinH && (open4.y + open4.z > 0.0), E, C, B, A, F, D, I, H, G, N_p2_p0, N_m2_p0, N_m2_m1, N_m2_p1));
  float endT = float(stripeEnd(coord, vec2(-2., -2.), vec2(2., -2.), vec2(0., 3.), thinV && (open4.x + open4.y > 0.0), E, A, D, G, B, H, C, F, I, N_p0_m2, N_p0_p2, N_m1_p2, N_p1_p2));
  float endB = float(stripeEnd(coord, vec2(-2., 2.), vec2(2., 2.), vec2(0., -3.), thinV && (open4.z + open4.w > 0.0), E, G, D, A, H, B, I, F, C, N_p0_p2, N_p0_m2, N_m1_m2, N_p1_m2));
  if (endL + endR + endT + endB <= 0.0) return res;
  bool nB = alike(B, E), nD = alike(D, E), nF = alike(E, F), nH = alike(E, H);
  vec4 tip = vec4(max(endL, endT), max(endR, endT), max(endR, endB), max(endL, endB));
  tip *= tipMask;
  float aH = float((nB && !eB) || (nH && !eH)), aV = float((nD && !eD) || (nF && !eF));
  vec4 soft = vec4(max(endL * aH, endT * aV), max(endR * aH, endT * aV), max(endR * aH, endB * aV), max(endL * aH, endB * aV));
  soft *= vec4(lessThan(max(lP, lQ), vec4(lE - XBRZ_OUTLINE)));
  tip *= 1.0 - soft * min(FLAG(res, BIT_SHALLOW) + FLAG(res, BIT_STEEP), vec4(1.0));
  return res * (1.0 - tip * (1.0 - kept));
}

vec4 diagonalRules(vec4 res, vec2 coord, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I,
                   vec4 pairSq, vec4 dE4Sq, float dEB, float dED, float dEF, float dEH)
{
  vec4 cut = cut4(res);
  if (XBRZ_DIAG <= 0.0 || dot(cut, vec4(1.0)) <= 0.0)
    return res;
  vec4 before = res;
  vec4 dEP = vec4(dED, dEB, dEF, dEH);
  vec4 dEQ = vec4(dEB, dEF, dEH, dED);
  vec4 sec = FLAG(res, BIT_SEC);
  vec3 Px = sec.x > 0.5 ? B : D, Py = sec.y > 0.5 ? F : B, Pz = sec.z > 0.5 ? H : F, Pw = sec.w > 0.5 ? D : H;
  vec3 Qx = sec.x > 0.5 ? D : B, Qy = sec.y > 0.5 ? B : F, Qz = sec.z > 0.5 ? F : H, Qw = sec.w > 0.5 ? H : D;
  float lE = E.x;
  vec4 lP = vec4(Px.x, Py.x, Pz.x, Pw.x);
  vec4 lQ = vec4(Qx.x, Qy.x, Qz.x, Qw.x);
  vec4 notLighter = vec4(lessThanEqual(lP, vec4(lE + XBRZ_NOT_LIGHTER / 255.0)));
  vec4 straight = vec4(float(sec.x > 0.5 ? alike(B, C) : alike(D, G)), float(sec.y > 0.5 ? alike(F, I) : alike(A, B)),
                       float(sec.z > 0.5 ? alike(G, H) : alike(C, F)), float(sec.w > 0.5 ? alike(A, D) : alike(H, I)));
  vec4 loneP = vec4(0.0), loneQ = vec4(0.0), kept = vec4(0.0), eDiagSq = vec4(0.0);
  bool haveLone = false, haveDiagDist = false;

  res = diagLimitRule26(res, coord, cut, sec, pairSq, dE4Sq, lE, lP, lQ, notLighter, straight,
                        A, B, C, D, E, F, G, H, I, Qx, Qy, Qz, Qw, loneP, loneQ, haveLone, eDiagSq, haveDiagDist, kept);
  if (CRISP_RULES)
    res = eyeRule3(res, coord, cut, sec, straight, lE, lP, lQ, A, B, C, D, E, F, G, H, I, Px, Py, Pz, Pw, Qx, Qy, Qz, Qw, eDiagSq, haveDiagDist);
  vec4 changed = vec4(notEqual(res, before));
  if (dot(changed, vec4(1.0)) > 0.0)
  {
    if (!haveLone) { computeLonePQ(sec, A, B, C, D, F, G, H, I, loneP, loneQ); haveLone = true; }
    res = diagWallRule4(res, before, coord, cut, changed, sec, straight, lE, lP, loneP, loneQ, A, B, C, D, E, F, G, H, I, Qx, Qy, Qz, Qw, kept);
    res = thinLightRule5(res, before, cut, lE, lP, lQ, dEP, dEQ, loneP, loneQ, dEB, dED, dEF, dEH, A, C, E, G, I, eDiagSq, haveDiagDist, kept);
  }
  return stripeEndsRule7(res, coord, pairSq, kept, lE, lP, lQ, A, B, C, D, E, F, G, H, I);
}
