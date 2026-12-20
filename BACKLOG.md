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

### V-015 Houses on housing estates the map hasn't drawn
- **Owner:** Claude. Merged to main on 20 Dec (e59382c2). V-013 and V-014 are on branch `water/banks`.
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
