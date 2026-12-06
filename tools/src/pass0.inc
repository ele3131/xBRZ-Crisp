@include "header.inc"
@include "license.inc"

//#crisp{
// Pass 0 of xbrz-crisp (@BACKEND_LABEL@)
//#crisp}
//#plain // Pass 0 of xbrz-freescale-multipass (@BACKEND_LABEL@)
@STAGE_PASS0@

#define BLEND_NONE 0
#define BLEND_NORMAL 1
#define BLEND_DOMINANT 2
#ifndef TOL_E
#define TOL_E XBRZ_TOL
#endif
#ifndef DOM_E
#define DOM_E XBRZ_DOM
#endif
#ifndef STEEP_E
#define STEEP_E XBRZ_STEEP
#endif
#define EQUAL_COLOR_TOLERANCE (TOL_E / 255.0)

// The decision of each corner of E (x top-left, y top-right, z bottom-right, w bottom-left);
// bit layout and BLEND/FLAG macros live in bits.inc. The candidate colors of corners x, y, z, w
// are D or B, B or F, F or H and H or D. Below, the one a corner blends with is P and the other Q.
@include "bits.inc"

// ---- rule tunables (XBRZ_MINC and XBRZ_DIAG are in the menu) ----
// rules 3, 9 and 13 belong to the crisp look rather than fixing clear xBRZ errors, so they
// run only when XBRZ_MINC is on too (plain xBRZ, with XBRZ_MINC 0, keeps rules 2, 4 to 7 and 10)
#define CRISP_RULES (XBRZ_MINC > 0.0 && XBRZ_DIAG > 0.0)
#define XBRZ_ALIKE 20.0        // colors this close (x/255) count as alike
#define XBRZ_HYST 4.0          // 1. a corner this close below XBRZ_MINC is weak
#define XBRZ_STRIPE 64.0       // 2, 3. a diagonal stripe keeps a close color (within this) along its length
#define XBRZ_OUTLINE 0.15      // 2, 3. an outline is darker (in luma) than both inner tones by this much
#define XBRZ_NOT_LIGHTER 4.0   // 2. P is not lighter than E up to this much more luma (x/255)
#define XBRZ_THIN_LIGHT 0.15   // 5. a thin stroke is lighter (in luma) than both of its colors by this much
#define XBRZ_THIN_DARK 0.45    // 5. on colors darker than this (luma) the stroke counts without the test of its sides
#define XBRZ_TONE_RATIO 0.6    // 5, 6. a pixel has E's tone when closer to E than this ratio of its distance to other colors
#define XBRZ_NOTCH 45.0        // 6. the notch's diagonal limit is XBRZ_DIAG plus this
#define XBRZ_TIP 36.0          // 7. stripe ends stay square above this diagonal distance
#define XBRZ_AA_LINE 1.01      // 8. E lies between the colors: d(P1,E) + d(E,P2) up to this times d(P1,P2)
#define XBRZ_AA_OFF 1.2        // 8. three colors are on no ramp when the two short steps add up to more than this times the long one
#define XBRZ_AA_EDGE 40.0      // 8. the two colors differ by at least this
#define XBRZ_FAR_TONE 36.0     // 9. two colors that clearly differ: more than this apart
#define XBRZ_BLACK 0.15        // 10. a near-black outline is darker than this (luma)
#define XBRZ_BLACK_GAP 0.1     // 10. the outline is darker (luma) than E and the pixel closed by it by this much
#define XBRZ_STRONG 40.0       // 11. the contour past a 1-pixel stripe differs from it by at least this
#define XBRZ_GUARD 30.0        // 15. lone pixel test tolerance on strong edges (reference xBRZ)
#define XBRZ_GUARD_EDGE 64.0   // 15. a strong edge: the pixel differs from both corner colors by this much
#define XBRZ_GUARD_EDGE_L 54.0 // 15. the same for the L-shape test
#define XBRZ_TINT 20.0         // 16. the two colors beside the line differ by more than this
#define XBRZ_TINT_DARK 0.25    // 18. a near-black outline is darker than this (luma)
#define XBRZ_TINT_CONTOUR 0.36 // 18. a non-black dark contour is darker than this (luma)
#define XBRZ_TINT_GAP 0.20     // 18. and darker (luma) than both E and the other color by this much
#define XBRZ_BAND_FAR 20.0     // 30. the color past a band of three pixels or more differs from the pixel by this
#define XBRZ_BAND_FAR2 30.0    // 30. and past a band of two pixels by this
#define eq(a,b)  (a == b)
#define neq(a,b) (a != b)

