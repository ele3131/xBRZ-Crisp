// xBRZ crisp: xBRZ freescale that only rounds corners between clearly different colors.
//
// Standalone 5-pass Crisp shader (plain 4-pass xbrz-freescale-multipass is maintained separately in
// tools/plain/ and emitted by tools/make-multipass.py).
//
// xBRZ decides, for each corner of each pixel, whether to cut it and how (a corner piece, a 45-degree
// line, or a shallow or steep line). The rules below then change some of those decisions. Each rule
// has a section of the same number and name in the code. The point pass decides once, at each point where
// 4 pixels meet, which way xBRZ blends there (as xBRZ's own preprocessing does), pass 0 makes each pixel's
// decisions from those of its 4 points, the resolve pass, also once per game pixel, finishes the rules
// that need the neighbours' decisions and packs lossless pass-0 tombstones/provenance into its RGBA8 word,
// and the output pass (pass 1) only draws the corners.
// The match pass, between the resolve pass and pass 1, reads only the original image and resolve output
// (no pass0 sampler) and runs rules 26, 28, 38-45, 48 and 49 (rule 46 runs in the point pass).
//
// Pass-to-Rule Index:
//   point   (point.inc, point_checker46.inc)           : xBRZ 2x2 preprocessing, T-junction/dark-outline guards, Rules 31, 36, 46
//   pass0   (pass0.inc)                                : xBRZ corner decisions, Rules 1-11, 13, 15, 16, 18, 30, 32, 33
//   resolve (resolve.inc, resolve_steps14/junc20.inc)  : Rules 1 (weak), 2 (chain/meet), 9 (2nd), 14-15b (incl. convex-cap 3:1/4:1), 17, 19-21, 23, 24, 28, 29, 37 + lossless tombstone/provenance packing
//   match   (match.inc, match_r26/r28/junc/strokes.inc): Rules 26, 28-28b, 38-41, 42b, 43-45, 48, 49 + orphan-2:1/4-color-ARC45/swap/overlap/tunneling guards + C1 curve tags (ARC45, join21, ARC45_H/V, ARC21, KNEE21, ARC31)
//   pass1   (pass1.inc, pass1_blend.inc)               : Zero-neighbor-fetch output rasterization (45-deg, 2:1, 3:1, 4:1, small/thin, anisotropic C1 arcs incl. r=1.0 double-line & R=sqrt(5) join21, unified quadratic C1 curves, exact SDF union keepE)
//
// Decision-Word Bit Layout (0..255 per corner channel: x=TL, y=TR, z=BR, w=BL):
//   bits 0..1 (BLEND)  : 0 none (or resolve->match tombstone when >= 128) | 1 normal | 2 thin sliver R14 (resolve+) or KNEE21 (match->pass1) | 3 weak (pass0), small tip R23/R40 (plain), or BIT_ARC31 (match->pass1)
//   bit  2 (BIT_LINE)  :   4 = line blend (45-deg unless BIT_SHALLOW or BIT_STEEP is set)
//   bit  3 (BIT_SEC)   :   8 = blend with second candidate neighbor (B, F, H, D instead of D, B, F, H)
//   bit  4 (BIT_SHALLOW): 16 = shallow 2:1 (or 3:1 / 4:1 with BIT_LONG3 / BIT_LONG4)
//   bit  5 (BIT_TONE)  :  32 = pass0: hue-weighted-only line (R9) | resolve+: BIT_LONG3 (3:1 slope) | match->pass1: BIT_ARC45 on 45-deg (32), join21 C1 R=sqrt(5) arc on plain BLEND=1 (33/41), or BIT_ARC45_V with bit 7 (160)
//   bit  6 (BIT_STEEP) :  64 = steep 2:1 (or 3:1 / 4:1 with BIT_LONG3 / BIT_LONG4)
//   bit  7 (BIT_BLOCKED):128 = pass0: diagonal-limit blocked (R2) | resolve+: BIT_LONG4 (4:1 slope) | match->pass1 on 45-deg: BIT_ARC45_H (128) / V (160) | on 2:1/3:1 with bit 5: BIT_ARC21 (160) / KNEE21 (161) / ARC31 (BLEND=3, 160)
//
// 1. Minimum contrast (XBRZ_MINC): a corner whose two colors differ by less than XBRZ_MINC (x/255,
//    YCbCr distance) is left square, so low-contrast shading, dithering and textures (grass,
//    foliage, stone) keep their pixel detail, while outlines, text and sprites are smoothed as in
//    xBRZ. A corner up to 4 below the limit is weak: it is still rounded when the same corner of both
//    neighbours along its cut is rounded, or when a clean 2-color 2:1 weak corner pairs with a strong
//    same-slope 2:1 cut on the opposite corner, so a diagonal edge has no tooth where its contrast dips.
// 2. Diagonal limit (XBRZ_DIAG): a corner is blocked when the two colors on its diagonal (the colors
//    the cut would join) differ by more than XBRZ_DIAG, so a junction of three different colors is
//    not pulled into a fake diagonal (an idea from torcado's cleanEdge, MIT license).
//    Antialiasing ramps, where one of those colors sits between the pixel and the other one, use 92.
//    A corner is not blocked:
//    - on a shallow or steep line, unless it would cut a pixel with a lighter color, so dark
//      outlines, eyes and eyebrows keep their pixels;
//    - at the tip of a 1-pixel diagonal stripe, so the stripe runs on to the edge;
//    - between two close inner tones next to an outline darker than both, so the cut runs up to the
//      outline, which stays whole (not at the corner of a solid block, along a 1-pixel stripe or next
//      to a corner the artist already rounded with an antialiasing pixel).
//    A blocked corner whose blend color runs straight on, like a frame or a horizontal line, stays
//    square, so lines do not bend where they meet. Any other blocked corner is cut by the resolve pass
//    only where it continues a cut: when a neighbour on the same diagonal is cut, so lines are drawn
//    to the end, or when the neighbour across its edge cuts the other end of that edge with a line in
//    the pixel's color, so the two cuts make one diagonal that ends on a straight edge, like the tip
//    of a lock of hair (that line may also run toward the pixel diagonal to E when it has E's color,
//    so a thin arm closes up to the next color).
// 3. Eye: where two dark strokes of different colors meet in an L around a 1-pixel light gap, like
//    a pupil under an eyebrow, the corner stays square. Not where one stroke ends in the other's
//    color, like a shaded outline: that is one outline, cut as in xBRZ.
// 4. Diagonal up to the wall: a corner changed by rules 2 and 3 comes back as in xBRZ where the
//    pixel's color runs on as a 45-degree diagonal along the cut up to a straight line, like hair or
//    a fence post, unless that would bend a straight line or stretch a lone 1-pixel dot.
// 5. Thin light stroke: it also comes back where a 1-pixel stroke lighter than both colors runs on
//    along the cut, like the white strokes of letters.
// 6. Antialiasing notch: and where a single antialiasing pixel steps along a diagonal edge between
//    two colors, like the shaded edge of a cape.
// 7. Stripe ends: where a stack of 1- or 2-pixel stripes of different colors ends flush, like the
//    bars of a gauge or a striped wall, the end corners stay square when their diagonal colors differ
//    by more than 36, so every stripe ends the same way. A line that turns diagonal at its end is
//    not a stripe end. A stripe only 3 pixels long is left alone when the color past its end
//    runs straight on, like a line meeting it. Nor is a pixel whose side neighbour is a close tone of
//    it, where the end corner is a line between two outline colors darker than it, like a dark outline
//    turning diagonal over a forehead.
// 8. Line through an antialiasing pixel: when a line cuts one corner of a pixel whose color lies
//    between the line's two colors on a strong edge, and rule 1 left the opposite corner square, that
//    corner is cut too, as in xBRZ, so the pixel becomes a thin strip of the diagonal instead of a
//    notch in it.
//    A 2:1 wedge is not brought back where it would lie against a third color (the neighbor along whose
//    side it runs is XBRZ_MINC or more from both the wedge's color and the pixel, and on no ramp with
//    them), like a dark wedge beside the blue line of a sword in Golden Sun.
// 9. Line shapes: the shallow and steep line tests weigh hue a little more than lightness (1.2x), so
//    lines in hue-shifted shading follow the artist's pixels. A line xBRZ finds is kept too, unless it
//    would bring back a corner blocked by rule 2 or the line's color runs on along a 45-degree
//    diagonal in the same color. Where a line found only by the hue weighting, between two
//    different colors, would run into the line of the neighbour across the same edge, it is drawn
//    as in xBRZ. A line found only by the hue weighting is not drawn where the pixel at its far end is
//    closer to the pixel's own color than to the line's, so a diagonal of that color is not cut short
//    (Goku's brow in Buu's Fury), nor where its two colors clearly differ and the line's color runs on
//    along a 45-degree diagonal in the same color (the tip of Goku's nose).
// 10. Pixel closed between outlines: a pixel closed in a straight row between two pixels of a
//     near-black outline that also wraps the corner, like the brown brow between the black lines of
//     Link's eye (excluding dark-outline antialiasing pixels whose luma sits in the bottom 22% of
//     the gap between the outline and E), is not pulled toward E by a line through the outline;
//     that corner stays square.
// 11. Lines in a larger window: a corner that rule 1 left square is still cut as in xBRZ where it lies
//     on a straight line (45 degrees or 2:1, with regular steps) between two stripes that run on for
//     5 pixels or more, one of them 1 pixel wide against a strong contour, like the inner side of an
//     outline's antialiasing band or the stripes of a bar, so those lines have no teeth.
// 13. Tiles between walls: in a row of 1-pixel tiles (4 or more, in a repeating pattern) that runs
//     between two straight walls, like the squares of a gauge, a blocked corner between two tiles
//     stays square, so no diagonal is chained through the row.
// 14. Straight steps: where an edge between two clearly different colors (XBRZ_STRAIGHT) climbs in
//     regular steps of 2 to 6 pixels, along a 1-pixel stroke with one side in a single color (or a
//     dark stroke whose sides take only two lighter colors, like the shadow of a letter between the
//     letter and its background) or between two single colors, like the italic stems of a font, a
//     rail or an outline,
//     the corner at each step is cut with one line of the steps' slope (2:1, 3:1, or 4:1 for steps of
//     4 to 6; xBRZ only draws 45 degrees and 2:1), and with steps of 3 or more the corner next to the
//     step at the thin end gets a sliver of that line. Both sides of a stroke then run parallel and a
//     long step does not bend. Runs of 7 or more, irregular steps and low-contrast edges (water,
//     wood, shading) keep xBRZ's lines. The thin end also goes to a pixel that is a close shade of the step
//     pixel (under XBRZ_THIN_TONE), in place of a cut of its own where it is a close shade of one neighbor of the
//     corner, so an antialiased side of a stroke runs as straight as a side in one color (a highlight on
//     red armor). Where the pixel past the line's far end is an area of a third color (clearly different from
//     the pixel and both neighbors at the corner, with a side neighbor in its own color; a checker is no area),
//     the corner keeps xBRZ's line, so a hood's light edge is not drawn up against the blue beside it (the boy
//     in Final Fantasy Tactics Advance). Before the step walk, a surviving non-line stub on a dark outline
//     (E.x <= XBRZ_DARK) that continues straight along the step beside a straight wall and an active 2:1 ramp
//     pixel couples to that 2:1 slope.
// 15. Lone pixel and L-shape tests on strong edges: xBRZ draws no line through a pixel that already
//     has another corner cut and differs from the pixel across it, so a lone pixel keeps its shape, and
//     only rounds a corner, without a line, where one color wraps around it in an L. Where the pixel
//     differs from both colors of the corner by 64 or more (54 for the L), these tests use max(XBRZ_TOL, 30)
//     (at least the reference xBRZ tolerance of 30, even when XBRZ_MINC = 0), so a light pixel close to its
//     background is cut, and a light tip is rounded, as in the reference xBRZ, like Isaac's leg in Golden Sun;
//     textures and shading keep XBRZ_TOL. A strong exact-color 45-degree corner (dMinC >= XBRZ_STRAIGHT, cand20 < XBRZ_SAME)
//     whose line was suppressed by the lone-pixel test gets its 45-degree line back when the opposite cut
//     is non-line or much weaker, or on a 2-cut pixel where an adjacent corner draws an exact-color line
//     and E's color continues diagonally across both corners, or on a non-isolated pixel where a dark
//     outline (<= XBRZ_DARK, >= 0.2 darker than both E and the facing corner) is paired with an adjacent
//     non-line cut and a facing line partner.
// 16. Line in another color: where xBRZ draws a line through a lone pixel along a pair of one color
//     but paints the corner with the other neighbor's color, which differs from the line's by more
//     than XBRZ_TINT and does not lie on an antialiasing ramp with it, the corner stays square when
//     the line is lighter than the pixel or the pixel sits in a straight line of one color (its two
//     opposite neighbors match, like the stripes of a background), and otherwise the line is drawn at
//     45 degrees in its own color. A single pixel keeps its shape instead of being pierced by a spike
//     of a third color, like the wine pixel at a junction of four colors in Golden Sun's village.
//     Where three stripes run side by side at 2:1 (E's color goes on along the line on one side and the
//     paint color on the other), the line is drawn in its own color whether it is lighter or not, and even
//     where rule 2 blocked the corner, so a 1-pixel stripe between two others runs on unbroken (a black
//     stroke between magenta and blue, a dashed dark line on a slope).
// 17. A line drawn on one side only: where xBRZ cuts a corner with a line between two lone pixels
//     (neither goes on along the line and the pixel's own color does not repeat along it) but the
//     pixel across the line draws the same line in the first pixel's color, and the three colors are
//     not an antialiasing ramp (or the line's paint pixel is non-black >= 0.18 luma, 8-neighbor
//     isolated >= XBRZ_ISO, >= 50 from E alongside the other neighbor, and E sits > 20/255 off their
//     chromatic segment), the corner stays square, so the line does not stick a spike into the pixel,
//     like the light gray pixel under the pot in Golden Sun's village or the rock pixel beside foliage
//     in Tales of Phantasia.
// 18. Outlines closed: the line of rule 16 is also drawn in its own color through a pixel that is not
//     lone, where that line is either a near-black outline (XBRZ_TINT_DARK) darker than the pixel or a
//     non-black dark contour (< XBRZ_TINT_CONTOUR) darker than both E and the other neighbor by more
//     than XBRZ_TINT_GAP without wrapping the corner diagonal (dist(diag, line) >= tol), so an outline
//     that steps by a knight's move stays closed instead of letting the colors on both sides touch, like
//     a black outline between yellow and pink on a fighter's sprite or a dark-brown/green sprite contour. Unlike rule 16, the line keeps
//     its shallow or steep shape, so a band that runs along the outline stays straight (the grey band of a
//     hood). Not where the color the corner would take is near-black too: two dark shades meet there and
//     there is no outline to close (Isaac's shoulder).
// 19. A pixel apart keeps to itself: a corner is not painted with the color of a pixel that differs from
//     all 8 of its neighbors by XBRZ_ISO or more when it keeps its own corners square (or when the cut is
//     a plain non-line bevel with cand20 >= XBRZ_ISO_FAR outside an antialiasing ramp), so a lone dot of
//     color, like the bead of a bracelet in Golden Sun's village, does not leak into the pixels around it.
//     Likewise, a square isolated dot sitting at the other cardinal neighbor of a right-angle block corner
//     (cand20 >= XBRZ_ISO_FAR) cannot push a diagonal spur into E.
//     Nor is a corner cut without a line painted with the color of a pixel none of whose 8 neighbors shares
//     its color, where the corner's other neighbor differs from it by XBRZ_ISO_FAR or more and the pixel
//     across the corner is neither color, like a dark green pixel on the Golden Sun slime.
// 20. A corner where no edge runs: a corner between two neighbors of clearly different colors
//     (XBRZ_JUNCTION) stays square where no line goes on through it (neither color continues past the
//     corner, the pixel's own color does not continue along the cut, and fewer than three pixels in a
//     row cut that corner), so a pixel at a junction of several colors keeps its square shape, while
//     antialiased curves, whose cuts run on, stay round. A corner on a dark outline with an
//     antialiasing pixel is still cut: the pixel and its two neighbors form a geometric ramp (geomRamp4),
//     the darkest of them is dark, and one neighbor's color goes on just past the other along the cut,
//     like the outline of a neck that runs on behind its transition pixel. On a looser geometric ramp
//     a corner also stays round where another pixel cuts the same corner along the
//     line, or where the opposite corner of the pixel stays cut, so a pixel on an antialiased curve
//     is not cut at one end and square at the other, like the corner of a trunk in Minish Cap. Where the
//     pixel is one end of a strong ramp, like foam on water, the ramp may be looser still.
//     At a
//     crossing of four clearly different colors, where the pixel is dark and darker than both neighbors and
//     the cut's color comes from a pixel that stands alone, a color that goes on only inside a flat area
//     is no line, so a dark outline pixel is not nibbled by a small detail beside it. At the end of a bar two
//     pixels wide whose two corners at the end are cut, the corner just under the end is cut too, so the tip
//     stays round, like the tip of a foot in Tales of Phantasia. A corner whose cut goes on as one straight
//     line through the facing corner of the neighbor that gives its color (or through its matching far-end 2:1
//     line partner painting E's color, outside a 4-color orthogonal crosshair) stays cut where its two neighbors
//     are much closer to each other than to the pixel, so a thin stroke or 2:1 contour between two light colors
//     keeps both its edges (the halo of King Kai in Buu's Fury, Sonic's muzzle outline). Two shades are no junction: where E is a
//     close shade of one neighbor (under XBRZ_JUNC_TONE of the neighbors' distance) the corner is the edge of
//     E's area, like a highlight beside antialiased red; where the two neighbors are shades of one gray (both
//     nearly gray, under XBRZ_JUNC_GRAY, and their hue under XBRZ_JUNC_HUE apart) much closer to each other than
//     to E (XBRZ_JUNC_SHADE), they are one outline; and, for a nearly gray E, a shade of E's own gray along the
//     cut counts as E's color going on, so an outline in two grays that steps by a darker joint bends as in xBRZ
//     (the hood in a SNES portrait). Two shades of a color are not taken for one outline, so a belt and the
//     cloth above it meet a buckle with square corners on both sides (Isaac in Golden Sun). Where the pixel is
//     the middle step of a strong ramp between the area whose color the corner takes and the area on its other
//     side, both going on past it in line, it is no junction, so a light cheek meets orange and brown round (the
//     boy in Final Fantasy Tactics Advance); and the end of a 1-pixel diagonal stroke or a mitered frame corner
//     (where both arms wrap the facing corner cleanly) keeps its cut. On a
//     4-color orthogonal tile crosshair (where two adjacent quadrants are solid 2x2 blocks and both opposite
//     colors extend straight orthogonally), flat-block continuations, diagonal runs, and wide ramps do not
//     rescue the corner.
// 21. A straight line does not bend: a corner is not painted with the color of a pixel that lies in a
//     straight line of three of its color along the pixel's side (including when the two flanking pixels
//     match within XBRZ_SAME and the middle pixel sits within XBRZ_TONE of both), where the corner's other
//     neighbor differs from that line by more than XBRZ_LINE_SIDE, so the line goes on straight instead of
//     bending into the pixel, and checkered patterns keep their squares. A strong thin line of four that
//     starts beside the pixel and runs toward the corner counts too, and where the other neighbor is darker
//     and goes on along the cut, the corner takes that neighbor's color instead of staying square. On a
//     ramp (the two neighbors are close shades far from the pixel, and the cut goes on) the corner is cut.
//     At the tip of an outline that runs diagonally into an area of one color, the area is no line: the
//     corner is cut as in xBRZ where the area and the other neighbor are close shades of one background,
//     and otherwise takes the other neighbor's color (except where the line's color also surrounds the
//     opposite sides of E, preventing unrelated object bleed across a shared background), so the background
//     does not bite into the object, like the hand in Golden Sun's village.
//     The ramp also counts where the pixel's color goes on diagonally on the far side of the cut, or where
//     the pixel past it there is a close shade of the pixel (within XBRZ_LINE_TONE of its distance to the
//     line), so the tip of a V and a diagonal outline that steps along a straight line are cut as in xBRZ,
//     like the tip of a heart and the edge of a shield in The Minish Cap. Where the pixel is the bend of an
//     outline 1 pixel wide (its color goes on past both ends of the corner, diagonally beside the line and
//     on the side away from it) with contrast 64 or more, the line does not count either, so the outline
//     bends diagonally to its end, like the corner of the "0" in Golden Sun's battle menu.
// 22. (Removed in v4.0 — pruned low-impact micro-rule.)
// 24. A line with nothing to go on to: a 2:1 or 1:2 line between two colors XBRZ_HOOK or more apart is drawn only
//     where a corner at one of the two ends of its step is cut too (the pixel beside E along the line has the
//     other half of the line), or where the facing corner diagonally across a uniform band (cand20 < XBRZ_SAME)
//     draws the same parallel 2:1 slope, and the corner is not a step of a straight edge (rule 14). Where none is,
//     the corner is a plain tip like a corner without a line, so the end of a 1-pixel bar, like the end of a
//     letter's stroke, does not grow a hook.
// 23. A loose pixel is a square with rounded corners: where a pixel differs from each of its 4 side neighbors by
//     XBRZ_LOOSE or more and from all 4 diagonal neighbors, and xBRZ cuts all 4 of its corners (a dot, an eye, a
//     highlight), the corners take a plain tip with no line and the output pass draws that tip smaller than a
//     normal one, so the pixel stays a square with softened corners instead of a circle.
//     A loose pixel with only 3 corners cut that differs from all 8 neighbors by XBRZ_LONE23 or more,
//     where those corners would take colors that differ from each other (a red eye between white, lilac
//     and purple), keeps the small tip only at a corner between two neighbors of the same color; a corner
//     between two different colors stays square, so no color around the dot reaches into it.
// 25. (Removed in v4.0 — pruned low-impact micro-rule.)
// 26. Matching corners: a pass after the resolve pass compares each corner the resolve pass left square
//     with pass 0's decision. Where the square corner leaves a burr in a diagonal, it is cut again as pass 0
//     decided: in a clean line between two colors (the corner's two neighbors within XBRZ_MATCH_WRAP, the same
//     two pixels of both neighbors along the cut within XBRZ_MATCH_LINE) whose neighbors on both sides along
//     the cut are cut, so the line has no gap, or where the pixel diagonal to E across the corner's point cuts
//     the facing corner with a 45-degree line, pass 0 drew E's corner with no line, and the corner's two neighbors
//     are closer to each other than the farther of them is to E (and on a 1.12x color ramp when their distance is
//     at least XBRZ_MATCH_EDGE and at least 0.707x the farther side, avoiding off-ramp 3-color triangles), so the
//     two cuts meet without creating foreign-color slivers. A lost pass-0 line with pair < minSide (>= XBRZ_MATCH_EDGE)
//     whose painted neighbor P already draws a live 45-degree line painting E is also rescued cleanly as a 45-degree
//     line (stripping any 2:1 extension). Only where E differs from one of the corner's two
//     neighbors by more than XBRZ_MATCH_EDGE. Conversely, an orphaned plain bevel (no line) at a 4-color junction
//     (> XBRZ_MATCH_EDGE) whose diagonally facing corner was cut in pass 0 and removed by the resolve pass stays
//     square too, as does an uncontinued plain bevel at a 4-color junction (>= XBRZ_JUNC4) whose facing corner
//     draws a diagonal line (or a symmetric plain bevel across a full 4-color junction) in the opposite side's
//     color with neither cardinal neighbor continuing the cut (painting E for plain-bevel junctions), a plain bevel
//     on an off-ramp obtuse 3-color triangle (pair > max(XBRZ_MATCH_EDGE, maxSide), minSide >= XBRZ_MINC,
//     minSide + maxSide >= 1.12*pair) facing a line where the unchosen neighbor Q is uncut, a lone plain bevel on an
//     off-ramp 3-color triangle (pair >= XBRZ_JUNC4, minSide >= XBRZ_JUNC4, minSide + pair >= 1.25*maxSide with
//     cardinal continuations and Q uncut, when either the facing diagonal pixel is uncut or E is a lone pixel with
//     Q matching the diagonal pixel and P drawing no line; or pair >= XBRZ_MATCH_EDGE, minSide + pair >=
//     1.12*maxSide with painted P uncut and matching the diagonal pixel), a non-2:1, non-ribbon off-ramp
//     obtuse 3-color junction cut (pair > max(XBRZ_MATCH_EDGE, maxSide), minSide >= 0.25*pair,
//     minSide + maxSide >= 1.12*pair) that survived rule 20 only via a phantom pass-0 diagonal run whose run
//     neighbors and facing corner were all removed by resolve, a lone near-black (<= 0.20) plain bevel leaking a
//     darker uncut neighbor Pc against a brighter 3-pixel straight wall Qc when E already draws a line on Pc's
//     other corner, or a diagonal dark low-chroma outline corner cut with a non-line, non-extending lighter
//     off-ramp color (>= 24 YCbCr off segment) across a > 100 YCbCr flat wall whose neighbor already draws the
//     outline's line. Finally, a 2:1 shallow/steep line downgrades to 45 degrees when the extended neighbor N has
//     its adjacent corner cut away at 45 degrees, either on a same-color diagonal (< XBRZ_SAME_M) where diagonal X
//     is closer to E than to N, on a 3-color edge (>= XBRZ_JUNC4, d(N,X) >= XBRZ_JUNC4, d(O,X) >= XBRZ_TIER_TONE)
//     painting O while the neighbor -O behind the 2:1 extension shares E's color and is uncut and N's line paints X,
//     on any distinct-color corner (pair >= XBRZ_TIER_TONE, minSide >= XBRZ_JUNC4) painting O while N's 45-degree
//     line paints E back across the edge (with E != X), or on a 45-degree-sandwiched fake 2:1 (O != X, E != X,
//     E's opposite corner is 45 degrees, N's 45-degree line paints X, O or diag(c) draws a 45-degree line at -c,
//     and X is not 2:1 at -c). Conversely, a 45-degree line on a high-contrast (>= 100)
//     gradient edge (pair < 45, d(N,X) < 45) upgrades to 2:1 when E forms a 2-pixel step along the curve and its
//     diagonal partner already draws the matching 2:1 slope, and a 45-degree line cutting a 2-pixel light sclera
//     (lE - max(lP, lQ) >= 0.15, minSide >= 60, pair >= XBRZ_JUNC4) tucked inside two orthogonal uncut straight
//     dark bars (such as a 2-pixel iris under a squared eyebrow) stays square.
// 27. (Removed in v4.0 — pruned low-impact micro-rule.)
// 28. Two 2:1 cuts that cross: two pixels of one color a knight's move apart make xBRZ see a 2:1 line, and
//     the two pixels between them then cut into each other along their shared side, each with a 2:1 line in
//     the other's color, so the two colors seem to swap places. The pixel that is held less by its
//     surroundings keeps its cut, and the other stays whole: each of the 8 neighbors within XBRZ_HOLD_SAME
//     of a pixel's color counts for it, a side neighbor twice, and on a tie the darker pixel stays whole,
//     like the tree crowns of Golden Sun's Mt. Aleph. The matching pass repeats this check on resolved
//     survivors so pairs where one side was pass-0 blocked and rescued by resolve never swap colors either,
//     where an off-ramp 2:1 line paints the neighbor P across the shared edge while P already draws the
//     matching opposite 2:1 line in Q's color (Q == ext), E flips its color to Q so the 2:1 diagonal connects,
//     and conversely where rule 18 flipped a 2:1 line to the farther dark color O (d(E,N) < min(60, d(E,O)),
//     pair >= XBRZ_MATCH_EDGE) even though N is uncut at -c and X (= ext == O) already cuts its corner facing E
//     with a line (separating X from O), E reverts its color back to N.
// 29. The burr of a square stroke: the corner of a pixel at the tip of a dark outline (its color goes on only
//     on the side away from the corner) that xBRZ cuts with a line in the color of a lighter neighbor stays
//     square where that neighbor's own corner at the same point is square, the corner pixel has the other
//     neighbor's color, no pixel along the cut cuts the same corner and the three colors are clearly apart,
//     so the outline ends flat under a square stroke instead of taking a lone wedge of it, like the black
//     outline under Link's brown eyebrow in The Minish Cap.
// 30. Diagonal bands: where a diagonal band 1 pixel wide passes through a corner (two of the four pixels
//     that meet there share a color on one diagonal, the colors on its two sides go on along it, and the
//     far side differs from the pixel by XBRZ_BAND_FAR or more for a band of three pixels, XBRZ_BAND_FAR2
//     for a band of two), all four pixels keep xBRZ's cut at that corner even below the minimum contrast
//     (rescuing it from rule 1 while letting the downstream diagonal/junction rules below apply consistently),
//     so a shadow under a line or the steps of an antialiasing ramp
//     are drawn as straight bands instead of squares, like the shadow under a sword in Golden Sun.
//     A corner that rule 1 left square also keeps xBRZ's cut where a dark outline 1 pixel wide runs
//     diagonally around a pixel XBRZ_RING or more from it, on the background side and at the outline's own
//     outer corners, so the outline of a bright shape stays a closed diagonal ring over a low-contrast
//     background, like an orange diamond on a scaffold.
// 31. Exact ties: where xBRZ's two diagonal sums of a 2x2 checkerboard of two colors (64 or more apart)
//     are exactly equal, xBRZ cuts neither corner and the two diagonals touch. Where only one diagonal
//     goes on as a stroke 1 pixel wide, the rarer of the two colors in the 4x4 around it wins and keeps
//     its diagonal joined, and the other is cut where each of its two pixels has a neighbor of its own
//     color, so a dark outline closes on a light background and a light stroke on a dark one (the "O" of
//     YOSHI in Zenju's test image, a kanji in Harry Potter).
// 32. Lone pixel test redone: xBRZ draws no line through a pixel that has another corner cut, but where
//     the rules above left that other corner square, a corner with contrast 64 or more inside a stroke 1
//     pixel wide that bends gets xBRZ's line back, like the same corner on the other side of the stroke
//     (the inside of the "0" in Golden Sun's battle menu), unless E's own color stops within 2 pixels.
// 33. Hole in a thick stroke: the inner corner of a thick dark stroke that bends, with an antialiasing
//     pixel of a third color at the outer corner, keeps only the small cut, without a line, so a hole
//     in a digit has the same four corners.
// 34. (Removed in v4.0 — pruned low-impact micro-rule.)
// 35. (Removed in v4.0 — pruned low-impact micro-rule.)
// 36. Crossing strokes & point guards: in a 2x2 where one diagonal has one exact color and the other two close
//     shades of one stroke, far from the first, the stroke is joined where each of its two pixels goes on outward by
//     one pixel of its shades at a side (a stroke 1 pixel wide) and the exact color has two or more pixels
//     outward (a mass), so a thin halo crossed by a skirt in Buu's Fury stays whole. A dark outline beside a
//     dull stroke (XBRZ_X36_DARK, XBRZ_X36_DULL) separates two areas and stays joined. Under the same point pass,
//     a continuous dark outline (luma < XBRZ_X36_DARK) is protected from a non-dominant heterochromatic cut, and
//     a 3-color T-junction rejects an inverted off-ramp vote (> XBRZ_DIAG) caused by outer 4x4 weights.
// 37. A contour by a knight's move: where a corner takes the color of a neighbor P while the other neighbor
//     has the color of the pixel just past P (the two a knight's move apart) and P's facing corner on the same
//     cut already takes that color, the corner takes the other neighbor's color, so an outline that skips a
//     pixel follows the edge instead of leaving a sliver of the inner color outside it (Golden Sun's village).
//     P must not be a shade between the outline and the pixel.
//     The other neighbor and the pixel past P may also be two shades of one outline, much closer to each
//     other than to P, like a shoulder in Golden Sun's battles.
//     Not where the other neighbor's color goes on at the pixel diagonal to E: it runs straight on there and
//     does not turn, and the corner would be a loose tip of it (a blue dot on a black block). Where it runs
//     straight on both ways and E is the corner of a solid block of its color, the corner stays square.
// 38. A junction of four colors: where a side neighbor that the resolve pass keeps whole meets E and two
//     more pixels at a point where all four colors differ by more than XBRZ_JUNC4, and the pixel diagonal to
//     E cuts its corner there, E's corner there stays square too (unless it is a 2:1 line), so it does not
//     paint the whole pixel's color or end as a lone ramp against its square side (Golden Sun's menu frame).
//     Not where the two colors the cut joins are two shades of one stroke (under XBRZ_STEP38 as far apart as
//     the other colors, capped at 50 YCbCr so genuinely distinct colors at high-contrast junctions still stay
//     square), like the dark brown and brown outline of a hood, which bends there as in xBRZ.
//     (Ex-38b was pruned in v4.3.)
// 39. A tie on a ramp: where E's two neighbors at a corner are equally far from E and E lies on the straight
//     ramp between them, neither color has a better claim to the corner when the pixel across it is a
//     fourth color, so the corner stays square and E touches both, like the light pink under the white of
//     Harry's eye. A near tie (within XBRZ_MID39) counts too where the pixel across the corner is
//     XBRZ_FAR39 or more from all three and no 2:1 line runs there, like a grey leaf.
// 40. A dot that separates: a lone dot (40 or more from all 8 neighbors, like a nostril between skin
//     tones) whose ring of neighbors holds a color K in two or more separate groups (the shadow under an eye
//     and a mouth, on two sides of Harry's nose) keeps them apart when it is darker than K and K is darker
//     than the rest of the ring: a corner next to the dot that would paint K stays square, and the dot's
//     own corners take rule 23's small tip, so K is not drawn as one stroke through the dot.
// 41. A 1-pixel diagonal stroke keeps an even edge: on a stroke 1 pixel wide whose color goes on only
//     diagonally, an outer corner that xBRZ leaves square between two side neighbors of different colors is
//     cut along the stroke where the stroke is darker than both, like the black outline at Harry's knees,
//     and two 2:1 lines that lean opposite ways at one edge, squeezing the stripe into a thin tip, are
//     drawn as a 45-degree cut and a plain cut, like the olive stripe on the Golden Sun slime. On a true
//     45-degree convex apex (two diagonals of E's color behind one edge, excluding parallel stem walls),
//     colliding 2:1 cuts are stripped to 45 degrees and a missing multi-tone 45-degree corner whose two
//     outer neighbors are closer to each other than to E (pairSq < minSideSq) is completed when confirmed
//     by an adjacent 45-degree line in E's color.
// 42. Convex bevel completion (42b; 42a pruned in v4.0): where a 2-pixel run of a mid-tone pixel E sits beside
//     a 2-pixel brighter wall S and shares a darker background U whose facing corner already cuts into E with a
//     45-degree line (with the outer corners of U and S uncut), E's uncut corner is beveled at 45 degrees in
//     U's color to complete the convex corner.
// 43. A dome: where the resolve pass took back a corner of a 2-pixel run, and a cap color runs over the run
//     and past both ends while the run ends on both sides in one other color, the corner is cut again (if the
//     mirror corner of the run's other pixel is cut), so the cap ends round on both sides, like the top of
//     a wizard's hair under his hood.
// 44. The end of a dark 1-pixel stroke: where a dark, low-chroma E (luma <= 0.35, chroma < 50) ends a stroke
//     1 pixel wide and the 7 pixels around that end are XBRZ_END44 or more from it and strictly lighter
//     (luma >= E.x + 0.15), E's two corners at the end are cut, so a dark mark ends round at both ends, like a
//     pupil under a white eyelid (Isaac's eye) or the end of a font's shadow, without chipping HUD bars or bright
//     strokes.
//     Not a corner past which E's color goes on by a knight's move, where the pixel diagonal to E cuts its
//     corner toward it: the stroke turns there as an outline (rule 37), so it leaves no tip of the other color
//     (the flame of a fire horse). Also skipped when a >=3-pixel dark bar meets a >=2-pixel collinear bar at
//     its tip while all three cardinal neighbors around the end are mutually distinct (>= 60 YCbCr), so a flush
//     mechanical bar junction does not pick up stray corner specks.
// 45. The end of a mid-tone stroke: where E ends a stroke 1 pixel wide, only one corner at the end is cut,
//     with a 2:1 line, the three pixels around that corner are close tones of E (XBRZ_TIER_TONE to
//     XBRZ_MATCH_EDGE from it, the two side ones two different tones) and the pixel on E's other side is 80
//     or more away, the corner stays square, so the stroke ends square (a gray seam on Isaac's shoulder).
// 46. A checkerboard keeps its squares: a 2x2 checker of two colors (or a shaded/gradient checker and a
//     high-contrast 1-parity 50% mesh transparency overlay) with three or more of the 2x2 blocks beside it
//     (2 pixels left, right, above and below) matching its parity, or two orthogonal 2x2 blocks plus the
//     diagonal 2x2 corner between them forming a solid 4x4 exact checkerboard or framed 50% mesh quadrant
//     (with consistent 4x4 mesh/wall corners so curved outlines and compact X glyphs stay smooth), or forming
//     a 2x6 axial checker strip bounded laterally by axis-aligned walls (including where one wall transitions
//     to a foreign third color, or >= 4px wide along a full 6-pixel pure mesh axis), is not cut—except where a
//     distinct 1-pixel 45-degree diagonal stroke crosses through the 50% mesh, so diagonal dividers stay smooth.
//     Likewise a 1x4 solid wall (or 3px framed box corner) immediately adjacent (parallel or perpendicular)
//     to a confirmed 2x4 exact/shaded, 3-row 50% mesh, or 1D shaded periodic anti-phase checker strip
//     (period-2 within each row/column or 1-parity shaded/exact 2D-coherent 50% mesh, with chromatic
//     anti-phase fallback when a luma gradient crosses the background, across 6 columns or 5/4 wall-capped
//     columns, rejecting in-phase text stems and toothed/zig-zag borders), including at a 3-wall inner frame
//     corner opening into a 3x3 alternating mesh or 5x2 shaded 1D strip (with walls distinct from adjacent
//     non-mesh pixels), keeps its squares, so checker dithering, gradient-shaded/translucent HUD meshes, and
//     50% overlays stay square right up to their borders and corners without affecting 1-pixel dotted lines,
//     compact glyphs, sawtooth/chevron edges, organic foliage, or diagonal strokes.
// 47. (Removed in v4.0 — pruned low-impact micro-rule.)
// 48. One slope beside a lone shade: where E's corner is cut by a shallow or steep line whose long side runs
//     along the edge E shares with the neighbor A whose color it takes, and A's corner at the other end of
//     that edge is cut at 45 degrees in E's color, while A and E are close shades (under XBRZ_SHADE48) and one
//     of them is a lone pixel in a stroke of the other's color, E's corner is cut at 45 degrees too: the two
//     cuts lie on one straight diagonal, so a light pixel in a staff keeps its slant with no step in its middle.
//     Likewise, a 2:1 slope (outside a color-matched 2:1 partner pair E <-> tOff) whose long-edge neighbor cuts
//     its opposite corner with a 45-degree line in a distinct third color (>= XBRZ_JUNC4 from E and both corner
//     neighbors) falls back to 45 degrees so the 2:1 wedge does not spike through the diagonal across that edge
//     (Isaac's bangs in Golden Sun's village, title logo bevels); an unpartnered pair of converging opposite 2:1
//     cuts meeting an uncut corner (STEEP at k+1 & SHALLOW at k-1 with no cardinal-edge line partners) falls back
//     to straight 45 degrees so it does not collapse into a sharp 37-degree needle (Goku's shoulder); a mutual
//     1<->1 two-color diagonal bridge (Ch~Cv, E~X, wx==NORM) backed by active collinear lines on both sides of the
//     2x2 promotes to a 45-degree line instead of being dropped by solitary-NORM pruning; parallel-neighbor
//     (cardSameH/V) orphan-2:1 promotion is inhibited when the short-edge side forms a 4-color junction (E != -L
//     and short-side diagonal G >= 20 from E, -L, and S, protecting eyes such as Link in Minish Cap and Axel in
//     Streets of Rage 2); an isolated obtuse 4-color 2:1 ramp painting its uncut long-edge neighbor (pair > maxSide,
//     oth ~ ext, nbr != ext, noDiagLine) is dropped so a knight's-move match in another color cannot pull a dark
//     eye upward into hair (Phantasy Star IV, FFTA); and a non-2:1 cut
//     painting a lighter non-stripe neighbor Pc (Pc.opp uncut) whose touching corner is already cut along its long
//     edge by a turning dark 2:1 outline Qc (Qc.opp cut) stays square so the bright phantom wedge does not
//     interrupt the dark outline.
// 49. A 1-pixel diagonal bar ends even: where E ends a stroke 1 pixel wide that goes on only diagonally (its
//     color goes on at one diagonal, and E and the next pixel are XBRZ_BAR49 or more from all their other
//     neighbors), lighter or darker than both pixels beside it and drawn joined, E's two side corners are cut at
//     45 degrees in the color beside the stroke (when that side color matches either the far side or the corner
//     pixel within 100 YCbCr, preventing foreign-color leaks) and its end corner at 45 degrees in the nearer
//     neighbor, so the stroke is an even bar with a straight end (a light stroke on the boy's shoulder in Final
//     Fantasy Tactics Advance). The end stays as it is where the stroke runs on into a region on its own side of
//     the sides' shades (a dark stroke into an outline), into one region that holds both pixels at the end corner
//     (a dark line that meets a white branch), or where one of two contrasting flanks (>= 100 YCbCr apart) wraps
//     directly into an end neighbor across a foreign background (preserving curved icons like Fireball), and no
//     corner is cut where a neighbor already draws the stroke's color across it. A neighbor's corner at the point
//     where a side cut actually paints that neighbor is not cut in the color from the stroke's other side, so
//     that color does not wrap around the bar's end.
// XBRZ_DIAG = 0 turns rules 2 to 7, 9, 10, 13 and the point-pass 3-color T-junction guard off.
// XBRZ_MINC = 0 turns rules 1, 3, 8, 9, 11, 13, 14, 15b, 16 to 45, 48 and 49 off: with XBRZ_MINC at 0 and
// XBRZ_DIAG > 0, rules 2 (base + resolve chain/meet), 4 to 7, 10, 15 (equalOnEdge), 46 and C1 arc tagging
// (tagArc45/tagArc21) still run; with both at 0, only rule 15 runs.
//
// The point pass decides each point once and keeps the image's color next to that decision, pass 0
// makes every blend decision once per input pixel (blend type, line type, blend color and the minimum
// contrast) and the resolve pass, also once per input pixel, settles the ones that depend on the
// neighbours' decisions, so the output pass, which runs once per output pixel, only reads two textures
// where no corner is cut. Blend color ties (to within 1e-5, as the integer colors of the C++ code tie),
// the order of the four corners and the cut of a corner with both a shallow and a steep line follow the
// reference C++ xBRZ, and every pass reads the image from the point pass, which keeps the colors of the
// pass before xBRZ, so it also works after other shaders in a preset.
// Defaults: equal color tolerance 15, dominant direction 3.8, steep/shallow line 3.2
// (reference xBRZ 1.9: 30, 3.6 and 2.4).
/*
   Hyllian's xBR-vertex code and texel mapping
   Copyright (C) 2011/2016 Hyllian - sergiogdb@gmail.com
   Permission is hereby granted, free of charge, to any person obtaining a copy
   of this software and associated documentation files (the "Software"), to deal
   in the Software without restriction, including without limitation the rights
   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
   copies of the Software, and to permit persons to whom the Software is
   furnished to do so, subject to the following conditions:
   The above copyright notice and this permission notice shall be included in
   all copies or substantial portions of the Software.
   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
   THE SOFTWARE.
*/
// This shader also uses code and/or concepts from xBRZ as it appears
// in the Desmume source code. The license for which is as follows:
// ****************************************************************************
// * This file is part of the HqMAME project. It is distributed under         *
// * GNU General Public License: http://www.gnu.org/licenses/gpl-3.0          *
// * Copyright (C) Zenju (zenju AT gmx DOT de) - All Rights Reserved          *
// *                                                                          *
// * Additionally and as a special exception, the author gives permission     *
// * to link the code of this program with the MAME library (or with modified *
// * versions of MAME that use the same license as MAME), and distribute      *
// * linked combinations including the two. You must obey the GNU General     *
// * Public License in all respects for all of the code used other than MAME. *
// * If you modify this file, you may extend this exception to your version   *
// * of the file, but you are not obligated to do so. If you do not wish to   *
// * do so, delete this exception statement from your version.                *
// ****************************************************************************
// Pass 0 of xbrz-crisp (OpenGL / GLES)

