@include "header_short.inc"
@include "license.inc"

// Pass 1 of xbrz-crisp (@BACKEND_LABEL@)
@STAGE_PASS1@

const float INV_SQRT2 = 0.7071067811865475;

#if __VERSION__ < 300
@include "bit_defs.inc"
#endif
#define XBRZ_TIPK 0.1  // 23. a loose pixel's tip: the cut line moves out by this

// Exact C1 signed distance to the corner chip outside a circular arc of radius r centered at (c, c).
// Exact D4-symmetric anisotropic scaling into output-pixel space (sc.x, sc.y) with zero AA bleed along flat walls.
float sdCornerArc(float cpx, float cpy, float c, float r, vec2 sc, float scA)
{
  float dx = cpx - c, dy = cpy - c;
  float u = min(dx, dy);
  float p = step(0.0, u);
  float vy = max(cpx, cpy) - mix(0.5, c, p);
  float len = sqrt(u * u + vy * vy);
  float dSrc = (2.0 * p - 1.0) * len - p * r;
  float nx = mix(step(dy, dx), dx, p);
  float ny = mix(step(dx, dy), dy, p);
  float gx = nx * sc.y, gy = ny * sc.x;
  float g2 = gx * gx + gy * gy;
  float nLen = p > 0.5 ? len : (dx == dy ? 1.4142135623730951 : 1.0);
  float invG = g2 > 1e-8 ? nLen * inversesqrt(g2) : 1.0 / max(sc.x, sc.y);
  return dSrc * (scA * 1.4142135623730951) * invG;
}

// Unified exact C1 strictly convex quadratic y(t) = 0.5 - (k + c2*t)*t, t = clamp(cpx + 0.5, 0, 1):
//   (k=0.0,  c2=0.5)   : flat (0) -> 45-deg (-1)  [BIT_ARC21, BIT_ARC45_H/V]
//   (k=0.25, c2=0.25)  : 3:1/4:1 (-0.25) -> 45-deg (-0.75) [BIT_KNEE21]
//   (k=0.0,  c2=1/6)   : flat (0) -> 3:1 (-1/3) thin sliver [BIT_ARC31]
float sdQuad(float cpx, float cpy, float k, float c2, vec2 sc, float scA)
{
  float tv = clamp(cpx + 0.5, 0.0, 1.0);
  float yc = 0.5 - (k + c2 * tv) * tv;
  float sl = k + 2.0 * c2 * tv;
  return (cpy - yc) * scA * inversesqrt((sl * sc.y) * (sl * sc.y) + sc.x * sc.x);
}