// the ring of pixels two steps from E (the 5x5 window without its corners), read lazily when needed
vec3 N_m1_m2, N_p0_m2, N_p1_m2, N_m2_m1, N_p2_m1, N_m2_p0, N_p2_p0, N_m2_p1, N_p2_p1, N_m1_p2, N_p0_p2, N_p1_p2;
bool gHaveRing5x5;
float tolSq, diagSq;
@include "color.inc"

#define PY(x, y) toYCbCr(P(x, y))

#define at5x5(coord, o) PY((o).x, (o).y)

void ensureRing5x5(vec2 coord)
{
  if (gHaveRing5x5) return;
  N_m1_m2 = PY(-1., -2.);
  N_p0_m2 = PY( 0., -2.);
  N_p1_m2 = PY( 1., -2.);
  N_m2_m1 = PY(-2., -1.);
  N_p2_m1 = PY( 2., -1.);
  N_m2_p0 = PY(-2.,  0.);
  N_p2_p0 = PY( 2.,  0.);
  N_m2_p1 = PY(-2.,  1.);
  N_p2_p1 = PY( 2.,  1.);
  N_m1_p2 = PY(-1.,  2.);
  N_p0_p2 = PY( 0.,  2.);
  N_p1_p2 = PY( 1.,  2.);
  gHaveRing5x5 = true;
}

// the pixel at offset o (components -1, 0 or 1) of the 3x3
vec3 at3x3(vec2 o, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I)
{
  if (o.y < -0.5)
    return o.x < -0.5 ? A : (o.x > 0.5 ? C : B);
  if (o.y > 0.5)
    return o.x < -0.5 ? G : (o.x > 0.5 ? I : H);
  return o.x < -0.5 ? D : (o.x > 0.5 ? F : E);
}

vec3 atRing(vec2 coord, vec2 o, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I)
{
  float ax = abs(o.x), ay = abs(o.y);
  if (ax < 1.5 && ay < 1.5)
    return at3x3(o, A, B, C, D, E, F, G, H, I);
  if (gHaveRing5x5 && ax < 2.5 && ay < 2.5 && (ax + ay) < 3.5)
  {
    if (o.y < -1.5) return o.x < -0.5 ? N_m1_m2 : (o.x > 0.5 ? N_p1_m2 : N_p0_m2);
    if (o.y >  1.5) return o.x < -0.5 ? N_m1_p2 : (o.x > 0.5 ? N_p1_p2 : N_p0_p2);
    if (o.x < -1.5) return o.y < -0.5 ? N_m2_m1 : (o.y > 0.5 ? N_m2_p1 : N_m2_p0);
    return o.y < -0.5 ? N_p2_m1 : (o.y > 0.5 ? N_p2_p1 : N_p2_p0);
  }
  return PY(o.x, o.y);
}

bool alike(vec3 a, vec3 b) { return withinEqY255(a, b, XBRZ_ALIKE); }

// D4-invariant tie-breaker when two candidate neighbor distances are equal within TIE_EPS:
// breaks exact ties by color order (Y, Cb, Cr) so rotations and reflections pick the same color.
float pickSecond(float d1, float d2, vec3 c1, vec3 c2)
{
  if (d1 + TIE_EPS < d2) return 0.0;
  if (d2 + TIE_EPS < d1) return 1.0;
  if (abs(c1.x - c2.x) > SAFE_EPS) return float(c2.x < c1.x);
  if (abs(c1.y - c2.y) > SAFE_EPS) return float(c2.y < c1.y);
  return float(c2.z < c1.z);
}