#pragma parameter XBRZ_TOL "xBRZ: equal color tolerance (x/255)" 15 1 80 1
#pragma parameter XBRZ_DOM "xBRZ: dominant direction threshold" 3.8 1 8 0.05
#pragma parameter XBRZ_STEEP "xBRZ: steep/shallow line threshold" 3.2 1 6 0.1
#pragma parameter XBRZ_MINC "xBRZ: minimum contrast to round a corner (x/255, 0 = off)" 20 0 80 2
#pragma parameter XBRZ_DIAG "xBRZ: max color distance on the diagonal (0 = off)" 100 0 160 4

#if defined(VERTEX)

#if __VERSION__ >= 130
#define COMPAT_VARYING out
#define COMPAT_ATTRIBUTE in
#define COMPAT_TEXTURE texture
#else
#define COMPAT_VARYING varying
#define COMPAT_ATTRIBUTE attribute
#define COMPAT_TEXTURE texture2D
#endif

#ifdef GL_ES
precision highp float;
#define COMPAT_PRECISION highp
#else
#define COMPAT_PRECISION
#endif

COMPAT_ATTRIBUTE vec4 VertexCoord;
COMPAT_ATTRIBUTE vec4 TexCoord;
COMPAT_VARYING vec4 TEX0;

uniform mat4 MVPMatrix;

