@include "bit_defs.inc"

// Generic BLEND > 0 predicate (valid in both pass0 and post-resolve schemas)
vec4 cut4(vec4 w) { return vec4(greaterThan(BLEND(w), vec4(0.0))); }

// ---- Schema pass0 (W0 / pre-resolve): BLEND is 0 (none), 1 (active), or 3 (weak); bit 7 = BIT_BLOCKED, bit 5 = BIT_TONE ----
vec4 p0ActiveCut(vec4 w) { return vec4(equal(BLEND(w), vec4(1.0))) * vec4(lessThan(w, vec4(BIT_BLOCKED))); }
vec4 p0CutNoWeak(vec4 w) { return vec4(equal(BLEND(w), vec4(1.0))); }
vec4 p0DrawsLine(vec4 w) { return p0ActiveCut(w) * FLAG(w, BIT_LINE); }
vec4 p0IsBlocked(vec4 w) { return step(BIT_BLOCKED, w); }
vec4 p0IsTone(vec4 w)    { return FLAG(w, BIT_TONE); }
vec4 p0IsLine45(vec4 w)  { return FLAG(w, BIT_LINE) * (1.0 - FLAG(w, BIT_SHALLOW)) * (1.0 - FLAG(w, BIT_STEEP)); }

// ---- Schema post-resolve (INFO / res): bit 5 = BIT_LONG3 / BIT_ARC45, bit 7 = BIT_LONG4, 5+7 = BIT_ARC21 ----
vec4 rDrawsLine(vec4 w)   { return cut4(w) * FLAG(w, BIT_LINE); }
vec4 rIsLine45(vec4 w)    { return FLAG(w, BIT_LINE) * vec4(lessThan(w, vec4(15.5))); }
vec4 rIsPure21(vec4 w)
{
#if __VERSION__ >= 300
  uvec4 u = uvec4(w + 0.5);
  uvec4 m = u & uvec4(244u);
  return vec4(notEqual(u & uvec4(3u), uvec4(0u))) * (vec4(equal(m, uvec4(20u))) + vec4(equal(m, uvec4(68u))));
#else
  return cut4(w) * FLAG(w, BIT_LINE) * abs(FLAG(w, BIT_SHALLOW) - FLAG(w, BIT_STEEP)) * (1.0 - FLAG(w, BIT_LONG3)) * (1.0 - FLAG(w, BIT_LONG4));
#endif
}

float wordPlain(bool sec)  { return sec ? (1.0 + BIT_SEC) : 1.0; }
float wordLine45(bool sec) { return sec ? (1.0 + BIT_LINE + BIT_SEC) : (1.0 + BIT_LINE); }

// ---- Schema resolve -> match provenance/tombstone helpers ----
vec4 tombActive(vec4 w) { return vec4(equal(BLEND(w), vec4(0.0))) * FLAG(w, BIT_TOMB_ACTIVE); }
vec4 tombLine(vec4 w)   { return vec4(equal(BLEND(w), vec4(0.0))) * FLAG(w, BIT_LINE); }
vec4 stripResolve(vec4 w)
{
#if __VERSION__ >= 300
  uvec4 u = uvec4(w + 0.5);
  uvec4 liveM = 0u - uvec4(notEqual(u & uvec4(3u), uvec4(0u)));
  uvec4 clrM  = 0u - (uvec4(equal(u & uvec4(80u), uvec4(0u))) | uvec4(equal(u & uvec4(160u), uvec4(160u))));
  return vec4((u & ~(clrM & uvec4(160u))) & liveM);
#else
  if (all(lessThan(w, vec4(31.5)))) return w;
  vec4 live = cut4(w);
  vec4 sh = FLAG(w, BIT_SHALLOW), st = FLAG(w, BIT_STEEP);
  vec4 noSlope = (1.0 - sh) * (1.0 - st);
  vec4 f32 = FLAG(w, BIT_LONG3), f128 = FLAG(w, BIT_LONG4);
  vec4 blk21 = abs(sh - st) * f32 * f128;
  return live * (w - noSlope * (32.0 * f32 + 128.0 * f128) - 160.0 * blk21);
#endif
}
vec4 stripResolveRaw(vec4 raw)
{
#if __VERSION__ >= 300
  return stripResolve(raw * 255.0);
#else
  return stripResolve(floor(raw * 255.0 + 0.5));
#endif
}
bool rawBlocked45(float rw)
{
  return rw >= 127.5 && BLEND(rw) > 0.5 && FLAG(rw, BIT_LINE) > 0.5
      && FLAG(rw, BIT_SHALLOW) + FLAG(rw, BIT_STEEP) < 0.5;
}
bool rawBlocked21(float rw)
{
  return rw >= 160.0 && BLEND(rw) > 0.5 && FLAG(rw, BIT_LINE) > 0.5
      && abs(FLAG(rw, BIT_SHALLOW) - FLAG(rw, BIT_STEEP)) > 0.5
      && FLAG(rw, BIT_LONG3) > 0.5;
}