// The distance is symmetric, and below the two pixels of each distance (and of alike and IsPixEqual) are
// written in one fixed order (A to I, then the ring of pixels two steps away), so the compiler computes
// each distance only once.
bool IsPixEqual(vec3 pixA, vec3 pixB)
{
  return distSqY(pixA, pixB) < tolSq;
}

// 15. Lone pixel and L-shape tests on strong edges: the tolerance of xBRZ's lone pixel test and L-shape
// test in the blend decisions; edge is how much E differs from the closer corner color, and edgeLimit
// how much that must be (XBRZ_GUARD_EDGE or XBRZ_GUARD_EDGE_L) for the reference tolerance to apply
bool equalOnEdge(vec3 pixA, vec3 pixB, float edge, float edgeLimit)
{
  return distSqY(pixA, pixB) < (XBRZ_MINC > 0.0 && edge * 255.0 >= edgeLimit ? SQ255(XBRZ_GUARD) : tolSq);
}

// xBRZ's test of whether a corner (blend type own) is cut, in the corner's own frame: c2 is the diagonal
// pixel of the corner and c0 to c4 run around it (for the bottom-right corner G H I F C), and nbr0 and
// nbr4 are the blend types of the two corners beside it, nbr0 the one on the c4 side and nbr4 the one on
// the c0 side (for the bottom-right corner, the top-right and bottom-left corners). A dominant corner is always
// cut. A normal one is not cut when the lone pixel test fails (the corner beside it on the c4 side is cut
// and E differs from c0, or the corner on the c0 side is cut and E differs from c4) or when the L-shape
// test holds (c0 to c4 are one color around the corner pixel c2, which E does not share)
bool cornerCut(int own, int nbr0, int nbr4, float edge, vec3 E, vec3 c0, vec3 c1, vec3 c2, vec3 c3, vec3 c4)
{
  if (own == BLEND_DOMINANT)
    return true;
  if (own != BLEND_NORMAL)
    return false;
  bool lone0 = nbr0 != BLEND_NONE && !equalOnEdge(E, c0, edge, XBRZ_GUARD_EDGE);
  if (lone0)
    return false;
  bool lone4 = nbr4 != BLEND_NONE && !equalOnEdge(c4, E, edge, XBRZ_GUARD_EDGE);
  if (lone4)
    return false;
  bool lShape = equalOnEdge(c0, c1, edge, XBRZ_GUARD_EDGE_L) && equalOnEdge(c1, c2, edge, XBRZ_GUARD_EDGE_L) &&
                equalOnEdge(c3, c2, edge, XBRZ_GUARD_EDGE_L) && equalOnEdge(c4, c3, edge, XBRZ_GUARD_EDGE_L) &&
                !equalOnEdge(E, c2, edge, XBRZ_GUARD_EDGE_L);
  return !lShape;
}

@include "pass0_lines.inc"

// ============================================================================================
// 1. Minimum contrast
// ============================================================================================
// a corner whose two colors (E and its closer candidate) differ by less than XBRZ_MINC stays square;
// one up to XBRZ_HYST below the limit is kept but marked weak afterwards (weakCorners)
vec4 minimumContrast(vec4 res, vec4 contrast, vec4 keep, out vec4 weak)
{
  weak = vec4(0.0);
  if (XBRZ_MINC > 0.0)
  {
    weak = keep * vec4(lessThan(contrast, vec4(XBRZ_MINC)));
    res *= keep;
  }
  return res;
}

// a weak corner that is still cut after rules 2 to 7 gets blend type 3: the resolve pass rounds it
// only where the same corner of both neighbours along the cut is rounded
vec4 weakCorners(vec4 res, vec4 weak)
{
  weak *= vec4(greaterThan(BLEND(res), vec4(0.0)));
  return res + weak * (3.0 - BLEND(res));
}

@include "pass0_diag.inc"

@include "pass0_aa_walls.inc"