void main()
{
    gl_Position = MVPMatrix * VertexCoord;
    TEX0.xy = TexCoord.xy;
}

#elif defined(FRAGMENT)

#ifdef GL_ES
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#define COMPAT_PRECISION highp
#else
precision mediump float;
#define COMPAT_PRECISION mediump
#endif
#else
#define COMPAT_PRECISION
#endif

#if __VERSION__ >= 130
#define COMPAT_VARYING in
#define COMPAT_TEXTURE texture
out COMPAT_PRECISION vec4 FragColor;
#else
#define COMPAT_VARYING varying
#define FragColor gl_FragColor
#define COMPAT_TEXTURE texture2D
#endif
#if defined(GL_ES) && __VERSION__ >= 300
precision highp int;
#endif

uniform COMPAT_PRECISION vec2 OutputSize;
uniform COMPAT_PRECISION vec2 TextureSize;
uniform COMPAT_PRECISION vec2 InputSize;
uniform sampler2D Texture;
COMPAT_VARYING vec4 TEX0;
#define vTexCoord TEX0.xy
#define FRAG_OUT FragColor
#ifdef PARAMETER_UNIFORM
uniform COMPAT_PRECISION float XBRZ_TOL;
uniform COMPAT_PRECISION float XBRZ_DOM;
uniform COMPAT_PRECISION float XBRZ_STEEP;
uniform COMPAT_PRECISION float XBRZ_MINC;
uniform COMPAT_PRECISION float XBRZ_DIAG;
#else
#define XBRZ_TOL 15.0
#define XBRZ_DOM 3.8
#define XBRZ_STEEP 3.2
#define XBRZ_MINC 20.0
#define XBRZ_DIAG 100.0
#endif