void main()
{
  //---------------------------------------
  // Input Pixel Mapping: -|B|-
  //                      D|E|F
  //                      -|H|-

@PASS1_COORDS@

  vec4 rawInfo = INFO_CENTER;

  // most output pixels have no corner to blend, and only need these two reads
  if (dot(rawInfo, vec4(1.0)) < 0.5 / 255.0)
  {
    FRAG_OUT = vec4(P_CENTER, 1.0);
    return;
  }

@PASS1_POS@
  // Vectorized exact signed distance (pre-scaled by INV_SQRT2) for all 4 corners in canonical BR frame
  vec4 px = vec4(-pos.x, -pos.y,  pos.x,  pos.y);
  vec4 py = vec4(-pos.y,  pos.x,  pos.y, -pos.x);
  vec4 pSum = px + py;

  // Coherent early-out for plain/45-deg pixels (all channels < 16): no 2:1/3:1/4:1/arc45/arc21 possible
  bool hasHiFlags = any(greaterThan(rawInfo, vec4(15.5 / 255.0)));
  if (!hasHiFlags)
  {
    vec4 d45 = (pSum - 0.5) * scK.x;
    MP vec4 isC = vec4(greaterThan(rawInfo, vec4(0.0)));
    MP vec4 t45 = isC * clamp(d45 + 0.5, 0.0, 1.0);
    if (dot(t45, vec4(1.0)) <= 0.0057)
    {
      FRAG_OUT = vec4(P_CENTER, 1.0);
      return;
    }
    // Pure 45-deg line fast path (~40% of non-zero pixels): skips tip, sh/st, longL, and all C1 curves
#if __VERSION__ >= 300
    uvec4 iw45 = uvec4(rawInfo * 255.0 + 0.5);
    bool isPure45 = all(equal(iw45 & uvec4(4u), uvec4(notEqual(iw45, uvec4(0u))) * 4u));
#else
    vec4 info45 = floor(rawInfo * 255.0 + 0.5);
    bool isPure45 = dot(isC * (1.0 - FLAG(info45, BIT_LINE)), vec4(1.0)) < 0.5;
#endif
    if (isPure45)
    {
      MP vec4 ratios = t45 * t45 * (3.0 - 2.0 * t45);
      MP float sumR = dot(ratios, vec4(1.0));
      if (sumR <= 1e-4)
      {
        FRAG_OUT = vec4(P_CENTER, 1.0);
        return;
      }
      vec4 d = d45;
#if __VERSION__ >= 300
      MP vec4 secondPix = vec4((iw45 >> 3u) & 1u);
#else
      MP vec4 secondPix = FLAG(info45, BIT_SEC);
#endif
@include "pass1_blend.inc"
    }
  }

  // info Mapping: x|y|
  //               w|z|
#if __VERSION__ >= 300
  uvec4 iw = uvec4(rawInfo * 255.0 + 0.5);
  uvec4 blU = iw & 3u;
  MP vec4 isCut = vec4(notEqual(blU, uvec4(0u)));
  MP vec4 doLineBlend = vec4((iw >> 2u) & 1u);
  MP vec4 isTip = vec4(equal(blU, uvec4(3u)));
#else
  vec4 info = floor(rawInfo * 255.0 + 0.5);
  vec4 blendResult = BLEND(info);
  vec4 isCut = vec4(greaterThan(blendResult, vec4(0.0)));
  vec4 doLineBlend = FLAG(info, BIT_LINE);
  vec4 isTip = vec4(equal(blendResult, vec4(3.0)));
#endif

  MP vec4 isPlain = isCut * (1.0 - doLineBlend);
  MP vec4 isJoin21 = vec4(0.0);
  if (hasHiFlags && dot(isPlain, vec4(1.0)) > 0.5)
  {
#if __VERSION__ >= 300
    isJoin21 = vec4(equal(iw & uvec4(39u), uvec4(33u)));
#else
    if (any(greaterThan(info, vec4(31.5))))
      isJoin21 = isPlain * vec4(lessThan(blendResult, vec4(1.5))) * FLAG(info, BIT_ARC45);
#endif
  }
  vec4 dPlain = mix(mix(vec4(INV_SQRT2), vec4(INV_SQRT2 * (1.0 + XBRZ_TIPK)), isTip), vec4(0.0), isJoin21);
  vec4 d = (pSum - mix(dPlain, vec4(0.5), doLineBlend)) * scK.x;
  MP vec4 haveShallowLine = vec4(0.0);
  MP vec4 haveSteepLine = vec4(0.0);
#if __VERSION__ >= 300
  if (hasHiFlags && any(notEqual(iw & uvec4(80u), uvec4(0u))))
  {
    haveShallowLine = vec4((iw >> 4u) & 1u);
    haveSteepLine = vec4((iw >> 6u) & 1u);
#else
  if (hasHiFlags)
  {
    haveShallowLine = FLAG(info, BIT_SHALLOW);
    haveSteepLine = FLAG(info, BIT_STEEP);
    if (dot(doLineBlend * (haveShallowLine + haveSteepLine), vec4(1.0)) > 0.0)
#endif
    {
      vec4 dSh = (px + 2.0 * py - 0.5) * scK.yzyz;
      vec4 dSt = (2.0 * px + py - 0.5) * scK.zyzy;
      vec4 dLine = mix(mix(d, dSh, haveShallowLine),
                       mix(dSt, max(dSh, dSt), haveShallowLine),
                       haveSteepLine);
      d = mix(d, dLine, doLineBlend);
#if __VERSION__ >= 300
      if (any(notEqual((iw >> 5u) & 1u, (iw >> 7u) & 1u)))
      {
        MP vec4 longL = vec4(((iw >> 5u) & 1u) | (((iw >> 7u) & 1u) << 1u));
        MP vec4 blendResult = vec4(blU);
#else
      if (any(greaterThan(info, vec4(31.5))))
      {
        vec4 longL = FLAG(info, BIT_LONG3) + 2.0 * FLAG(info, BIT_LONG4);
#endif
        MP vec4 isLong = isCut * doLineBlend * min(haveShallowLine + haveSteepLine, vec4(1.0))
                       * vec4(greaterThan(longL, vec4(0.0))) * vec4(lessThan(longL, vec4(2.5)));
        if (dot(isLong, vec4(1.0)) > 0.0)
        {
          float sx2 = scale.x * scale.x, sy2 = scale.y * scale.y;
          vec4 shiftA = vec4(equal(blendResult, vec4(2.0)));
          vec4 ox = (0.5 + shiftA) * haveShallowLine;
          vec4 oy = (0.5 + shiftA) * (1.0 - haveShallowLine);
          vec4 dx = 1.0 + haveShallowLine * (1.0 + longL);
          vec4 dy = 1.0 + haveSteepLine * (1.0 + longL);
          vec4 scX2 = vec4(sx2, sy2, sx2, sy2);
          vec4 scY2 = vec4(sy2, sx2, sy2, sx2);
          vec4 dLong = scArea * ((px - ox) * dy + (py - oy) * dx) * inversesqrt(dx * dx * scX2 + dy * dy * scY2);
          d = mix(d, dLong, isLong);
        }
      }
    }
  }

  // Exact smoothstep(-INV_SQRT2, INV_SQRT2, d_raw): d is already multiplied by INV_SQRT2.
  MP vec4 t = isCut * clamp(d + 0.5, 0.0, 1.0);
  // Unified C1 quadratic curves (all have word > 127.5): BIT_ARC21, BIT_KNEE21, BIT_ARC31, BIT_ARC45_H/V.
  bool mayParab = hasHiFlags && any(greaterThan(rawInfo, vec4(127.5 / 255.0)));
  MP vec4 actParab = vec4(0.0);
  MP vec4 parabH = vec4(0.0);
  MP vec4 parabK = vec4(0.0);
  MP vec4 parabC2 = vec4(0.0);
  MP float nParab = 0.0;
  if (mayParab)
  {
#if __VERSION__ >= 300
    MP vec4 isBl1 = vec4(equal(blU, uvec4(1u)));
    MP vec4 isBl2 = vec4(equal(blU, uvec4(2u)));
    MP vec4 isNoSlp = vec4(equal(iw & uvec4(80u), uvec4(0u)));
    MP vec4 has164 = vec4(equal(iw & uvec4(164u), uvec4(164u)));
    MP vec4 act21 = (1.0 - isNoSlp) * isBl1 * has164 * vec4(greaterThan(d, vec4(-1.0)));
    MP vec4 actKn21 = (1.0 - isNoSlp) * isBl2 * has164 * vec4(greaterThan(d, vec4(-1.0)));
    MP vec4 actArc31 = (1.0 - isNoSlp) * isTip * has164;
    MP vec4 act45H = isNoSlp * vec4(equal(iw & uvec4(164u), uvec4(132u)));
    MP vec4 act45V = isNoSlp * has164;
#else
    MP vec4 isBl1 = vec4(equal(blendResult, vec4(1.0)));
    MP vec4 isBl2 = vec4(equal(blendResult, vec4(2.0)));
    MP vec4 isNoSlp = (1.0 - haveShallowLine) * (1.0 - haveSteepLine);
    MP vec4 fL3 = FLAG(info, BIT_LONG3), fL4 = FLAG(info, BIT_LONG4);
    MP vec4 has164 = doLineBlend * fL3 * fL4;
    MP vec4 act21 = (1.0 - isNoSlp) * isBl1 * has164 * vec4(greaterThan(d, vec4(-1.0)));
    MP vec4 actKn21 = (1.0 - isNoSlp) * isBl2 * has164 * vec4(greaterThan(d, vec4(-1.0)));
    MP vec4 actArc31 = (1.0 - isNoSlp) * isTip * has164;
    MP vec4 act45H = isNoSlp * doLineBlend * (1.0 - fL3) * fL4;
    MP vec4 act45V = isNoSlp * has164;
#endif
    MP vec4 actP0 = act21 + act45H + act45V;
    actParab = actP0 + actKn21 + actArc31;
    parabH = (act21 + actKn21 + actArc31) * haveShallowLine + act45H;
    parabK = 0.25 * actKn21;
    parabC2 = 0.5 * actP0 + 0.25 * actKn21 + (1.0 / 6.0) * actArc31;
    nParab = dot(actParab, vec4(1.0));
  }
  if (dot(t, vec4(1.0)) <= 0.0057 && nParab < 0.5)
  {
    FRAG_OUT = vec4(P_CENTER, 1.0);
    return;
  }

  // Zero-neighbor-fetch C1 curves on surviving corners only:
  MP vec4 isSurv = vec4(greaterThan(t, vec4(0.0)));
  MP vec4 act45 = vec4(0.0);
  if (hasHiFlags)
  {
#if __VERSION__ >= 300
    act45 = isSurv * vec4(equal(iw & uvec4(244u), uvec4(36u)));
#else
    if (any(greaterThan(info, vec4(31.5))))
      act45 = isSurv * doLineBlend * (1.0 - haveShallowLine) * (1.0 - haveSteepLine) * FLAG(info, BIT_ARC45) * (1.0 - FLAG(info, BIT_LONG4));
#endif
  }
  MP vec4 actBoth = isSurv * doLineBlend * haveShallowLine * haveSteepLine;
  MP vec4 actArc = isSurv * isPlain + act45 + actBoth;
  MP float nArc = dot(actArc, vec4(1.0));
  if (nArc > 0.0)
  {
    MP vec4 actJoin = isSurv * isJoin21;
    MP vec4 rArc = mix(mix(mix(mix(vec4(1.0 - INV_SQRT2), vec4(1.0 - INV_SQRT2 * (1.0 + XBRZ_TIPK)), isTip), vec4(0.5), act45), vec4(1.0), actBoth), vec4(2.23606798), actJoin);
    MP vec4 cArc = mix(vec4(0.5) - rArc, vec4(-1.5), actJoin);
    if (nArc < 1.5)
    {
      bool isH = dot(vec4(1.0, 0.0, 1.0, 0.0), actArc) > 0.5;
      vec2 sc = isH ? scale : scale.yx;
      float d1 = sdCornerArc(dot(px, actArc), dot(py, actArc), dot(cArc, actArc), dot(rArc, actArc), sc, scArea);
      d = mix(d, vec4(d1), actArc);
    }
    else
    {
      vec2 sc_x = scale, sc_y = scale.yx;
      if (actArc.x > 0.5) d.x = sdCornerArc(px.x, py.x, cArc.x, rArc.x, sc_x, scArea);
      if (actArc.y > 0.5) d.y = sdCornerArc(px.y, py.y, cArc.y, rArc.y, sc_y, scArea);
      if (actArc.z > 0.5) d.z = sdCornerArc(px.z, py.z, cArc.z, rArc.z, sc_x, scArea);
      if (actArc.w > 0.5) d.w = sdCornerArc(px.w, py.w, cArc.w, rArc.w, sc_y, scArea);
    }
    t = isCut * clamp(d + 0.5, 0.0, 1.0);
  }
  if (nParab > 0.0)
  {
    if (nParab < 1.5)
    {
      bool isSh = dot(parabH, actParab) > 0.5;
      float cpx = dot(isSh ? px : py, actParab);
      float cpy = dot(isSh ? py : px, actParab);
      bool isH = dot(vec4(1.0, 0.0, 1.0, 0.0), actParab) > 0.5;
      vec2 sc = (isH == isSh) ? scale : scale.yx;
      float d1 = sdQuad(cpx, cpy, dot(parabK, actParab), dot(parabC2, actParab), sc, scArea);
      d = mix(d, vec4(d1), actParab);
    }
    else
    {
      vec2 sc_x = scale, sc_y = scale.yx;
      if (actParab.x > 0.5) d.x = parabH.x > 0.5 ? sdQuad(px.x, py.x, parabK.x, parabC2.x, sc_x, scArea) : sdQuad(py.x, px.x, parabK.x, parabC2.x, sc_y, scArea);
      if (actParab.y > 0.5) d.y = parabH.y > 0.5 ? sdQuad(px.y, py.y, parabK.y, parabC2.y, sc_y, scArea) : sdQuad(py.y, px.y, parabK.y, parabC2.y, sc_x, scArea);
      if (actParab.z > 0.5) d.z = parabH.z > 0.5 ? sdQuad(px.z, py.z, parabK.z, parabC2.z, sc_x, scArea) : sdQuad(py.z, px.z, parabK.z, parabC2.z, sc_y, scArea);
      if (actParab.w > 0.5) d.w = parabH.w > 0.5 ? sdQuad(px.w, py.w, parabK.w, parabC2.w, sc_y, scArea) : sdQuad(py.w, px.w, parabK.w, parabC2.w, sc_x, scArea);
    }
    t = isCut * clamp(d + 0.5, 0.0, 1.0);
  }

  MP vec4 ratios = t * t * (3.0 - 2.0 * t);

  // ============================================================================================
  // xBRZ: drawing the corners (0, 90, 180, 270 degrees); neighbor color is fetched only when ratio > 0
  // ============================================================================================
  MP float sumR = dot(ratios, vec4(1.0));
  if (sumR <= 1e-4)
  {
    FRAG_OUT = vec4(P_CENTER, 1.0);
    return;
  }
#if __VERSION__ >= 300
  MP vec4 secondPix = vec4((iw >> 3u) & 1u);
#else
  MP vec4 secondPix = FLAG(info, BIT_SEC);
#endif
@include "pass1_blend.inc"
}