// ============================================================================================
// The corners of E, written once in one frame
// ============================================================================================
// Computes line blend flags for a cut corner; lineTests runs only when cornerCut passes.
float xbrzCorner(int own, int nbr0, int nbr4, float edge, float pairDSq,
                 vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I,
                 vec2 coord, vec2 altSOff, vec2 altTOff)
{
  if (!cornerCut(own, nbr0, nbr4, edge, E, G, H, I, F, C))
    return 0.0;
  bool needSh = neq(E, G) && neq(D, G);
  bool needSt = neq(E, C) && neq(B, C);
  float r = 4.0;
  if (!needSh && !needSt)
    return r;
  vec2 line = lineTestsLazy(F, G, H, C, E, pairDSq, needSh, needSt, coord, altSOff, altTOff);
  if (needSh) r += line.x;
  if (needSt) r += line.y;
  return r;
}

struct Win
{
  vec3 A, B, C, D, E, F, G, H, I;
  vec3 m1_m2, p0_m2, p1_m2, m2_m1, p2_m1, m2_p0, p2_p0, m2_p1, p2_p1, m1_p2, p0_p2, p1_p2;
  vec4 dE, pairSq;
};

Win turn(Win o)
{
  return Win(o.C, o.F, o.I, o.B, o.E, o.H, o.A, o.D, o.G,
             o.p2_m1, o.p2_p0, o.p2_p1, o.p1_m2, o.p1_p2, o.p0_m2, o.p0_p2, o.m1_m2, o.m1_p2, o.m2_m1, o.m2_p0, o.m2_p1,
             o.dE.yzwx, o.pairSq.yzwx);
}

@include "pass0_strokes.inc"