vec2 gSrcInv = vec2(0.0), gSrcMax = vec2(0.0);
#define SRC_SIZE vec4(TextureSize, gSrcInv)
#define CLAMP_SRC(uv) min((uv), gSrcMax)
#define P4(x,y) COMPAT_TEXTURE(Texture, CLAMP_SRC(coord + gSrcInv * vec2(x, y)))
#define P(x,y) P4(x, y).rgb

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
// ---- rule tunables (XBRZ_MINC and XBRZ_DIAG are in the menu) ----
// rules 3, 9 and 13 belong to the crisp look rather than fixing clear xBRZ errors, so they
// run only when XBRZ_MINC is on too (with XBRZ_MINC 0 and XBRZ_DIAG > 0, pass0 keeps rules 2, 4 to 7, 10 and 15)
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

// the ring of pixels two steps from E (the 5x5 window without its corners), read once in main
vec3 N_m1_m2, N_p0_m2, N_p1_m2, N_m2_m1, N_p2_m1, N_m2_p0, N_p2_p0, N_m2_p1, N_p2_p1, N_m1_p2, N_p0_p2, N_p1_p2;
float tolSq, diagSq;
// Rec. 2020 luma weights and chroma difference scales, shared across passes
const vec3 LUMA_W = vec3(0.2627, 0.6780, 0.0593);
const float SCALE_B = 0.5 / (1.0 - 0.0593);
const float SCALE_R = 0.5 / (1.0 - 0.2627);

