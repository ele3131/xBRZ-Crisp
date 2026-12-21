// Decision-word bit layout (0..255 per corner: x = TL, y = TR, z = BR, w = BL):
//   bits 0..1 (BLEND): 0 = none (or resolve->match tombstone when >= 128), 1 = normal (all non-weak pass0 cuts), 2 = thin sliver R14 (resolve+), 3 = weak (pass0) / small tip R23/R40 (resolve+)
//   bit  2 (  4.0): BIT_LINE        - line blend (45-deg unless BIT_SHALLOW or BIT_STEEP is also set); on tombstone: pass0 BIT_LINE (non-weak only)
//   bit  3 (  8.0): BIT_SEC         - blend with second candidate neighbor (B, F, H, D instead of D, B, F, H)
//   bit  4 ( 16.0): BIT_SHALLOW     - shallow 2:1 (or 3:1 / 4:1 with BIT_LONG3 / BIT_LONG4)
//   bit  5 ( 32.0): BIT_TONE (pass0) / BIT_LONG3 (3:1) / BIT_ARC45 (match->pass1) / BIT_TOMB_ACTIVE (resolve->match: tombstone p0ActiveCut, or live 45-deg secFlipped / plain w0_LINE)
//   bit  6 ( 64.0): BIT_STEEP       - steep 2:1 (or 3:1 / 4:1 with BIT_LONG3 / BIT_LONG4)
//   bit  7 (128.0): BIT_BLOCKED (pass0) / BIT_LONG4 (4:1) / BIT_TOMB_CUT (resolve->match: tombstone cut4(w0), or live 45-deg w0_BLOCKED); 5+7 (160) on pure 2:1 = w0_BLOCKED (resolve->match) / BIT_ARC21 (match->pass1)
#define BIT_LINE        4.0
#define BIT_SEC         8.0
#define BIT_SHALLOW     16.0
#define BIT_TONE        32.0
#define BIT_LONG3       32.0
#define BIT_ARC45       32.0
#define BIT_ARC45_H     128.0
#define BIT_ARC45_V     160.0
#define BIT_ARC31       129.0  // +1 (BLEND=3) + 128 on 3:1 thin sliver (BLEND=2, L3=1, L4=0): flat -> 3:1 C1 parabola
#define BIT_KNEE21      161.0  // +1 (BLEND=2) + 160 on pure 2:1: 3:1/4:1 -> 2:1 -> 45-deg C1 shoulder knee
#define BIT_TOMB_ACTIVE 32.0
#define BIT_ARC21       160.0
#define BIT_STEEP       64.0
#define BIT_BLOCKED     128.0
#define BIT_LONG4       128.0
#define BIT_TOMB_CUT    128.0

#define BLEND(r)   mod(r, 4.0)
#define FLAG(r, f) mod(floor((r) / (f)), 2.0)
