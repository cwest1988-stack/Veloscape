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
- **Owner:** unassigned. Written for ChatGPT / Codex; Chris hands it over.
- **Evidence:** the stone house models come in sandstone, gritstone and honey Cotswold stone only, plus one
  limestone bungalow. Since V-011 each region asks for its own stone, so the Lakes (slate), Cornwall (granite)
  and others get the nearest stand-in, and Weardale's row houses are gritstone beside sandstone walls.
- **Plan:** `docs/briefs/regional_models.md`. Start with the sandstone copy of the C6 row house (section 8.5),
  which V-011's acceptance check needs.
- **Done when:** the models in section 10 of the brief are installed or held as it says, each batch has
  passed its section 11 checks and is committed separately as V-012, and Chris has chosen the looks it asks
  him about.

### V-013 No buildings in water
- **Owner:** Claude, on branch `water/banks` (worktree `.worktrees/water`).
- **Evidence:** on the Sogocycle route a bungalow stands in the Bridgewater Canal at km 4.61 (left going
  out, 45 m before the canal bridge), and a second bungalow's garden covers it at km 4.51. Chris, 19 Dec:
  "i saw a house in the canal on my so route". The builder's house checks look only at the land-cover grid,
  which holds water areas but not canals or rivers mapped as lines; the village-edge check tests one pixel
  (`scatter.py` `_fringe_houses`). The game then swaps in voxel plots that reach up to 7 m further forward.
  About 20 worlds have a building or garden over water: a bungalow over a river on Holme Moss (km 14.88), a
  barn in the sea on the Coast to Coast (s10 km 3.07). The game's farmyard water test reads each river
  point's level as its z (`furniture.gd` `_load_water_zones`), so it never sees a river.
- **Done when:** a scan of every world finds no house, barn, yard or shed whose drawn footprint (voxel plot
  or kit) overlaps water as the game draws it, and no crag, rock, bush or hedge standing in it; new builds
  place none there; the game, builder and existing tests pass.
- **Status, 19 Dec:** finished on branch `water/banks`; it goes to main with V-014. All 31 worlds: buildings in or
  by drawn water 120 → 0, other items in it 7,166 → 0, churches by water 4 → 0; fresh Weardale and Rookhope builds
  place none. Left as they are: the drive gate and post box of a dropped village-edge house (on dry ground), and
  ten mapped outlines in the demo worlds that only reach a stream's bank strip are dropped with it.

### V-014 Square, lined river and canal banks
- **Owner:** Claude, on branch `water/banks` (worktree `.worktrees/water`).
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

- 18 Dec 2026 — README rewritten to match the game (`2ea6381e`).
- 19 Dec 2026 — A fresh checkout of main crashed when a ride started (graphics device reset, 5 of 6 test
  rides at `38315ab8`). Gone once the main folder's uncommitted work was committed (`6495360a`): 4 of 4
  test rides with V-011 merged on top.