// Linear RGB -> YCbCr conversion so cached neighborhood texels convert once and
// subsequent squared distances reduce to dot(d, d) (6 ops vs 13 ops), luma to c.x.
vec3 toYCbCr(vec3 c)
{
  float Y = dot(c, LUMA_W);
  return vec3(Y, SCALE_B * (c.b - Y), SCALE_R * (c.r - Y));
}

float distSqY(vec3 a, vec3 b)
{
  vec3 d = a - b;
  return dot(d, d);
}

// Squared threshold in [0..255] YCbCr units, kept in [0..1.5] so GLSL ES mediump never overflows.
// Implemented as a function (not a macro) so older glslang preprocessors (RetroArch Vulkan/Slang)
// never double-expand self-referential `#define XBRZ_* global.XBRZ_*` arguments into `global.global.*`.
float SQ255(float x)
{
  float t = x / 255.0;
  return t * t;
}
// FP16-safe division guard (> 6.1e-5 smallest FP16 normal) so FTZ GPUs never produce NaN
const float SAFE_EPS = 1e-4;
// FP16-safe tie epsilon under !GL_FRAGMENT_PRECISION_HIGH (1e-5 flushes to 0 in FP16 FTZ;
// keeping 1e-5 in FP32 preserves exact parity on 183 active cut boundaries across the 55-scene suite).
#if defined(GL_ES) && !defined(GL_FRAGMENT_PRECISION_HIGH)
const float TIE_EPS = 1e-4;
float tieEps(float d) { return max(TIE_EPS, 1e-3 * d); }
#else
const float TIE_EPS = 1e-5;
float tieEps(float d) { return TIE_EPS; }
#endif