void main()
{
  //---------------------------------------
  // Input Pixel Mapping:  -|x|x|x|-
  //                       x|A|B|C|x
  //                       x|D|E|F|x
  //                       x|G|H|I|x
  //                       -|x|x|x|-

@PASS0_COORDS@

  // Read B, D and E as vec4 so their alpha (the point pass's decisions) is reused below without re-fetching
  vec4 tB = P4( 0.,-1.);
  vec4 tD = P4(-1., 0.);
  vec4 tE = P4( 0., 0.);
  vec3 B = tB.rgb, D = tD.rgb, E = tE.rgb;
  vec3 F = P( 1., 0.);
  vec3 H = P( 0., 1.);

  // fast path: xBRZ blends a corner only where E differs from both pixels beside it, so where E equals
  // opposite side neighbours (D and F, or B and H) nothing is cut
  if ((eq(E, D) && eq(E, F)) || (eq(E, B) && eq(E, H)))
  {
    FRAG_OUT = vec4(0.0);
    return;
  }

  vec4 tA = P4(-1.,-1.);
  float ptA = floor(tA.a * 255.0 + 0.5), ptB = floor(tB.a * 255.0 + 0.5);
  float ptE = floor(tE.a * 255.0 + 0.5), ptD = floor(tD.a * 255.0 + 0.5);
  vec4 pts = vec4(floor(ptA / 64.0), mod(floor(ptB / 16.0), 4.0), mod(ptE, 4.0), mod(floor(ptD / 4.0), 4.0));
  vec2 ip = floor(coord * SRC_SIZE.xy);
  pts *= vec4(min(ip.x, ip.y) > 0.5, ip.y > 0.5, 1.0, ip.x > 0.5);
  if (dot(pts, vec4(1.0)) == 0.0)
  {
    FRAG_OUT = vec4(0.0);
    return;
  }

#if defined(GL_ES) && !defined(GL_FRAGMENT_PRECISION_HIGH)
  tolSq = max(SQ255(TOL_E), SAFE_EPS);
#else
  tolSq = SQ255(TOL_E);
#endif
  diagSq = SQ255(XBRZ_DIAG);

  // pre-convert the 5x5 neighborhood once to linear YCbCr so every downstream color comparison is a pure dot()
  vec3 A = toYCbCr(tA.rgb);
  B = toYCbCr(B);
  vec3 C = PY( 1.,-1.);
  D = toYCbCr(D);
  E = toYCbCr(E);
  F = toYCbCr(F);
  vec3 G = PY(-1., 1.);
  H = toYCbCr(H);
  vec3 I = PY( 1., 1.);
  gHaveRing5x5 = false;

  // ============================================================================================
  // xBRZ: the reference decisions (only the line tests use DistShape and toneLine, rule 9)
  // ============================================================================================
  ivec4 blendResult = ivec4(pts);

  vec4 res = vec4(blendResult);

  vec4 dE4Sq = vec4(distSqY(B, E), distSqY(D, E), distSqY(E, F), distSqY(E, H));
  vec4 dE4 = sqrt(dE4Sq);
  float dEB = dE4.x, dED = dE4.y, dEF = dE4.z, dEH = dE4.w;
  vec4 pairSq = vec4(distSqY(B, D), distSqY(B, F), distSqY(F, H), distSqY(D, H));

  // Pre-filter adjacent corners by rule 1's drop threshold (XBRZ_MINC - XBRZ_HYST) before cornerCut
  // ONLY for strong, coherent 2-color corners (contrast >= 64, pair <= 40) such as text/outlines over
  // shaded backgrounds; 3-color junctions and textured shading keep full lone0/lone4 protection.
  vec4 contrast = vec4(0.0);
  vec4 keep1 = vec4(1.0);
  vec4 strongClean = vec4(0.0);
  if (XBRZ_MINC > 0.0)
  {
    contrast = vec4(min(dED, dEB), min(dEB, dEF), min(dEF, dEH), min(dEH, dED)) * 255.0;
    keep1 = vec4(greaterThanEqual(contrast, vec4(XBRZ_MINC - XBRZ_HYST)));
    strongClean = vec4(greaterThanEqual(contrast, vec4(XBRZ_GUARD_EDGE)))
                * vec4(lessThanEqual(pairSq, vec4(SQ255(40.0))));
  }
  ivec4 nbrBlend = blendResult * ivec4(keep1);

  if (blendResult.z >= BLEND_NORMAL) { ivec4 nb = strongClean.z > 0.5 ? nbrBlend : blendResult; res.z += xbrzCorner(blendResult.z, nb.y, nb.w, min(dEF, dEH), pairSq.z, B, C, D, E, F, G, H, I, coord, vec2(-1.,  2.), vec2( 2., -1.)); }
  if (blendResult.w >= BLEND_NORMAL) { ivec4 nb = strongClean.w > 0.5 ? nbrBlend : blendResult; res.w += xbrzCorner(blendResult.w, nb.z, nb.x, min(dEH, dED), pairSq.w, F, I, B, E, H, A, D, G, coord, vec2(-2., -1.), vec2( 1.,  2.)); }
  if (blendResult.x >= BLEND_NORMAL) { ivec4 nb = strongClean.x > 0.5 ? nbrBlend : blendResult; res.x += xbrzCorner(blendResult.x, nb.w, nb.y, min(dED, dEB), pairSq.x, H, G, F, E, D, C, B, A, coord, vec2( 1., -2.), vec2(-2.,  1.)); }
  if (blendResult.y >= BLEND_NORMAL) { ivec4 nb = strongClean.y > 0.5 ? nbrBlend : blendResult; res.y += xbrzCorner(blendResult.y, nb.x, nb.z, min(dEB, dEF), pairSq.y, D, A, H, E, B, I, F, C, coord, vec2( 2.,  1.), vec2(-1., -2.)); }

  vec4 second = vec4(pickSecond(dED, dEB, D, B), pickSecond(dEB, dEF, B, F), pickSecond(dEF, dEH, F, H), pickSecond(dEH, dED, H, D));
  res += 8.0 * second * vec4(greaterThan(blendResult, ivec4(0)));

  // ============================================================================================
  // the rules, in order
  // ============================================================================================
  vec4 xbrz = res;
  vec4 weak;
  res = minimumContrast(res, contrast, keep1, weak);                            // 1
  vec4 cutXbrz = vec4(greaterThan(BLEND(xbrz), vec4(0.0)));
  vec4 low30 = cutXbrz * vec4(lessThan(contrast, vec4(XBRZ_MINC)));
  vec4 band30Lo = vec4(0.0);
  vec4 ring30 = vec4(0.0);
  if (XBRZ_MINC > 0.0 && dot(low30, vec4(1.0)) > 0.0)
  {
    band30Lo = diagonalBands(xbrz, low30, coord, A, B, C, D, E, F, G, H, I);   // 30 (low contrast)
    ring30 = low30 * max(vec4(ringBand(B, D, A, E), ringBand(B, F, C, E), ringBand(F, H, I, E), ringBand(H, D, G, E)),
                         vec4(ringOutBand(E, C, G, I, B, D), ringOutBand(E, A, I, G, B, F), ringOutBand(E, C, G, A, F, H), ringOutBand(E, A, I, C, H, D)));
  }
  vec4 rescue30 = max(band30Lo, ring30);
  res = mix(res, xbrz, rescue30);
  weak *= 1.0 - rescue30;
  res = largerWindowLines(res, coord, A, B, C, D, E, F, G, H, I, xbrz, low30 * (1.0 - rescue30), weak);  // 11
  if (dot(res, vec4(1.0)) == 0.0)
  {
    FRAG_OUT = vec4(0.0);
    return;
  }
  ensureRing5x5(coord);
  res = diagonalRules(res, coord, A, B, C, D, E, F, G, H, I, pairSq, dE4Sq, dEB, dED, dEF, dEH);  // 2 to 7
  res = weakCorners(res, weak);                                                 // 1, weak corners
  res = lineThroughAA(res, xbrz, contrast, B, D, F, H, pairSq, dEB, dED, dEF, dEH);  // 8
  res = closedPixel(res, A, B, C, D, E, F, G, H, I);                            // 10
  res = tilesBetweenWalls(res, coord, A, B, C, D, E, F, G, H, I);               // 13
  res = lineInOtherColor(res, coord, A, B, C, D, E, F, G, H, I, pairSq, dE4Sq, dEB, dED, dEF, dEH);  // 16, 18
  if (CRISP_RULES)                                                              // 32 & 33
  {
    vec4 eqPair = vec4(float(eq(B, D)), float(eq(B, F)), float(eq(F, H)), float(eq(H, D)));
    vec4 flankAny = vec4(float(eq(D, G) || eq(B, C)), float(eq(B, A) || eq(F, I)),
                         float(eq(F, C) || eq(H, G)), float(eq(H, I) || eq(D, A)));
    vec4 oppMax = max(vec4(dEH, dED, dEB, dEF), vec4(dEF, dEH, dED, dEB));
    vec4 ok3233 = max(1.0 - FLAG(res, BIT_LINE), vec4(lessThan(oppMax * 255.0, vec4(30.0))));
    vec4 r32gate = vec4(greaterThan(BLEND(res), vec4(0.0))) * eqPair * flankAny * ok3233
                 * vec4(greaterThanEqual(contrast, vec4(64.0)));
    if (dot(r32gate, vec4(1.0)) > 0.0)
    {
      Win w = Win(A, B, C, D, E, F, G, H, I, N_m1_m2, N_p0_m2, N_p1_m2, N_m2_m1, N_p2_m1, N_m2_p0, N_p2_p0, N_m2_p1, N_p2_p1, N_m1_p2, N_p0_p2, N_p1_p2,
                  vec4(dEB, dEF, dEH, dED), pairSq);
      vec4 r33 = res;
      if (r32gate.z > 0.5) { r33.z = holeInStroke(w, res.z); res.z = r33.z + lonePixelRedone(w, r33, blendResult); }
      if (r32gate.w + r32gate.x + r32gate.y > 0.5)
      {
        w = turn(w);
        if (r32gate.w > 0.5) { r33.w = holeInStroke(w, res.w); res.w = r33.w + lonePixelRedone(w, r33.yzwx, blendResult.yzwx); }
        if (r32gate.x + r32gate.y > 0.5)
        {
          w = turn(w);
          if (r32gate.x > 0.5) { r33.x = holeInStroke(w, res.x); res.x = r33.x + lonePixelRedone(w, r33.zwxy, blendResult.zwxy); }
          if (r32gate.y > 0.5)
          {
            w = turn(w);
            r33.y = holeInStroke(w, res.y); res.y = r33.y + lonePixelRedone(w, r33.wxyz, blendResult.wxyz);
          }
        }
      }
    }
  }
  res = mix(res, xbrz, band30Lo);                                               // 30, the band wins over the rules above
  FRAG_OUT = res / 255.0;
}
