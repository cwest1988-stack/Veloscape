# Veloscape backlog

The single list of work for this project. Codex, Antigravity and Claude all read it; Chris sets the
priorities. Started 18 Dec 2026.

## Milestone

1. **Stable for daily riding.** Chris can train on it every day without errors, stutter or surprises.
2. **More content and features.** More to ride and more to earn, added without breaking the first.

Stability items come first whenever the two compete.

## How to use this file

- Take the top unowned item in **Now** unless Chris says otherwise. Put your name on it before you start.
- One item per commit. Put the item's ID in the commit message, for example `V-007 Remove reveal settings`.
- When an item is finished, move it to **Done** with the date and the commit. Don't delete it.
- If you find a new problem while working, add it to **Inbox**. Don't fix it in the same commit.
- An item is finished only when its **Done when** line is true and the checks in `AGENTS.md` pass.
- Chris: write anything you notice while riding in **Inbox**, in any words. Claude turns it into items.

Each item has an ID, an owner, the evidence for it, and a **Done when** line.

## Inbox

- **Wall art colours (found in V-011).** `tools/make_wall_pixel_art.py` cannot reproduce the committed lime,
  cotswold and gritstone wall pictures: those carry a colour grade (about 7-8 levels redder) that the tool
  doesn't apply. The five new stones (sand, slate, granite, red sandstone, whinstone) are plain tool output,
  so they may look a little cooler than the old three. Look at them side by side in the game; then either add
  the grade to the tool or regenerate all eight.
- **No church at turnaround villages (found in V-011).** `houses.plan_landmarks` skips stretches that are
  50% or more repeated road, so a village where an out-and-back route turns round (Rookhope, the far end of
  the Weardale test route) gets its house palette but no church or other landmark.
- **Game work the regional models wait for (V-011 brief).** Five items, G1-G5, in
  `docs/briefs/regional_models.md` section 7: a region allow-list for one-region house forms, farms and
  churches chosen by local stone, pubs by style, keeping new stone tones out of worlds without regions, and
  wiring up chapels, field barns, stiles, bilberry, bracken and hedge banks.
- **Missing Godot import files (found in V-013).** Commit 6495360a added 28 shop bike / logo pictures, two Oxanium
  fonts and `tools/render_shop_bikes.gd` without their `.import` / `.uid` files, so every Godot import makes 31 new files.
- **River levels far above the ground (found in V-013).** Many river and stream points in `water.json` stand well
  above the terrain, so the game draws their ribbons in the air: a stream on climb-snake-pass at (708, -854) is 89 m
  up, one on climb-holme-moss 71 m; 2287 of 10918 river points on climb-horseshoe-pass and 2840 of 5062 on c2c s10
  are more than 3 m up. V-014's bank walls would float with them, and V-013's 2 m height rule leaves out whatever
  stands under such a ribbon.
- **Green line across a junction (found in V-014).** On Sogocycle at km 4.64, by the canal bridge, a thin green
  line runs across the road where the side road's surface meets the main road. It is there with `--no-banks` too,
  so it is the road meshes' seam, not the banks.
- **Culverted stretches show the old stream bed (found in V-014).** Where a stream is culverted (water_banks.gd
  END_CULVERT), its line past the headwall is left as the builder carved and painted it. Next to the greater water
  its envelope fills most of it, but between two culverts (Sogocycle, the stream crossing the canal at about
  (-600, -250)) a short strip of bare mud bed shows with no water on it. Fill the culverted line to the bank beside
  it and give it grass, or draw nothing there at all.
- **A telegraph pole in the river (found in V-014).** On climb-bank-road-matlock at km 2.95 a road-prop pole stands in
  the middle of the river beside the road (with `--no-banks` too). Keep road-prop poles out of the drawn water
  (`WorldData.in_water`), as V-013 does for buildings and scatter.
- **Houses kept off a strip that is not drawn (found in V-014).** The builder and game keep buildings 3.2 m (river) and
  2.9 m (stream) past the drawn edge along the whole of every river and stream (`water_clear.py`, `water_map.gd`
  CLEAR_RIVER / CLEAR_STREAM), sized for the walls' coping and grass strip. With the banks natural away from the roads
  there is no strip there any more; the room now holds the bank bushes and fences. Decide whether to keep it.
- **Bank planting sees only its own tile's scenery (found in V-014).** `bank_planting.gd` counts houses (for the town
  thinning) and stops fences at walls, hedges, gates and buildings from the tile it plants alone, so a village or hedge
  just across a tile's edge is not seen. (The ground past the edge is read from the tile there.)
- **A natural river's mouth inside a walled one's strip (found in V-014).** On climb-bank-road-matlock at the route's
  start (about (-858, -1555)) two natural rivers meet a walled crossing piece; their first 5-8 m lie inside its water
  and grass strip, where the strip's ground covers their ribbon for a metre or two.
- **Buried stretches of rivers 4 m and wider (found in V-014).** The load-time channel carve (water_banks.gd
  `_carve_tile`) takes natural streams and rivers under 4 m wide only. Wider natural rivers keep the builder's carve,
  and some stretches of them still lie under the ground (trough-of-bowland near km 10.0).
- **Stream lines deep in the ground (found in V-014).** The carve lowers the ground at most 1 m, so where a stream's
  line runs more than that into the ground (a cutting, a steep bank; 0.1-0.4 % of the 1 m samples on the four test
  worlds) its ribbon is still partly hidden.
- **Long streams still carved through gardens (found in V-018).** V-018 hides the short stub by the house at
  climb-snake-pass km 15.52, but a long stream's carve still lowers the ground up to 1 m wherever its line runs,
  gardens included. Keep the carve off building plots (water_banks.gd `_read_plots` already reads them).
- **Culvert lines under hedges and walls (found in V-018).** The carried-on line to a headwall can pass under a
  roadside hedge or wall; the scatter then drops the hedge plants that stand in the water (water_map), leaving a gap
  the stone fills only in part (Sogocycle km 5.8). Leave a gap in the hedge or lay a short pipe under it instead.