// Canonical 4-tier perceptual distance scale (YCbCr /255 units), shared across all decision passes
#define XBRZ_TIER_SAME     15.0  // indistinguishable / same flat color
#define XBRZ_TIER_TONE     20.0  // gentle shade / same tonal ramp
#define XBRZ_TIER_DISTINCT 40.0  // distinct edge / material boundary
#define XBRZ_TIER_STRONG   64.0  // high-contrast silhouette / hard outline

bool withinY255(vec3 a, vec3 b, float lim)
{
  return distSqY(a, b) < SQ255(lim);
}

bool withinEqY255(vec3 a, vec3 b, float lim)
{
  return distSqY(a, b) <= SQ255(lim);
}

// Unified geometric AA-ramp test from squared pairwise color distances (a2, b2, c2):
// returns 1.0 when the middle color projects strictly onto the segment of length sqrt(c2)
// and its exact perpendicular distance sits within min(relLim * sqrt(c2), absLim255/255).
// Exact D4-symmetric in (a2, b2) and sqrt-free (reuses squared distances already in registers).
vec4 geomRamp4(vec4 a2, vec4 b2, vec4 c2, float relLim, float absLim255)
{
  vec4 diff2 = a2 - b2;
  vec4 safeC2 = max(c2, vec4(SAFE_EPS));
  vec4 mono = vec4(lessThan(abs(diff2), c2));
  vec4 perpSq = max(vec4(0.0), 0.5 * (a2 + b2) - 0.25 * c2 - 0.25 * diff2 * (diff2 / safeC2));
  vec4 limSq = min(vec4(SQ255(absLim255)), (relLim * relLim) * c2);
  return mono * vec4(lessThanEqual(perpSq, limSq));
}
#define PY(x, y) toYCbCr(P(x, y))

