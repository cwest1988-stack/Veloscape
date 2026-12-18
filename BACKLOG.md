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

Nothing yet.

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

## Done

- 18 Dec 2026 — README rewritten to match the game (`2ea6381e`).