- **Sloping water before a dropping headwall (found in V-018).** Where a downstream end falls to the ground at its
  headwall (snake-pass km 18.18: up to 2 m over 13 m), the drawn ribbon is a flat sheet tilted along the slope. A small
  fall or a step of riffles would read better.
- **Journey sections get no stream carve (found in V-014).** `world_data.gd _load_banks` returns before the banks for
  a journey section, so on worlds/c2c the streams stay buried until it is rebuilt with the new builder. The carve is
  pointwise and needs no section levels, so it could run alone there.
- **Bank planting under floating streams (found in V-014).** `bank_planting.gd`'s "water shows" test counts ground far
  under the ribbon as showing, so bushes and fences are planted under the streams that float (snake-pass ~1 km,
  holme-moss ~0.9 km over 1.5 m up). Leave those out until "River levels far above the ground" is fixed.
- **A crash on quitting after a screenshot (found in V-014).** One of ten `--screenshot` runs (climb-trough-of-bowland,
  `--start-km=3.40 --camera=chase`) saved its picture and then exited with a segmentation fault (exit 139).
- **Grounds inside estates (found in V-015).** School, hospital and church grounds mapped inside a housing
  polygon get houses (Bishop Auckland test loop, km 1.23). `landcover.classify()` drops those polygons, so it
  needs a "not housing" land class.
- **Estates that back onto the road (found in V-015).** Drawn or undrawn, they get lawns and railings, not
  rear fences or garden walls: Chris's Sunderland loop km 5.4-6.9, and its trunk dual carriageway, km 7-8.
- **Houses beside town cycle paths (found in V-015).** The housing rule is off on paths, so C2C s10 still has
  no houses; Roker marina's houses beside the path are lost. A frontage test for paths could bring them back.
- **Short gaps on both sides (found in V-015).** A park, school or short trunk roundabout under 200 m with no
  housing on either side gets houses on both sides, as drawn towns already do. A fix needs a "town park both
  sides" state that stays one place, with no speed signs, no fringe houses and no new village.
- **Smaller V-015 gaps.** Primary-class dual carriageways still take the housing rule (the route has no dual
  carriageway flag). Real estates under 250 m are dropped (St Peter's Wharf, 150 m). Caravan sites mapped
  only as `tourism=caravan_site` polygons, or as housing land without a caravan tag, still count as housing.
  Side streets judge road class by their first way only. `regions` counts the sea in its town-land share, so
  a seafront estate can be dealt a village palette. `junctions._STREETS["housing"]` keeps the plan alive at
  module level. `builder/veloscape_builder/ceiling.py` has mixed line endings at HEAD.

- **Moire rings on the ground in the middle distance (found in V-017).** From the drone, 20-80 m out, the terrain's
  pixel-art ground shows faint concentric rings (climb-snake-pass km 20.78, old ochre heath and new heath alike): the
  shader reads the tile at full detail (textureLod 0, terrain.gdshader) after snapping to the texel grid, so texel
  detail smaller than a screen pixel aliases. Fade to the mipmapped colour sooner where a texel is under a pixel.

## Now

### V-001 Script error on every start (Go Ride minimap)
- **Owner:** Claude. Fixed in `game_hd2d/scripts/go_ride_page.gd`, not yet run in the game.
- **Evidence:** all 30 game logs from 17 Dec have four `Out of bounds get index` errors at
  `WorldData._head_ext (world_data.gd:903)`, called from `go_ride_page.gd` `set_minimap_world`. The menu
  preview is a route-only load with no smoothed headings, and the page called `pose_at()` on it.
- **Done when:** a fresh start writes a log with no `SCRIPT ERROR` lines, and the Go Ride minimap shows
  the selected route with the marker at its start.

### V-002 A working way to run the checks from this checkout
- **Owner:** Chris.
- **Evidence:** this checkout has no `.venv` and no `tools/godot`, and `godot` is not on PATH. The smoke
  test in `AGENTS.md` and `Veloscape.bat` cannot run from a fresh shell here.
- **Done when:** either `setup.bat` has been run in this checkout, or `AGENTS.md` says where Godot and
  Python live on this machine, and the smoke test command works as written.

### V-003 One command that must pass before a commit
- **Owner:** unassigned. Needs V-002.
- **Evidence:** on 17 Dec, three starts failed to compile `main.gd` because of parse errors in
  `garage_pixel_art.gd`. They were fixed later that evening, but nothing would have stopped a commit.
  The tests exist but nothing runs them together: six scripts in `game_hd2d/tests` (run with
  `--headless --path game_hd2d --script res://tests/<name>.gd`) and three in `bridge`
  (`python -m unittest`).
- **Done when:** one script at the repository root imports the project headless, fails on any script
  error, runs every test in `game_hd2d/tests` and `bridge`, and exits non-zero on failure. `AGENTS.md`
  names it as the check to run before every commit.

### V-004 Agree a frame-rate target and a fixed benchmark
- **Owner:** Chris to set the target; then unassigned.
- **Evidence:** Codex's audits on 17 Dec (Intel Arc 140T, High quality, FSR 2 Quality) measured 45 to
  48 FPS on a moving ride after its GPU pass, and 30 to 35 FPS in the later building and foliage test.
  Sun shadows cost about 6 ms of a 21 ms frame. Each audit used its own run, so the numbers don't compare.
- **Done when:** this file states a target (frame rate, quality level, route, start km, duration) and a
  single command that produces the numbers, so every later performance change is measured the same way.

### V-005 Remove the leftover VR reveal settings
- **Owner:** unassigned.
- **Evidence:** the VR reveal mode is gone, but Settings still shows *Reveal ahead*, *Reveal behind* and
  *Reveal beside road*, and the menu describes Settings as "Rider, trainer, graphics, and world style"
  (`menu.gd`).
- **Done when:** those three controls and the "world style" wording are gone, or each is shown to still
  change something in the ride.

### V-011 British regional rules for world generation
- **Owner:** Claude, on branch `worldgen/british-regions` (worktree `.worktrees/worldgen`).
- **Evidence:** the builder's only regional input is one word per world ("stone" if the route averages
  over 150 m, else "brick", `build.py` `_region_style`). Field walls are grey limestone in every world
  unless launched with `--wall-stone`. House finishes are dealt by a 420 m hash: a measured Weardale
  village had 4.9 different wall finishes within 150 m of each house, 40% of them Cotswold honey stone.
  The moor line is 300 m everywhere, and hedges are 46% of boundaries at 200-300 m in the North Pennines.
  Chris, 18 Dec: "set rules based on the map, biomes, elevations ... a very british feel, similar style
  architecture in areas, with same stone used".
