# Veloscape roundabout rules

Owner, 2 Dec 2026. These rules are how every roundabout must look, mini or regular, in both the
normal game (`game/`) and HD-2D (`game_hd2d/`). Where older notes (CLAUDE.md "Roads pass of
19 Nov 2026", `docs/roadside_rules.md`) or the current code disagree, **these rules win**.

One rule set for all sizes: a mini roundabout is the same design drawn smaller, never a different
design. Everything below is worked out from just the ring's centre and outer radius `R`
(world.json `roundabouts` [{x, z, r}], turning loops the same), so the same input always gives
the same picture.

Picture: `docs/shots/roundabout_rules.svg` (regular and mini, drawn to the same scale).

---

## 1. Markings: only on the outer circle

- **The only painted line round the ring is on its outer edge.** It's one solid white edge line,
  running all the way round, on the outer circumference of the circulating carriageway, and
  broken only where a road joins.
- **The way in from each road:** a give-way line (double dashed white) laid along the outer
  circle across the mouth of that road, plus the white give-way triangle on the approach. The
  dashes follow the curve of the circle, not a straight chord.
- **Nothing painted inside the outer circle.** That means no lane lines, no centre lines, no
  arrows on the ring, and no white line round the island. The road ribbon's own centre and edge
  lines stop where the ring begins (they already do, `road.gd` ~913).
- **Mini roundabouts:** the island itself is the flat white painted disc (or low white dome).
  That disc is the island, not a marking. There's still no extra ring line round it.

## 2. Scale to fit

- **Line widths stay the same at every size** (they're real paint): edge line 0.10 m, give-way
  dashes 0.20 m wide, 0.6 m dash, 0.3 m gap (UK Traffic Signs Manual, ch. 5).
- **Everything else is set by `R`:**
  - **Mini or regular:** it's a mini if `R` is 14.5 m or less (29 m across, the UK definition), or if
    the island would be under 6 m. (Changed 2 Dec 2026 while building it: the first draft's "island
    under 2 m" would have made almost none of the owner's roundabouts minis.)
  - **Carriageway width** round the ring: `clamp(0.4 × R, 4.5, 8.0)` m.
  - **Island radius:** `R − carriageway width`, but never over the road the rider is drawn on
    (`ring radius − half width − 0.3 m`).
  - **Mini disc radius:** `clamp(0.15 × R, 1.0, 2.0)` m.
  - **Kerb, paving band and planting** on a raised island are fractions of the island radius, so
    they always fit inside it.
- **Entry markings fit their lane** (owner, 2 Dec 2026: "scale road markings to fit, especially the
  entry to junction markings"):
  - **Give-way dashes** run from the splitter's edge to the kerb, on the lane in only, with as many
    whole dashes as fit.
  - **Give-way triangle:** 3.75 × 1.25 m in a lane 2.6 m or wider, otherwise 2.8 × 0.9 m (narrower
    still if the lane is). It's centred across the lane between the splitter and the kerb, its base
    2 m back from the give-way line.
- **Dashes always fit whole.** Round any arc, pick the dash count so whole dashes fill it evenly:
  stretch the gap slightly rather than leave a half dash or a pile-up at the join. The same goes
  for kerb blocks and paving courses round the island.
- **No overlaps.** No marking, kerb or island piece may sit on top of another or poke past the
  outer circle.

## 3. Boundaries go all the way round

- **Hedges, walls and fences follow the outer circle all the way round.** They sit at one fixed
  distance back from the outer edge (the verge width of the road they came from) and run as a
  smooth curve, with no straight chords or zig-zags.
- **They only break where a road joins.** At each road they turn the corner into that road, along
  a curved bell-mouth, and carry on along it. They never just stop short of the roundabout or
  leave a gap on a plain stretch of curve.
- **Which type between two roads:** the arc between two roads keeps the type (hedge, wall or
  fence) of the road it starts from. If the two roads differ, it changes at the next road, never
  in the middle of an arc.
- **Plants and trees** may stand behind the boundary, but nothing (hedge, tree, bush, fence post)
  may sit on the carriageway or the verge in front of the boundary. The "keep clear" circle for
  roadside plants is the outer circle plus the verge, not a wider blanket.

## 4. Every road is split into a way in and a way out

Owner, 2 Dec 2026: "split road for entry and exit with markings or street furniture".

- **Every road that joins has a splitter.** That includes the route's own road and every side road,
  on loops and out-and-back routes alike. It's a teardrop-shaped island on the road's centre line
  that parts the lane going in from the lane coming out.
- **Its shape:** it starts at the outer circle and runs back along the road. The wide end faces the
  ring, and it narrows to a point away from it. Both lanes beside it keep their full width.
- **Regular roundabouts:** a raised, kerbed splitter island, with a keep-left bollard (yellow-lit,
  blue sign) at the end facing the arriving traffic. A second bollard at the ring end is
  optional.
- **Mini roundabouts:** a painted splitter instead (a white outline, hatched inside). There's no
  kerb and no bollard, because a mini has no room for raised islands.
- **Size, worked out from `R` like everything else, and scaled to the road:**
  - **Length:** `clamp(0.6 × R, 3, 12)` m.
  - **Width at the ring end:** `clamp(0.12 × R, 0.6, 2.5)` m, but each lane beside it keeps at
    least 2.5 m, so on an ordinary two-lane road it's narrower (never under 0.5 m).
  - **Painted instead of kerbed** when it comes out under 0.9 m wide, even on a regular
    roundabout.
  - **Never in the rider's way:** on the route it's kept 0.6 m clear of the riding line.
  - **Point:** a point.
- **Out-and-back routes,** where the way in and the way out are separate lanes before the ring: the
  ground between them is the splitter (kerbed, or flush and painted on a mini).
- **These are allowed under rule 1.** Splitters stand on the roads joining, outside the outer
  circle, so they're not "inner markings". Their outline and hatching are the only paint allowed
  on the approach besides the give-way line and triangle.

## 5. Same everywhere

- **One routine.** One routine builds every roundabout from `x, z, R`, whether it's a mapped
  roundabout, a turning loop, or a mini, and whether it's in the normal game or HD-2D. A mini
  just gets small numbers.
- **HD-2D:** HD-2D may use its own pixel-art textures (`tools/make_roundabout_pixel_art.py`),
  but the layout (where lines, kerbs and boundaries go) must be the same as above.

---

## Where it's built (2 Dec 2026)

Built in both games the same day; nothing in the builder changed, so no world needs rebuilding.

- **`scripts/roundabout_layout.gd`:** works out every size and line. The same file is in `game/`
  and `game_hd2d/`, so keep the two copies identical.
- **`scripts/segment_signs.gd`:** draws everything.
  - The island: `_island`.
  - The outer edge line: `_edge_line`.
  - Boundaries: `_perimeter_boundaries`. A timber fence on open upland, a hedge everywhere else
    (walls aren't drawn yet).
  - Splitters: `_arm_splitters`, plus `_splitters` for out-and-back lanes.
  - Give-way lines and triangles: `_rb_arm_entry` and `_side_give_ways`.
  - It prints one "Roundabout at ..." line per roundabout, listing its roads and splitter widths.
- **`scripts/road.gd`:** draws the ring's tarmac out to the island's edge. Side roads at a
  roundabout no longer paint their own straight give-way line.
- **HD-2D:** the hedges are HD-2D's pixel hedges. Plants are kept out to `r + 4.6 m` only (was
  `r + 8`).
- **Normal game:** the hedges are the hedge models.

## How to check a change

Look at each roundabout on the Demo Loop and New file 1 (km 0.56, 1.02, 3.25) from above and from
the rider's view, in both builds:

1. Is there a white line on the outer edge only, broken only at the roads joining?
2. Are the give-way dashes curved, whole, and evenly spaced?
3. Is there no paint inside the outer circle (other than a mini's white disc)?
4. Does the hedge, wall or fence follow the curve right round, turning into each road, with no
   gap?
5. Does every road joining have a splitter parting the way in from the way out (raised with a
   bollard on a regular roundabout, painted on a mini)?
6. Do a mini and a big roundabout look like the same design at two sizes?