#define at5x5(coord, o) PY((o).x, (o).y)

// the pixel at offset o (components -1, 0 or 1) of the 3x3
vec3 at3x3(vec2 o, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I)
{
  if (o.y < -0.5)
    return o.x < -0.5 ? A : (o.x > 0.5 ? C : B);
  if (o.y > 0.5)
    return o.x < -0.5 ? G : (o.x > 0.5 ? I : H);
  return o.x < -0.5 ? D : (o.x > 0.5 ? F : E);
}

bool alike(vec3 a, vec3 b) { return withinEqY255(a, b, XBRZ_ALIKE); }

// D4-invariant tie-breaker when two candidate neighbor distances are equal within TIE_EPS:
// breaks exact ties by color order (Y, Cb, Cr) so rotations and reflections pick the same color.
float pickSecond(float d1, float d2, vec3 c1, vec3 c2)
{
  float eps = tieEps(max(d1, d2));
  if (d1 + eps < d2) return 0.0;
  if (d2 + eps < d1) return 1.0;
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
  return distSqY(pixA, pixB) < (edge * 255.0 >= edgeLimit ? max(tolSq, SQ255(XBRZ_GUARD)) : tolSq);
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

// ============================================================================================
// helpers for rules 3 and 4
// ============================================================================================
float strokeEnds(vec3 p, vec3 q, vec3 T, vec3 Tplus, vec2 coord, vec2 oMinus)
{
  return float(!alike(p, T) && !alike(q, T) && !alike(p, Tplus) && !alike(p, at5x5(coord, oMinus)));
}

float wallAt(vec2 coord, vec2 t, vec3 T)
{
  bool l = alike(T, at5x5(coord, vec2(t.x - 1.0, t.y))), r = alike(T, at5x5(coord, vec2(t.x + 1.0, t.y)));
  if ((l && (r || alike(T, at5x5(coord, vec2(t.x - 2.0, t.y))))) || (r && alike(T, at5x5(coord, vec2(t.x + 2.0, t.y)))))
    return 1.0;
  bool u = alike(T, at5x5(coord, vec2(t.x, t.y - 1.0))), d = alike(T, at5x5(coord, vec2(t.x, t.y + 1.0)));
  return float((u && (d || alike(T, at5x5(coord, vec2(t.x, t.y - 2.0))))) || (d && alike(T, at5x5(coord, vec2(t.x, t.y + 2.0)))));
}

float runWall(vec3 E, vec2 coord, vec2 d, bool haveC2, vec3 c2in)
{
  // caller already confirmed alike(E, d) in 3x3 registers, so start at step 2
  vec3 c2 = haveC2 ? c2in : PY(2.0 * d.x, 2.0 * d.y);
  if (!alike(E, c2)) return wallAt(coord, 2.0 * d, c2);
  vec3 c3 = PY(3.0 * d.x, 3.0 * d.y);
  if (!alike(E, c3)) return wallAt(coord, 3.0 * d, c3);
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
    float wCG = 0.0;
    if (run.x + run.z > 0.0)
    {
      if (alike(C, E)) wCG = runWall(E, coord, vec2(1.0, -1.0), hTR, c2TR);
      if (wCG < 0.5 && alike(E, G)) wCG = runWall(E, coord, vec2(-1.0, 1.0), hBL, c2BL);
    }
    float wAI = 0.0;
    if (run.y + run.w > 0.0)
    {
      if (alike(E, I)) wAI = runWall(E, coord, vec2(1.0, 1.0), hBR, c2BR);
      if (wAI < 0.5 && alike(A, E)) wAI = runWall(E, coord, vec2(-1.0, -1.0), hTL, c2TL);
    }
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
// ============================================================================================
// 8. Line through an antialiasing pixel
// ============================================================================================
vec4 lineThroughAA(vec4 res, vec4 xbrz, vec4 contrast, vec3 B, vec3 D, vec3 F, vec3 H,
                   vec4 pairSq, float dEB, float dED, float dEF, float dEH)
{
  if (XBRZ_MINC <= 0.0)
    return res;
  vec4 bl = BLEND(res);
  vec4 cut = vec4(equal(bl, vec4(1.0))) * FLAG(res, BIT_LINE) * vec4(lessThan(res, vec4(BIT_BLOCKED)));
  vec4 sq = vec4(lessThan(contrast, vec4(XBRZ_MINC))) * vec4(greaterThan(BLEND(xbrz), vec4(0.0))) * FLAG(xbrz, BIT_LINE)
          * vec4(notEqual(bl, vec4(1.0))) * vec4(lessThan(res, vec4(BIT_BLOCKED)));
  vec4 pair = sq * cut.zwxy;
  if (dot(pair, vec4(1.0)) <= 0.0)
    return res;
  vec4 pairDist = sqrt(pairSq);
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

vec4 tilesBetweenWalls(vec4 res, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I)
{
  if (!(CRISP_RULES && max(max(res.x, res.y), max(res.z, res.w)) >= 128.0))
    return res;
  vec4 blk = vec4(greaterThanEqual(res, vec4(128.0))) * vec4(greaterThan(BLEND(res), vec4(0.0)));
  if (dot(blk, vec4(1.0)) <= 0.0)
    return res;
  vec4 sc = FLAG(res, BIT_SEC);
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
vec4 lineInOtherColor(vec4 res, vec3 A, vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I,
                      vec4 pairSq, vec4 dE4Sq, float dEB, float dED, float dEF, float dEH)
{
  if (XBRZ_MINC <= 0.0)
    return res;
  vec4 r = res;
  vec4 sh = FLAG(r, BIT_SHALLOW), st = FLAG(r, BIT_STEEP), sec = FLAG(r, BIT_SEC);
  vec4 tint = vec4(greaterThan(BLEND(r), vec4(0.0))) * FLAG(r, BIT_LINE) *
              abs(sh - st) * (sh * sec + st * (1.0 - sec)) * vec4(greaterThan(pairSq, vec4(max(tolSq, SQ255(XBRZ_TINT)))));
  if (dot(tint, vec4(1.0)) <= 0.0)
    return res;
  vec4 pShSq = vec4(distSqY(C, D), distSqY(B, I), distSqY(F, G), distSqY(A, H));
  vec4 pStSq = vec4(distSqY(B, G), distSqY(A, F), distSqY(C, H), distSqY(D, I));
  tint *= vec4(lessThan(sh * pShSq + st * pStSq, vec4(tolSq)));
  vec4 dE1Sq = dE4Sq.yxzw, dE2Sq = dE4Sq.xzwy;
  vec4 dPSq = mix(dE1Sq, dE2Sq, sec), dLSq = mix(dE2Sq, dE1Sq, sec);
  tint *= (1.0 - geomRamp4(dPSq, pairSq, dLSq, 0.24, 24.0));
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
  vec4 dE1 = vec4(dED, dEB, dEF, dEH);
  vec4 dE2 = vec4(dEB, dEF, dEH, dED);
  vec4 minOpp18 = vec4(min(dEF, dEH), min(dED, dEH), min(dEB, dED), min(dEB, dEF));
  vec4 keepShape18 = vec4(lessThan(minOpp18, 0.6 * min(dE1, dE2)));
  vec4 shape = lone ? (16.0 * sh + 64.0 * st + 32.0 * FLAG(r, BIT_TONE)) * (1.0 - max(stripes, keepShape18)) : vec4(0.0);
  res -= tint * dark * (shape - 8.0 * flip);
  res *= 1.0 - tint * (1.0 - dark);
  res -= 128.0 * vec4(greaterThanEqual(r, vec4(128.0))) * tint * dark;
  return res;
}
// ============================================================================================
// The corners of E, written once in one frame
// ============================================================================================
// Computes line blend flags for a cut corner; lineTests runs only when cornerCut passes.
float xbrzCorner(int own, int nbr0, int nbr4, float edge, float pairDSq,
                 vec3 B, vec3 C, vec3 D, vec3 E, vec3 F, vec3 G, vec3 H, vec3 I, vec3 altS, vec3 altT)
{
  if (!cornerCut(own, nbr0, nbr4, edge, E, G, H, I, F, C))
    return 0.0;
  bool needSh = neq(E, G) && neq(D, G);
  bool needSt = neq(E, C) && neq(B, C);
  float r = 4.0;
  if (!needSh && !needSt)
    return r;
  bool alt45s = eq(altS, H) && !eq(G, H);
  bool alt45t = eq(altT, F) && !eq(C, F);
  vec2 line = lineTests(F, G, H, C, E, pairDSq, alt45s, alt45t);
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

vec2 cornerLines(Win n)
{
  return lineTests(n.F, n.G, n.H, n.C, n.E, n.pairSq.z, eq(n.m1_p2, n.H) && !eq(n.G, n.H), eq(n.p2_m1, n.F) && !eq(n.C, n.F));
}

float cutFlags(Win n, vec2 line)
{
  float r = 4.0;
  if (neq(n.E, n.G) && neq(n.D, n.G)) r += line.x;
  if (neq(n.E, n.C) && neq(n.B, n.C)) r += line.y;
  return r;
}

float noLine(float r) { return BLEND(r) + BIT_SEC * FLAG(r, BIT_SEC); }

// 33. Hole in a thick stroke
float holeInStroke(Win n, float r)
{
  float ln = FLAG(r, BIT_LINE) * FLAG(r, BIT_SHALLOW) * FLAG(r, BIT_STEEP);
  float dEB = n.dE.x, dEF = n.dE.y, dED = n.dE.w;
  float dEFSq = dEF * dEF;
  if (ln > 0.5 && dEF * 255.0 >= 64.0 && eq(n.F,n.H) && eq(n.F,n.C) && eq(n.H,n.G) && neq(n.I,n.E) && neq(n.I,n.F)
      && (dEB * 255.0 < 30.0) && (dED * 255.0 < 30.0) && distSqY(n.I, n.F) < dEFSq && distSqY(n.I, n.E) < dEFSq
      && neq(n.I, n.p2_p1) && neq(n.I, n.p1_p2) && neq(n.F, n.p2_p1) && neq(n.F, n.p1_p2) && (eq(n.F, n.p2_p0) || eq(n.H, n.p0_p2)))
    return noLine(r);
  return r;
}

// 32. Lone pixel test redone on strong 2-color corners
float lonePixelRedone(Win n, vec4 r, ivec4 b)
{
  vec4 bl = BLEND(r);
  float ln = FLAG(r.z, BIT_LINE);
  float c4 = min(n.dE.y, n.dE.z) * 255.0;
  if (bl.z > 0.0 && ln < 0.5 && !((eq(n.E,n.D) && !eq(n.E,n.m2_p0)) || (eq(n.E,n.B) && !eq(n.E,n.p0_m2))) && bl.y == 0.0 && bl.w == 0.0
      && c4 >= 64.0 && b.z == BLEND_NORMAL && eq(n.F,n.H) && eq(n.F,n.C) && eq(n.H,n.G) && neq(n.F, n.p2_p0) && neq(n.H, n.p0_p2)
      && cornerCut(b.z, BLEND_NONE, BLEND_NONE, min(n.dE.y, n.dE.z), n.E, n.G, n.H, n.I, n.F, n.C))
    return cutFlags(n, cornerLines(n));
  return 0.0;
}
void main()
{
  //---------------------------------------
  // Input Pixel Mapping:  -|x|x|x|-
  //                       x|A|B|C|x
  //                       x|D|E|F|x
  //                       x|G|H|I|x
  //                       -|x|x|x|-

  gSrcInv = 1.0 / TextureSize;
  gSrcMax = (InputSize - 0.5) * gSrcInv;
  vec2 pos = fract(vTexCoord * TextureSize) - vec2(0.5, 0.5);
  vec2 coord = vTexCoord - pos * gSrcInv;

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

  // ============================================================================================
  // xBRZ: the reference decisions (only the line tests use DistShape and toneLine, rule 9)
  // ============================================================================================
  ivec4 blendResult = ivec4(pts);

  vec4 res = min(vec4(blendResult), vec4(1.0));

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

  if (blendResult.z >= BLEND_NORMAL) { ivec4 nb = strongClean.z > 0.5 ? nbrBlend : blendResult; res.z += xbrzCorner(blendResult.z, nb.y, nb.w, min(dEF, dEH), pairSq.z, B, C, D, E, F, G, H, I, N_m1_p2, N_p2_m1); }
  if (blendResult.w >= BLEND_NORMAL) { ivec4 nb = strongClean.w > 0.5 ? nbrBlend : blendResult; res.w += xbrzCorner(blendResult.w, nb.z, nb.x, min(dEH, dED), pairSq.w, F, I, B, E, H, A, D, G, N_m2_m1, N_p1_p2); }
  if (blendResult.x >= BLEND_NORMAL) { ivec4 nb = strongClean.x > 0.5 ? nbrBlend : blendResult; res.x += xbrzCorner(blendResult.x, nb.w, nb.y, min(dED, dEB), pairSq.x, H, G, F, E, D, C, B, A, N_p1_m2, N_m2_p1); }
  if (blendResult.y >= BLEND_NORMAL) { ivec4 nb = strongClean.y > 0.5 ? nbrBlend : blendResult; res.y += xbrzCorner(blendResult.y, nb.x, nb.z, min(dEB, dEF), pairSq.y, D, A, H, E, B, I, F, C, N_p2_p1, N_m1_m2); }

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
  res = diagonalRules(res, coord, A, B, C, D, E, F, G, H, I, pairSq, dE4Sq, dEB, dED, dEF, dEH);  // 2 to 7
  res = weakCorners(res, weak);                                                 // 1, weak corners
  res = lineThroughAA(res, xbrz, contrast, B, D, F, H, pairSq, dEB, dED, dEF, dEH);  // 8
  res = closedPixel(res, A, B, C, D, E, F, G, H, I);                            // 10
  res = tilesBetweenWalls(res, A, B, C, D, E, F, G, H, I);                      // 13
  res = lineInOtherColor(res, A, B, C, D, E, F, G, H, I, pairSq, dE4Sq, dEB, dED, dEF, dEH);  // 16, 18
  if (XBRZ_MINC > 0.0)                                                          // 32 & 33
  {
    vec4 eqPair = vec4(float(eq(B, D)), float(eq(B, F)), float(eq(F, H)), float(eq(H, D)));
    vec4 flankAny = vec4(float(eq(D, G) && eq(B, C)), float(eq(B, A) && eq(F, I)),
                         float(eq(F, C) && eq(H, G)), float(eq(H, I) && eq(D, A)));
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
  FRAG_OUT = res / 255.0;
}

#endif