- **Plan:** `docs/british_regions.md`. Missing models go to ChatGPT / Codex via `docs/briefs/regional_models.md`.
- **Status, 19 Dec:** merged into main, on top of `6495360a`. The builder, region-table
  and game tests pass, builds are repeatable, and a world built without regions matches the old builder.
  One S10 point fails: on the Weardale test build 31 of 40 stone houses (78%, target 90%) match the wall
  stone next to them, because there is no sandstone row-house model yet (V-012 makes it first). Also
  waiting on Chris's answers to D-4, D-5 and D-6 below.
- **Done when:** the acceptance list in `docs/british_regions.md` (S10) passes, and Chris has ridden one
  rebuilt route and one retrofitted route.

### V-012 Regional house models
- **Owner:** Codex. M1 reviewed. The owner approved the C6 sandstone pilot, which is installed.
- **C6 check:** the offline Weardale preview selected the new model for three loaded rows. Wave 1
  awaits the honey-stone and legacy-world choices in the brief.
- **M1 review:** `docs/shots/regional_models/M1/`. Sandstone, gritstone and Teesdale whitewash
  are installed. Limestone is held for G2. The offline Stanhope preview confirmed farm selection
  by category and exposed the expected stone mismatch (gritstone farm in a sandstone region).
- **Evidence:** the stone house models come in sandstone, gritstone and honey Cotswold stone only, plus one
  limestone bungalow. Since V-011 each region asks for its own stone, so the Lakes (slate), Cornwall (granite)
  and others get the nearest stand-in, and Weardale's row houses are gritstone beside sandstone walls.
- **Plan:** `docs/briefs/regional_models.md`. Start with the sandstone copy of the C6 row house (section 8.5),
  which V-011's acceptance check needs.
- **Done when:** the models in section 10 of the brief are installed or held as it says, each batch has
  passed its section 11 checks and is committed separately as V-012, and Chris has chosen the looks it asks
  him about.

### V-014 Square, lined river and canal banks
- **Owner:** Claude. Merged to main on 21 Dec (951fb245, 2337ea9c), with V-013.
- **Evidence:** nothing draws a bank. Rivers and canals are a soft V carved into the grass (`water.py`,
  the channel carve), rock-textured where steep, with crags down the sides. The Bridgewater Canal on the
  Sogocycle route sits 4-5 m below the fields for 1.9 km, because canal levels use the river rule (lowest
  ground so far downstream). Chris, 19 Dec: "line river banks and canal banks and make them more square".
  He chose brick canal walls with stone coping, a gravel towpath on one side and a grass edge on the other;
  stone walls with coping along every river and stream; and canals lifted to field level.
- **Done when:** existing worlds show a flat bed, upright lined walls with coping and a flat top along every
  river, canal and stream, meeting bridges cleanly; the Sogocycle canal sits about half a metre below its
  towpath at field level and still passes under its road bridge; nothing floats or sinks beside the banks;
  the tests pass; and Chris has ridden past it.
- **Status, 19 Dec:** the Sogocycle canal is lifted and lined (uncommitted on `water/banks`); rivers and streams
  are not walled yet. Chris's ride found a raised grass block by the bridge at km 4.64. The cause: the ground
  within one 2 m texel of the water is pulled down below it, and past a strip narrowed or raised by a road that
  pull showed as a ditch up to 1.7 m deep in front of the strip's skirt. Fixed with a grass apron past each
  strip's edge that follows the ground as it would be without that pull (`water_banks.dry_heights`,
  `bank_mesh._apron`).
- **Status, 20 Dec:** the canal is committed (951fb245). Rivers and streams are now walled too (uncommitted): stone
  walls in the field-wall stone, coping per side from the bank (D13), grass strips, and floating parts left as
  ribbons. Still to do: junctions (streams meeting the canal or a river, headwalls and culverts) and load time (the
  plan and stamp take ~17 s on climb-trough-of-bowland; meshes 817k triangles there, over the 120k budget).
- **Status, 20 Dec (junctions):** done, uncommitted. A lesser water (canal > river > stream, then the wider, then the
  earlier water.json entry) is cut back where any of its section comes within the greater's strip + 1 m, at a side
  road with no bridge, and where it ends by the road (the builder's cut): a stone headwall with coping and a dark
  culvert mouth; the greater's walls run on. Two waters both 4 m wide or more meet open: the lesser runs into the
  greater's water and the walls of both stop round the mouth. Ends on Sogocycle: 16 culverts (3 streams into the
  canal), trough-of-bowland 66 culverts and 1 open, snake-pass 63 culverts. Still to do: load time and triangles.
- **Status, 20 Dec (load time):** done, uncommitted. The stamp runs its tiles on the worker threads, each row only over
  its segment's slab; the plan skips the road-side rule away from roads and side roads, and steps the wall-break and
  culvert walks over segments nothing comes near; the meshes are made per run on the worker threads, and a stream's
  apron is coarser (2 m along, 2 across). Plan, stamp and base give exactly the same results as before. Banks time
  at load (plan + stamp + base + meshes): Sogocycle 1.75 s (was ~6.3 s), matlock 2.5 s, trough-of-bowland 5.3 s (was
  ~23 s), snake-pass 5.4 s (was ~26 s). Triangles: Sogocycle 165k, snake-pass 580k, trough 631k, at most 22.8k in a
  tile (was 973k and 39k on snake-pass). Still to do: snake-pass and trough are over the 3 s aim. The plan (~1.8-2 s)
  and the meshes (~2.7-2.9 s) are the rest; worker threads barely help either (GDScript with many small calls and
  allocations got about 1.2x on 16 cores, where the stamp's plain loops got 6-8x). Next steps: fold more of the
  plan's walks into plain loops, and merge near-straight stretches in the mesh (spec 5.4.1).
- **Status, 20 Dec (checker's fixes):** done, uncommitted. New cliffs: the envelope now changes the ground at most
  0.6 m per metre left to where it stops (REACH across, 16 m past a cut, culvert or open end, the end of a clipped
  end's reach), near a road's or a visible lake's texels at most 0.6 m per metre from them, and a last pass relaxes
  its texels against their neighbours; behind a culvert's headwall the old bed is filled up towards the strip. A
  river or stream sunk in a gorge or perched on a valley side (the envelope would still move the ground over 3 m where
  it eases out, or beside the road) is "steep": unwalled, its old ribbon, like a floating one. New steps over 3 m
  (the stamp now counts them): trough-of-bowland 1573 → 15, snake-pass 588 → 1, holme-moss 692 → 31, horseshoe
  651 → 78, matlock 140 → 10, Sogocycle 0. Steep-skipped: trough 1.4 km, curbar 0.6 km, others 0-0.25 km. Also:
  the coping slope limit is on the road-side rule's raise for rivers and streams (snake-pass's 49 m wall is gone);
  junction ends are walked again after trimming (matlock and curbar pass); two streams meeting at a confluence are no
  longer one run folded through it; `--banks=` no longer hides the ribbons of kinds it leaves unwalled; pieces under
  40 m between two culverts are culverted too; free river and stream ends get a headwall, and every headwall a grass
  deck 2.2 m deep at the strip's height behind it (its stone stood ~1 m proud of the dip there); river and stream
  coping is darker (the wall shader takes the vertex tint as linear: 0.45 of the stone tint now); Christmas trees and plantations keep off the banks (`hd_forestry.gd`). Still to do: load time is worse, not
  better: snake-pass 6.1 s and trough 6.3-6.6 s (plan 2.4-2.7 s, stamp ~0.55 s, base ~0.2 s, meshes 2.8-3.0 s) against
  the 3 s aim; and two places by roads keep a new step over 5 m (matlock's 22 m river piece between two lake parts
  under its road bridge, 6.8 m; a culvert on curbar-edge, 5.0 m).
- **Status, 20 Dec (natural banks):** Chris rode the walled rivers and turned them down: "keep the sides natural, maybe
  add bushes and fences at the edges, and only add sides when they go under the road". Uncommitted, on top of the
  walled version: rivers and streams are now their old ribbon in the builder's channel (no walls, strips or ground
  edits), walled only where they go under a road or side road (the stone walls and coping, max(6 m, width) past the
  road, ending in a flat cap into the natural bank), where a stream meets the canal (its culvert stays), and 4.5 m
  before an end the builder cut by the road where the line heads into it (a culvert headwall). A narrow stream (under
  3 m) under the road with no bridge is culverted both sides. Canals are unchanged. Crossings walled: Sogocycle 10
  stream pieces (66 m), trough-of-bowland 4 river (142 m) and 16 stream (72 m), snake-pass 4 stream (18 m), matlock 14
  river (758 m). Banks at load (plan + stamp + base + meshes, GUI, with a game running beside): Sogocycle ~1.9 s
  against ~1.7 s canal-only, trough ~0.6 s, snake-pass ~0.43 s, holme-moss ~0.5 s, matlock ~0.95 s (over the aim of
  canal-only + 0.6 s; ~150 ms of each mesh time is one-off material set-up; matlock re-measured after the checker's
  fixes below: ~0.25 s). Still to do: bushes and fences along the natural banks (stage 2).
- **Status, 20 Dec (bank planting):** done, uncommitted. Along both banks of every natural river and stream stretch
  (`bank_planting.gd`, added to each tile's builder scenery as Scatter reads it on its worker thread, so nothing new to
  draw): clumps of the builder's bush 0.5-2.5 m back from the drawn water's edge (rivers a slot every 9 m, 65%
  planted, 2-3 bushes 1.4-3 m tall; streams every 14 m, 50%, 1-3 bushes 0.9-2.1 m; on the moor smaller scrub, 40% of it
  gorse; fewer in woods, parks and villages, none with 8 or more houses within ~48 m), and stock fences 2.65-3.85 m
  out (hd_wire.gd's post-and-wire, one block in five post-and-rail) along pasture and field banks only, in 15 m blocks,
  62% fenced, a bank fenced at all over 75% of 180 m stretches, runs of three pieces or more. Nothing on the road or
  its verge (3 m past the half width), side roads, the lined banks, any water (and fences 1.6 m clear of any water's
  edge), buildings or drives; fences stop 1.5 m short of the builder's walls, hedges and fences and 4 m short of gates
  and stiles. Seeded by the stretch and its place along it, so a tile always looks the same. Whole worlds (headless
  test): Sogocycle 676 bushes, 2.8 km of fence; snake-pass 1879 bushes, 753 gorse, 3.3 km of fence; trough-of-bowland
  7801 bushes, 168 gorse, 20.5 km; matlock 3176 bushes, 8.3 km; holme-moss 1690 bushes, 548 gorse, 1.75 km. Load:
  the set-up is 3-24 ms in "scatter + line"; the rest runs on the scatter workers (up to ~80 ms a tile on one thread).
  `--no-bank-planting` turns it off, and `--no-banks` too. Forestry also keeps 1.2 m off natural ribbons. Test:
  `tests/test_bank_planting.gd`. Still to do: Chris to ride it; the frame rate was not measured (MultiMesh rows like
  the builder's own bushes and fences); a fence near a tile's edge is only checked against its own tile's walls and
  hedges; tracks the map has but the game does not draw are not known, so a fence may cross one.
- **Status, 20 Dec (checker's fixes to the natural banks):** done, uncommitted. The checker found the walled pieces
  too long and in the wrong places, and planting along water nobody can see. Now:
  - A river or stream is walled from where its line goes under the road or a side road to where it leaves it,
    CROSS_EXT (6 m) past that, plus at most twice its half width where only a face is still on the road (a skewed
    crossing). Matlock's runs of 72-117 m alongside the road are 20-71 m now.
  - A line on the road that comes off it on the side it went on is the map's line astray along the road (matlock's
    Derwent beside the A6), not a crossing: natural (6 stretches on matlock).
  - The ends the builder cut 13 m short of the road stay natural: no culvert headwalls standing alone in fields and
    gardens 10-15 m from the road, and with them the green decks on the moor go. Culverts are left only where a
    stream meets the canal (Sogocycle, 3) and under a road or side road with no bridge.
  - A river's stretch under 40 m between two visible lakes stays natural (matlock's piece under its road bridge, with
    its 6.8 m step: matlock now has no new step over 3 m).
  - Past a walled piece's end the envelope no longer raises the ground over a natural ribbon (matlock km 2.95 buried
    its river beside the road). Natural ribbon newly buried by edits: trough 24 → 0 m, matlock 24 → 0 m.
  - Planting only where the water shows (the ground at the line at least 0.1 m under the ribbon at 4 of 5 points along
    the slot or 15 m block), no bushes in a roadside crop field (fences only there), each bush set back by its crown
    from the water's edge and the walled pieces' coping, and the ground past a tile's edge read from the tile there.
    Most natural streams lie under the ground (the Inbox item), so planting falls: Sogocycle 5 bushes and 46 m of
    fence (was 676 and 2.8 km), snake-pass 171 bushes and gorse (was 2632), trough-of-bowland 5484 and 11.6 km (was
    7969 and 20.5 km), matlock 2297 and 5.8 km, holme-moss 550 and 0.7 km.
  - Crossings walled: Sogocycle 5 stream pieces (44 m, all at the canal), trough-of-bowland 4 river (110 m),
    snake-pass none (its streams are all cut short of the road), matlock 10 river (348 m), holme-moss 2 river (67 m).
  - Tests: test_river_banks checks each walled piece's length against its stretch on the road, that every culvert
    stands by a road, side road or canal, and runs on matlock and holme-moss too; test_bank_planting checks crowns,
    crop fields and that the planting stands by water that shows.
  Still to do: Chris to ride it; the buried natural streams (Inbox) are now the main thing between him and the bushes
  and fences he asked for.
- **Status, 20 Dec (buried streams; Chris: "Fix buried streams"):** done, uncommitted. The builder cut a stream's
  channel to the nearest of its points 4 m apart, half its width wide, so a stream was a chain of round pits and its
  drawn ribbon lay under the ground beside them on most of its length. Now:
  - As a world loads (water_banks.gd `_carve_tile`, on the stamp's worker threads) the ground along every natural
    stream, and river under 4 m wide, is lowered, never raised: a bed 0.1 x width + 0.15 m (0.35-0.6) under the
    ribbon out to width / 2 - 0.5 m, banks rising 0.25 m per m to the ground, the cut at most 1 m and at most 0.25 x
    the metres left to the ribbon's edge + 4 m. Then relaxed so no step between neighbouring texels grows by more
    than 0.5 m or past 35 degrees, worked 4 texels past each tile's edge so the two tiles agree. Not within 2 texels of
    a road texel, in a visible lake, or on a canal's stamp or a walled run's water, coping or strip. Ribbon heights
    are unchanged. The bed is painted as the water bed, and the banks lose crop-field soil and most rock paint.
  - Drawn ground at the line at least 0.1 m under the ribbon (1 m samples, LOD 0): Sogocycle 16 → 99.2 %,
    trough-of-bowland 25 → 99.7 %, snake-pass 26 → 100 %, matlock 19 → 99.1 %. Ribbon area showing: 17 → 98.7 %,
    27 → 99.2 %, 29 → 99.7 %, 17 → 97.6 %. Texels lowered: 15.5k, 42.9k, 92.6k, 11.5k; the deepest cut is 1 m.
  - The builder (water.py `Channels`) cuts the same channel, measured to the line (points 0.5 m apart); an offline
    Rookhope Lane build: line above the ribbon 52 → 2 %, ribbon area showing 32 → 97 %.
  - Crop cards keep off a river's or stream's bank strip (its clearance, where the bushes and fences go), and no grass
    or crop card stands near enough to a ribbon's edge to lean over it (hd_grass.gd, `WaterMap.ribbon_near`). The
    roadside plants (ground_cover.gd) keep out of the water. Streams and narrow rivers get a darker, more opaque
    water with less foam (water.gdshader min_depth / foam_k / alpha_min; lakes, rivers and the canal unchanged).
  - `--no-stream-carve` turns the carve off; the load prints a `STREAMS:` line. snake-pass, with no walled water,
    now has banks (the carve alone). Load: the carve runs on the stamp's workers (0.3-1.6 s of worker time); the
    stamp grows by 30-130 ms (snake-pass, which had none, 210-250 ms).
  - Bank planting comes back with the water (test_bank_planting): Sogocycle 646 bushes, 8 gorse, 2.7 km of fence
    (was 5 and 46 m); snake-pass 1876 bushes, 775 gorse, 2.7 km (was 171 in all); trough-of-bowland 7267 bushes,
    129 gorse, 20.5 km (was 5484 and 11.6 km).
  - Tests: new `tests/test_stream_carve.gd` (the line and ribbon on every natural stream, every carved texel: never
    raised, off the roads, lakes and walled zones, no grown step) and `builder/tests/test_water_channel.py`.
  Still to do: Chris to ride it. Stretches whose line lies more than 1 m into the ground (0.1-0.4 % of samples) stay
  partly hidden; a stream along a hillside keeps its low bank as it is.
- **Status, 21 Dec (checker's fixes to the buried streams):** done, uncommitted. The checker found:
  - The builder took streams under 4 m wide out of `river_data` / `river_tree`, where side-road bridges, rail spans,
    track paths and house plots look water up: an offline Rookhope Lane build lost its side-road bridge over a stream
    and moved its church across the road. Now every water stays there and only the old carve leaves the narrow ones
    to `Channels` (water.py `_wide_tree`); the rebuild has the bridge back ("Side-road bridges: 1 over water") and the
    church where it was (km 4.78 L, 68 m up). One cottage plot 12.5 m from a 2.5 m stream is still turned down as
    "steep" (its corner is on the new channel's bank). New builder test `test_streams_still_found_as_water`.
  - Far off the channels broke into dashes: the terrain's coarser LODs (a vertex every 4 or 8 m) sampled past them.
    Each carved tile now has a channel ceiling (the ribbon's level - 0.15 m at the texels under it, or the carved
    ground where that is higher), and terrain.gdshader takes the lowest within +-chan_k texels where vertices are 2
    texels apart or more (before the canopy's raise; at LOD 0 nothing changes). Line at least 0.1 m under its
    ribbon, vertex every 4 m / 8 m: Sogocycle 79 / 33 % -> 99.9 / 100 %, trough 86 / 41 -> 100 / 100, snake 86 / 41
    -> 100 / 100, matlock 84 / 38 -> 100 / 100, holme 90 / 50 -> 100 / 100 (test_stream_carve now measures it).
  - Tall rapeseed on the near bank hid half a stream from the drone (Sogocycle km 5.76, trough km 17.33). A crop
    card now keeps 1.75 x its height and half its width further from the bank strip (hd_grass.gd CROP_SHADE): the
    whole ribbon shows, in a grass margin.
  - A brown rim round square ends and along the edges (the bed's full mud paint, spread by the filtered and
    mipmapped weights): the bed now takes a little mud (BED_MUD 80 of 255); Sogocycle km 11.24 and 3.66 are grass.
  - A dark straight bar where a stream met a wider river or a lake (trough km 13.21): a stream's ribbon now stops at
    the wider water's edge and fades to its look over its last 8 m (water.gd `_clip_wide`, water.gdshader fade_on).
  - Streams whose line floats more than 1.5 m over the ground at most of their points (the builder's levels) are
    drawn with the river water as before, not the dark stream water (snake 1.06 km, holme 0.87 km, trough 0.05 km).
  - The STREAMS line now says "steps grown by more than 0.5 m or past 35 degrees" (0 everywhere) and also counts
    steps over 0.5 m where there were none (Sogocycle 593, trough 5373, snake 14220, matlock 1093, holme 9206; all
    within 35 degrees, at most 1 m). The rule taken: a bank may slope up to 35 degrees, so a 0.5-1.0 m step between
    2 m texels on a hillside bank is allowed; capping every step at 0.5 m flattened the channel on hillsides.
  - Not a fault: the 109 texels of walled envelope the carve lowers on Sogocycle are a walled stream crossing's
    (by (-604, -1428), its ends cut, the stream going on natural), not the canal's; the canal is unchanged.
  Still to do: Chris to ride it; the frame rate with the new planting was not measured.
- **Status, 21 Dec (merged):** the natural banks, bank planting and stream channels are committed (2337ea9c) on top
  of the canal (951fb245) and merged to main with V-013. A final check reran every test, the Sogocycle ride and an
  offline Rookhope Lane build. Waiting for Chris to ride it; then it moves to Done.

### V-015 Houses on housing estates the map hasn't drawn
- **Owner:** Claude. Merged to main on 20 Dec (e59382c2).
- **Evidence:** Chris, 19 Dec, after riding a GPX loop through Sunderland's southern suburbs on another PC:
  "hardly any houses where rendered, why?". A stretch of road gets houses only where OpenStreetMap has at least
  about 6 building outlines within 50 m (`plan.py` `_town_mask`; side streets use the same test in
  `junctions.py` `_built_up`). Mapped housing land without outlines becomes lawns and railings. Round his loop
  the estates' streets are mapped but almost no houses: about 0.2-1 km of the 9.1 km counts as built-up
  against about 7 km of housing beside the road. The Coast to Coast's Sunderland section (s10) has no houses at
  all for the same reason. Where outlines are drawn (Lymm, Matlock, Whitehaven) towns get 60-250 houses per km.
- **Done when:** the builder treats roads beside mapped housing land as built-up where outlines are missing,
  for the route and its side streets; routes with well-mapped towns and open country build as before; the
  builder tests pass; and Chris has rebuilt and ridden his loop. (Settlement sizing needs no change: an undrawn
  estate inland is already a town by its share of town land, `regions.URBAN_CTX_SHARE`. A seafront one can
  size as a village there, because that share counts the sea; only its palette differs. The C2C's s10 keeps
  no houses: it rides a cycle path, which is left to the outline rule.)
- **Status 20 Dec:** on main and pushed; not yet ridden. Builder tests pass (54). Weardale
  and Rookhope build identically to before; Morpeth and Hexham plan identically. Undrawn estates near Bishop
  Auckland go from 0 to 7.2 km built-up and 3,800 houses. On the street map, Chris's loop goes from 0.2 to
  4.5 km built-up of 9.1 km. Waiting for Chris to rebuild and ride it on the PC that has the Tyne and Wear map.
  Drawn villages that an estate joins into one town lose their village churches (Durham, Consett), by design.

### V-016 Zwift Click v2: both pods, and the gradient felt on time
- **Owner:** Claude. On branch `devices/clicks-gradient`, not merged.
- **Evidence:** Chris, 20 Dec: "can you look into the zwift clicks, only one connected at a time, so couldnt shift up
  and down. also the gradient feel kicks in too late. theres a lag between seeing 8% and feeling it". No bridge log
  from that ride is on this PC, so the Click's fault is not confirmed; the code had these faults:
  - both pods started connecting at the same moment; two pods found without their type byte share the name
    "Zwift Click", and a sleeping one was then looked for by name and given the other pod's address;
  - a pod found without its type byte got the Click v1 handshake;
  - a press on the right pod comes from both pods and was passed on twice;
  - the left pod's "-" is dead unless Zwift's own app unlocked the pod that day, and nothing said so.
  The trainer was told the gradient 4 m ahead, eased at 1% a second: an 8% ramp was complete several seconds late.
- **Done when:** both pods connect and stay; + and - shift once per press; with the left pod locked or absent Y on
  the right pod shifts down and the Devices page says why; the trainer's resistance arrives as the rider reaches
  the climb; the bridge tests pass; and Chris has ridden it with the Clicks.
- **Status 20 Dec:** built. Bridge: controllers connect one at a time, are never moved by name, the states of
  the pods are merged, an `FF 03` frame marks a pod locked, Y stands in for "-" without a working left pod. Game:
  the trainer gets the mean gradient of the road 1 to 4 s ahead at the rider's speed (`main.gd` `_grade_ahead`,
  `--trainer-lead=N`), eased at up to 3% a second. Bridge tests pass (48, six new with two pretend pods); a test
  ride starts. Not tried on real Clicks or a real trainer: the 2.5 s lead is an estimate. A lone right pod may
  still drop after about a minute idle (docs/zwift_controllers.md 9.3). The installed build has the old bridge
  until a new install build is made.

### V-017 Feather the edge of the moorland heather
- **Owner:** Claude. Merged to main on 21 Dec (branch `moor/heather-edge`); Chris approved the look from screenshots.
- **Evidence:** Chris, 21 Dec, from a screenshot of climb-snake-pass km 20.8: "feather the edge of the heather, i notice
  on one image there is just a clear line of heather stopping on a hill side ... a gradual fade away, not a clear
  line". The moor carpet (hd_grass.gd `_pick_moor`, ZONE_UPLAND) ran at full density to FIELD_END (18 m past the
  tarmac) on both sides and stopped there, a straight line across the hillside.
- **Done when:** the carpet thins out over several metres with an edge that wanders along the road and leaves
  clumps past it; nothing else changes; the game runs with no new errors.
- **Status, 21 Dec:** built, uncommitted. `moor_keep` thins the carpet out from 8-26 m to nothing by 32 m: the fade's
  middle wanders 14-26 m out along the road, each side its own, and clumps stand past it; cards grow lower towards the
  edge. The chunks' visibility margin grows to CARD_REACH (38 m) to match. Snake-pass km 20.78: the first chunk's
  cards fall 5791 -> 5316 (near) and 2930 -> 2640 (far). Other zones are unchanged.
- **Status, 21 Dec (moor ground):** Chris asked why the heather does not cover the whole field (the carpet is drawn
  only near the road; beyond it the moor is the terrain's heath layer, a flat ochre cut from a photo, mean
  (125, 93, 25)) and chose to repaint it. `tools/make_pixel_art.py` now draws the heath tile itself (`heath_tile`):
  drifts of olive moss and dark heather, rust heather, pale grass tips and grey stone, in the carpet's colours, at
  lower contrast than the old tile (moire, Inbox). New heath_albedo / _far / _normal (flat) in textures_px and
  textures_px32 (only those files: made with --dest into scratch and copied). Snake-pass km 20.78 on screen: ground
  beyond the carpet (162, 110, 35) -> (87, 85, 63), the carpet (87, 84, 55).

### V-018 Streams that reach the road
- **Owner:** Claude. Merged to main on 21 Dec (branch `streams/road-ends`); Chris approved it from screenshots.
- **Evidence:** Chris, 21 Dec: "Fix the streams". The builder (water.py SMALL_CLEAR) cuts each stream about 13 m short
  of the road, so since V-014 showed them they end as square pools 15-20 m from the road with the carved bed running on
  past the square end as a dry hollow (Sogocycle km 1.82, 3.79, 5.8, 9.25, 11.2; snake-pass km 18.15), and a 4-point
  stub at snake-pass km 15.52 was a 1 m trench in a lawn beside a house.
- **Done when:** a stream end heading to the road (or with another end across it) runs on to a low stone culvert
  headwall at the foot of the verge, with water showing up to it and nothing carved behind it; other free ends are
  round, the bed stopping with them; the stub by the house is gone; the canal, walled crossings, river banks and bank
  planting are unchanged; existing worlds are fixed at load (no rebuild); the game runs with no new errors.
- **Status, 21 Dec:** built in the game only (water_banks.gd `_road_ends` / `_carry_on`, bank_mesh.gd `_head_stone`,
  water.gd round ends, water_map.gd, world_data.gd). An end within 16 m of the road's edge heading toward it (or with
  a paired end across) is carried on along its heading to the last texel before the road's; the carve there may cut
  1.5 m (else 1 m), and a downstream end may fall up to 2 m to the ground at the stone. No culvert where the ground
  along the way stands more than 1.3 m over the water or 0.3 m under it, within 9 m of a house or garden wall, or
  where other water is in the way; those ends are rounded. Lines under 20 m by a house are hidden. Ends (culverts /
  round / not culverted / stubs hidden): Sogocycle 5 (50 m) / 12 / 3 / 0; snake-pass 1 (13 m) / 126 / 23 / 1 (the km
  15.52 stub); trough-of-bowland 10 (109 m) / 78 / 28 / 0. Checks: test_stream_carve 121 (new: every end by the road
  is a headwall, round or joined; water shows before each headwall; nothing carved behind it; no bed past a round
  end), test_canal_banks 12550 (water 5975 points W -0.133, strip 4440 top -0.090, L 24.51, unchanged), river_banks
  1114, bank_planting 273093, all passed; builder test_water_channel 7 and test_water_clear 12 pass; the Sogocycle
  ride test rides with only the 11 known errors. Steps over 0.5 m where there were none on Sogocycle 593 -> 597;
  steps from the carve to the road's texels behind the headwalls (not counted as new steps) 43 / 6 / 48.

## Next

### V-006 Ride start time
- **Evidence:** about 32 seconds from start to riding in every audit run on 17 Dec.
- **Done when:** a target is agreed under V-004 and met, or the time is shown to be unavoidable and the
  loading screen says what it is doing throughout.

### V-007 Video memory
- **Evidence:** about 4.8 GB reported at 17 seconds into a ride, on a GPU that shares system memory.
- **Done when:** the biggest users are listed with sizes, and Chris has chosen which to reduce.

### V-008 Stop files changing when nothing changed
- **Evidence:** four `.import` files (splash, two fonts, icon) show as modified after every run, with
  line-ending differences only.
- **Done when:** `git status` is clean after starting and closing the game on an unchanged checkout.

### V-009 Stale references in code and docs
- **Evidence:** the header of `game_hd2d/scripts/models.gd` points to `tools/prepare_wall_model.py`,
  `tools/import_tree_pack.py` and an `assets/models/wall/` slot, none of which exist.
  `tools/c2c_route/README.md` points to a "Journeys" section of a `CLAUDE.md` that isn't in the repo.
- **Done when:** each reference is either removed or points at something that exists.

### V-010 Is the old title page still used?
- **Evidence:** `menu.gd` still builds a "title" page (`_build_title`, about 250 lines), but the game
  opens on the town map and nothing in the menu code shows that page.
- **Done when:** the page is removed, or the way to reach it is written down here.

## Content and features

These need Chris's choices before they become items. One line each is enough.

- **Climbs:** all 100 have GPX files in `climbs/gpx`; 14 are built in `worlds/`. Which should be built
  next, or should they stay build-on-demand?
- **Journeys:** one so far (Coast to Coast). Which route next?
- **Workouts:** five built in and one `.zwo`. Which sessions do you actually want to ride?
- **Velodromes:** two venues. More, or enough?
- **Shops and challenges:** anything missing that you'd want to earn?

## Decisions for Chris

- **D-1 Personal bests in source control.** `worlds/sample-peak-loop/climb_bests.json` holds your attempt
  history and is tracked, while `AGENTS.md` says to keep ride history out of source control. Move bests to
  the game's user data folder, or untrack these files and keep them where they are?
- **D-2 Commit size.** The last two feature commits changed 76 and 40 files. The rule above (one item per
  commit) is the proposed fix. Say if you'd rather keep large commits.
- **D-3 Who does what.** Should UI and art go to one tool and engine and performance work to the other,
  or whichever is free?
- **D-4 Moor line in the North Pennines (V-011).** It is now 400 m, as planned, up from 300 m. On Rookhope
  Lane the 4.4 km of open moor and its 5 bothies are gone; on the Crawleyside climb the moor shrinks from
  3.9 km to 0.4 km and its 4 bothies go. Keep 400 m, or lower it to about 330-350 m?
- **D-5 Walls in hedge-bank country (V-011).** In Cornwall, Devon, Pembrokeshire, Dartmoor, the Isle of
  Man and Snowdonia, drystone walls now start only above the hedge line, even on steep ground. That also
  takes walls off Snowdonia's valley floors (Betws-y-Coed, Beddgelert, the foot of the Llanberis Pass).
  Claude's suggestion: keep it for the south-west and Pembrokeshire, and make Snowdonia's lowland walls
  instead of banks.
- **D-6 South Yorkshire coalfield (V-011).** Sheffield, Chesterfield, Barnsley, Leeds and the towns around
  them are now red-brick country, not gritstone. Stone villages in the same belt (Wortley, Grenoside,
  Silkstone, and most of the Pea Royd Lane lead-in) turned red with them. Add a separate coalfield region
  with brick towns and stone villages?

## Done

- 21 Dec 2026 — V-022 Oncoming rider perspective (`d7c4ab8d`, Codex). Added higher views, finer
  approach angles and a road-aligned shadow. Verified both sides at two elevations with
  `tools/test_oncoming.gd` and a chase-camera pass on Sogocycle.

- 21 Dec 2026 — V-021 Pixel riders for oncoming traffic (`512901c9`, Codex). Both Garage v14 riders on
  the Aeroad and SuperSix through SpriteRider. 16 views and 8 pedal frames per kit. Verified a live
  pass, all four sheets and camera directions with `tools/test_oncoming.gd` and a studio preview.

- 21 Dec 2026 — V-020 Random oncoming cyclists (`690bb04f`, Codex). One animated Classic rider with
  varied kit and pace on outdoor rides. Checked left and right traffic, loop seams, ring avoidance,
  open ends and reset with `tools/test_oncoming.gd`. Verified a pass on Sogocycle in chase view.

- 21 Dec 2026 — V-019 Match ride scenery to the pixel art (`9a7ebddf`, Codex). 42 models, 71 shared
  textures. Seasonal foliage, rail bridges, embankments, bank masonry, metalwork and pigeons use the
  pixel grid. `tools/check_scenery.gd` verified 84 near and far meshes before sprite substitution.
  Sogocycle spring km 4.017 and autumn km 4.64 reached gameplay.

- 18 Dec 2026 — README rewritten to match the game (`2ea6381e`).
- 19 Dec 2026 — A fresh checkout of main crashed when a ride started (graphics device reset, 5 of 6 test
  rides at `38315ab8`). Gone once the main folder's uncommitted work was committed (`6495360a`): 4 of 4
  test rides with V-011 merged on top.
- 21 Dec 2026 — V-013 No buildings in water (`5896601a`, merged to main with V-014). All 31 worlds: buildings in or
  by drawn water 120 → 0, other items in it 7,166 → 0; fresh Weardale and Rookhope builds place none.
