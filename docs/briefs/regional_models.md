# Brief: regional models for Veloscape (for ChatGPT / OpenAI Codex)

Backlog item V-011 (British regional rules), the model part. Written 18 Dec 2026 for ChatGPT / OpenAI Codex
working in this repository, and for the owner to read. The contract with the game is
`docs/british_regions.md` (sections S5 to S8). This brief asks for models, textures and offline tools only.
It changes nothing in the game or the builder.

"You" below is the AI tool doing the work. "The owner" is the person who owns Veloscape and approves every look.
"Claude" is the other AI tool, which makes the game-side changes listed in section 7.

---

## 1. Purpose

Veloscape now works out which British region each village is in and which stone it is built of (Cotswolds:
honey oolite; Eden valley: red sandstone; Lake District: slate-stone; Weardale: buff sandstone, and so on).
The houses, field walls, gateposts and bridges of a village then share that stone. The game can only show this
when it has a building in that stone. Where it has none, it shows the village's second finish (render or brick)
instead of a wrong stone.

What exists today (110 voxel models in `assets/models_voxel`, measured 18 Dec 2026):

- Buff and dark Pennine stone houses: the `Dale_Stone_*` models, `C4_Gritstone` and `C6_Stone_Row`.
- Two honey Cotswold cottages and one grey limestone bungalow.
- Four churches: dark gritstone, honey, flint and brick.
- One stone farmyard (`F1_Stone_Bank_Barn`), and it has a large red-brick outbuilding.
- Plenty of red brick, buff brick and render.
- No red sandstone, slate-stone, granite or whinstone building of any kind.
- No stone pub or render pub. Both pubs are red brick.
- No chapel, no field barn, no sheepfold, no stone stile.

So today the Lake District and the Eden valley would come out as brick, render or Pennine stone towns. The
Cotswolds have only two honey cottage models, and the stone farm on every upland climb has a brick shed.

This brief asks for three things, in this order of value:

1. **A re-tone tool** (`tools/voxel_retone.py`). It makes honey, red sandstone, slate-stone, grey, dark and
   granite variants of the existing stone houses by re-colouring only their stone, roof and garden-wall texture
   cells. It needs no new modelling and keeps the approved pixel look. This is the cheapest large improvement.
2. **New voxel buildings** in the existing style, in the owner's priority order (section 10).
3. **A few pixel-art pieces**: stone stiles and gateposts, bilberry and bracken, and Cornish and Devon hedge banks.

Every delivery is checked by a format checker and rendered for the owner to approve. Buildings are also tested
in a world built "as if" it were in the right region.

---

## 2. Before you start

- Read `AGENTS.md`: backlog items, one item per commit with its ID in the message, and the smoke test. Then read
  `docs/british_regions.md`, at least S5 to S8.
- These V-011 parts must be on `main` before you start:
  - `assets/models_voxel/styles.json` (S7).
  - The wall families `sand`, `slate`, `granite`, `redsand` and `whin` in
    `assets/textures_hd2d/country/wall.json` (S8).
  - `--region` and `VELOSCAPE_REGION` on `builder/build_world.py` (S3).

  If any of them is missing from your checkout, do only the parts that do not depend on it: the checker, the
  voxel plot writer and new buildings. Tell the owner what is missing. Do not make your own version of a
  missing file.

  When this brief was written, `styles.json` and the five wall families existed on the V-011 branch
  (`worldgen/british-regions`) but were not yet committed. `--region` was not yet in `build_world.py`.
- Work in batches, in the order of section 10. For each batch:
  - It gets a backlog item. Ask the owner for its ID, or add it under Inbox in `BACKLOG.md`.
  - It is one commit with that ID in the message.
  - Make the check sheets of section 11.
  - Get the owner's OK before you start the next batch of the same kind.
- Use the project's Python: `.venv\Scripts\python.exe`, made by `setup.bat`. Use numpy, scipy and Pillow only.
  Run scripts with `-I -B`. Do not add packages: the owner's Windows policy blocks compiled extras.
- Determinism matters. The same inputs must give byte-identical outputs. Use seeded `numpy.random.default_rng`
  only. Do not use `hash()`, the clock, set order or numpy's global random state.
- No downloads and no uploads (section 12).

---

## 3. How the game uses a voxel model (read this once)

`game_hd2d/scripts/voxel_houses.gd` reads every `.glb` file in these folders of `assets/models_voxel/`:
`terrace`, `cottage_row`, `cottage`, `semi`, `detached`, `bungalow`, `church`, `shop`, `pub`, `store`, `school`,
`apartment` and `farm`.

- **No registration step.** A new file in one of those folders is in the game at the next start. There is no
  card, no builder change and no world rebuild. The game caches each model by its file's modified time.
- **Any plot of the kind.** Every model of a set can be dealt onto any builder plot of that kind. So a terrace
  model must suit both Victorian and post-war terrace plots.
- **How models are chosen.**
  - Worlds with a regions block: by the `styles.json` finish and, for stone, the tone (S6).
  - Older worlds and worlds outside Britain: by keywords in the **file name** (section 6).
- **Rows and neighbours.**
  - Terraces and cottage rows are dealt per 60 m cell, so a whole row shows one model.
  - All other houses are dealt per 14 m cell, so neighbours differ. Semi, detached, bungalow and cottage
    therefore need 4 to 7 variants per stone to avoid a village of clones. The owner orders sets of
    "several varieties" for this reason.
- **Placement.** The game puts the front-most point of the model (largest z) on the back of the pavement and
  centres it in x. A model wider than its plot card is shrunk, to 75% at most (section 4.3).
- **Farmyards** come from `farm/` and are dealt by `furniture.gd`, one per farm.
- **Churches** come from `church/`, one per village.
- **Pubs** are dealt per plot. Today they ignore finish. See G3 in section 7.
- **Not read.** Folders the list above does not name are not read: `chapel`, `field_barn`, `sheepfold`, `_hold`.
  That is deliberate (section 7).

The original tool that made the installed models is **not in the repository**. `tools/voxel_cottages` writes a
different format: a 256 x 1 palette texture and other plot sizes. Its output cannot be used as it is. Its massing
helpers (plot, walls, gable and hip roofs, dormers, porches, drystone, lychgate, churchyard) are still useful.

Do not trust model names for their look. Several names contradict what the model shows:

- `B5_Buff_Brick` shows red brick.
- `B2_1960s_Brick_Gable` shows buff brick, but its name deals it as red.
- Most `Dale_Stone_*` names still carry their brick original's words (`Red_Brick`, `Brown_Brick`, `Tile_Hung`).
- `R02_Terrace_All_Brick_Slate`, `Dale_Stone_R02_*` and `C2_Cotswold_Stone` have orange clay-tile roofs.
- `K3_Flint_Bellcote` reads as render by name.

`styles.json` records what each model really shows. Use it, not the name.

---

## 4. The voxel plot format (hard specification)

Every installed model matches the rules below. A new model must match them too. `tools/check_voxel_plot.py`
(section 9.1) tests every rule.

### 4.1 File

- One binary glTF 2.0 file (`.glb`). Top-level keys: `accessors`, `asset`, `bufferViews`, `buffers`, `images`,
  `materials`, `meshes`, `nodes`, `samplers`, `scene`, `scenes`, `textures`. The asset block is
  `{"version": "2.0"}`.
- Exactly one scene, one node (`{"mesh": 0}`, with no transform), one mesh, one primitive and one material.
- Primitive attributes are `POSITION`, `NORMAL` and `TEXCOORD_0` only. Indices are unsigned 16-bit, so there are
  at most 65,535 vertices. The mode is triangles. There are no vertex colours, tangents or skins.
- The material is
  `{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicFactor": 0},
  "emissiveTexture": {"index": 1}, "emissiveFactor": [0.82, 0.72, 0.58]}`.
- There is one sampler, `{"magFilter": 9728, "minFilter": 9984}` (nearest). There are two textures, both using it.
- There are two images, embedded in the binary chunk through buffer views (not data URIs, not external files).
  Both are PNG, RGB (no alpha) and exactly **1280 x 1280**:
  - image 0 is the albedo atlas;
  - image 1 is the emissive atlas.

  The game builds its day/night window material only when both are exactly 1280 x 1280.

### 4.2 Geometry

- Units are metres, with Y up.
- **The pivot is the centre of the plot at ground level.** The bounding box is centred on x = 0 (installed
  models are within 0.55 m) and on z = 0 (installed: exactly 0, one semi +0.17).
- **The front faces +Z (the street).** The largest z of the model is the plot's front boundary: the face of the
  front garden wall, the railings or the forecourt edge.
  - Make it exactly half the plot depth: 8.50 m for houses, 7.00 for pubs and shops, 9.50 for churches and
    chapels, 9.00 for farms. Every installed model does this, except one semi at 8.84.
  - Nothing may stick out beyond it: no car, sign, step or bay. If anything does, the game pushes the whole plot
    back from the pavement.
- Build on a **0.2 m voxel grid**. That is the look, as stated in `assets/models_voxel/PACK_README.txt`.
  - Centring and fit offsets of a few millimetres are fine; the installed models have them.
  - Roof planes may be true slopes, as on the installed models.
- Give the model a **skirt below ground** to y = -0.46 m (most houses, churches, farms) or -0.65 m (shops, pubs
  and some houses), so it never floats on a slope. The `HW_` models have none (bottom at 0.0), so the checker
  allows -0.70 to 0.0. New models must have the skirt.
- Plots fill their whole width. Terraced units and cottage rows have their party walls at x = ±width/2, no side
  windows, and garden walls and railings running to both plot edges, so neighbours join into a row. A **semi**
  is one model holding **both** halves.

### 4.3 Plot sizes and width limits

The game shrinks a model wider than its kit card: `scale = clamp(card width / model width, 0.75, 1.0)`. A garage
card adds 3.7 m. Shrinking scales the height and depth too, so keep at or under the "keep" width. Never exceed
the last column.

| set (folder) | installed plots, w x d (m) | installed height (m) | kit cards it lands on (width, m) | keep width at or under | never wider than |
|---|---|---|---|---|---|
| terrace | 5.20 (HW_ 5.68) x 17.0 | 9.9-11.6 | 5.0 Victorian, 5.4 post-war | 5.2 | 6.6 |
| cottage_row | 5.20 x 17.0 | 9.4-9.7 | 5.2 | 5.2 | 6.9 |
| cottage | 8.63 (HW_ 11.0) x 17.0 | 8.5-9.5 | 8.2 double, 8.6 dormer | 8.6 | 10.9 |
| semi (a pair) | 13.0-16.2 x 17.0 | 9.5-11.6 | 16.4 (1960s), 18.2 (1930s) | 16.2 | 21.8 |
| detached | 9.2-15.9 x 17.0 | 7.3-11.6 | 9.4 villa; 12.3 and 13.7 with garage | 9.4, or 12.3 with a garage | 12.5 |
| bungalow | 10.1-12.2 x 17.0 | 5.6-9.1 | 14.1 and 14.7 with garage | 14.0 | 18.8 |
| church | 22.0 x 19.0 | 11.6-19.8 | 22.0 | 22.0 | 22.0 |
| pub | 13.13 x 14.0 | 11.5-11.7 | 24.0 | 13.2 (match the set) | 16.0 |
| farm | 26.0 x 18.0 | 7.2-9.3 | fixed 26.0 (voxel_houses.gd) | 26.0 | 26.0 |
| chapel (new, not read yet) | 22.0 x 19.0 (the church plot) | at most 16 | church plot | 22.0 | 22.0 |
| field_barn (new, not read yet) | 12.0 x 10.0 | at most 8 | none yet | 12.0 | 12.0 |
| sheepfold (new, not read yet) | 12.0 x 12.0 | at most 2.0 | none yet | 12.0 | 12.0 |

Depths are exact. Houses are 17.0 m (installed 17.0-17.33), pubs 14.0, churches and chapels 19.0, farms 18.0.

### 4.4 The atlas

- The albedo atlas is an **8 x 8 grid of 160 px cells**. Each used cell holds one **tileable** pixel-art
  material, such as brick, stone, slate, clay tile, render, grass, path or timber. Cells are counted from the top
  left, row = floor(v x 8) and column = floor(u x 8), as glTF and the game count them.
- **The texel density is exactly 12 px per metre** on every face (measured median 12.0 on every installed model).
  A cell covers 13.3 m. Faces longer than about 13 m must be split, because UVs never wrap.
- **All three UVs of every triangle lie inside one cell** (true for 100% of installed triangles). A face's UVs sit
  at an offset inside its cell. Installed faces use in-cell positions 0 to 157 px.
- Unused cells are pure black (0, 0, 0) in both atlases.
- **Material cells.**
  - The centre pixel (80, 80) must **not** be near black in albedo: R+G+B of at least 8.
  - It must be dark in the emissive atlas: R+G+B of at most 20.

  The game takes any cell with a lit centre for a lantern and paints it grey.
- **Small flat-coloured details** (railings, gutters, door paint) may use the swatch convention: a strip of small
  flat squares along the top of an otherwise black cell, as in `terrace/R02_Terrace_All_Brick_Slate.glb` cell
  (5, 0). Keep bluish swatches out of the first 34 px of the cell, or the game may take them for a window.
- **Prefer copying cells from installed models** (and re-colouring them, section 8) to drawing new ones. The
  installed cells are the approved look. Keep any copied cell's pixels whole, so it stays tileable.

### 4.5 Window sprites and night lights

The game's night lighting finds windows and lamps by looking at the atlases (`voxel_houses.gd`
`_classify_atlas`). Copy the sprites; do not draw your own. The reference model the game itself uses is
`semi/01_Red_Brick_Classic.glb`:

| sprite | cell in the reference | what the game does |
|---|---|---|
| dark framed window: 32 x 32 sprite at the cell's top left, the rest of the cell black | (2, 4) | dark glass by day, warm glow at night |
| lit window: albedo sprite plus a glowing 32 x 32 emissive sprite in the same place | (3, 1) | replaced by dark glass by day, lit at night |
| lit door glass | (2, 6) | dark glass by day, lit at night |
| lantern: the whole 160 px cell glowing in the emissive atlas | (3, 0) | frosted glass by day, lamp at night |

- A sprite cell must be black at its centre, with nothing coloured beyond 33 px from its top-left corner. A
  shop window (glow beyond 34 px) is the only exception.
- The emissive atlas is black everywhere except lit window and door sprites, lanterns and shopfront glow, each in
  the same cell position as its albedo sprite.
- Never put lettering in a sprite or a cell.

### 4.6 Budgets

Triangle limits, with the installed range for each set (measured 18 Dec 2026):

| set | at most | installed |
|---|---|---|
| terrace, cottage_row | 2,500 | 1,004-2,074 |
| cottage, semi, detached, bungalow | 6,600 | 1,720-6,524 |
| pub, church, chapel | 6,000 | 3,648-5,194 |
| farm | 4,000 | 2,426-3,320 |
| shop, store, school | 4,500 | 1,146-4,126 |
| apartment | 7,500 | 3,414-7,438 |
| field_barn | 2,000 | — |
| sheepfold | 1,500 | — |

- Merge coplanar voxel faces of one material into rectangles (greedy meshing).
- File size at most 700 KB. Installed files are 165 to 684 KB.

### 4.7 Look

- **Voxel style for buildings**, as in the installed set: 0.2 m voxels, chunky readable forms, flat
  pixel-art materials at 12 px/m, nearest filtering. This is the owner's decision (15 Dec 2026: "Make full swap").
- Pixel art comes from structural rules with designed palettes. The owner asked for "Octopath Traveller style
  2.5D pixel art". He turned down painted procedural patterns, smooth photos on a fine grid and a screen-wide
  pixel filter (`tools/make_house_pixel_art.py`, 28 Nov 2026). **No photo textures. No AI-painted textures
  pasted onto faces.**
- **No text anywhere**:
  - no pub names, no shop names, no chapel names;
  - date stones are blank tablets;
  - fascias are plain colour bands (the owner: "rather just a coloured strip and no text").
- **Low stone garden walls in the house's stone.** For stone houses, the front boundary is a low coped wall
  (0.9 to 1.2 m) in the same stone, optionally with railings. Never a brick garden wall in front of stone or
  whitewash (the owner, 20 Nov 2026), and never timber panel fencing in stone country.
- Chimneys:
  - Every house built before about 1965 has at least one chimney stack with clay pots.
  - Stacks are stone in the north, in Wales and in Scotland; brick on many southern houses.
  - Roof pitches by covering: Welsh slate and stone flags 30-40 degrees; pantiles and Scots slate 40-45 degrees;
    plain tiles, stone slates and thatch 45-55 degrees.
- Colours below come from the V-011 research: vernacular architecture, and landscape, boundaries and vegetation.
  Those research files are not in the repository, so the values are given here in full. Colours marked
  *(suggested)* have no research source and are only a starting point.
  - All colours are estimates of weathered material in overcast light, so tune them by eye in the game.
  - Relative differences matter more than exact values: gold Cotswold against grey-black gritstone against white
    limestone against red sandstone.

---

## 5. The `styles.json` entry every new model must add

`assets/models_voxel/styles.json` (S7) is the game's record of what each model shows. Its format is fixed by S7:

```json
{"version": 1, "models": {
  "<set>/<file>.glb": {"finish": "red|light|yellow|stone", "tone": "<stone key>",
                       "church": "dark|honey|flint|brick", "farm": "stone|timber|dutch|modern|brick"}
}}
```

Rules:

- Add exactly one entry per new file. The key is the folder and file name, with a forward slash. Use only these
  four keys and only the listed values. Do not add other keys.
- `finish` is required for every building:
  - `red` = red, brown or dark brick;
  - `light` = render, roughcast, pebbledash, whitewash, limewash or painted;
  - `yellow` = buff or yellow brick;
  - `stone` = bare stone.
- `tone` is required when `finish` is `stone`. It is one of the eight stone keys:

| key | stone | example regions (S1 ids; `builder/veloscape_builder/data/regions_gb.json` is the authority) | research colours |
|---|---|---|---|
| `lime` | grey limestone | white_peak, kendal_limestone, purbeck_portland, durham_magnesian_coast | White Peak #B9B7AE, Kendal #AFAEA6, Purbeck #A9A698, Magnesian #CDBF95 |
| `cots` | honey oolite (also Ham stone) | cotswolds, somerset_lias_ham, limestone_ironstone_belt | north #C4A060, central #C5B58C, Bath #C9C2AA, Ham #B98E55 |
| `grit` | dark gritstone | pennine_gritstone, north_staffs_edge, bowland | rural #8A7F6A, sooty #4F4A42 to #5B5448 |
| `sand` | buff sandstone | north_pennines, teesdale, northumberland, yorkshire_dales | #A2937A (weathered #8C8068), Dales #9A9078 |
| `slate` | slate-stone | lake_district, north_wales_slate, mid_west_wales | Lakes #6F7872, North Wales #6A6C6E |
| `granite` | granite | cornwall, dartmoor, north_east_scotland | Cornwall #8E8A82, Dartmoor #8B8880, Aberdeen #9A9C9C |
| `redsand` | red sandstone | eden_valley, west_cumbria, scottish_borders_galloway | Eden #9B5545, Dumfries #A0574A, Marches #9A5A48 |
| `whin` | whinstone, dolerite, basalt | northumberland, scottish_borders_galloway, northern_ireland | #4B4E50, greywacke #6B6860 |

- `church` is required for models in `church/`, and allowed for chapels (section 10, M6).
- `farm` is required for models in `farm/`.
- Keep every existing entry and the file's layout: a top-level `"notes"` string, then `"models"` sorted by key,
  one entry per line. Add your entries in key order. Your commit's diff of `styles.json` must show additions only.
- Some installed entries break the rules above, on purpose or for now. Leave them alone:
  - shops, stores, schools, flats and pubs have `{}` or a finish only where their walls show one clearly;
  - `farm/F1_Stone_Bank_Barn.glb` is `{"finish": "stone", "farm": "stone"}`, with no tone;
  - `bungalow/B5_Buff_Brick.glb` is red brick, whatever its name says.

  The strict checks of 9.1 apply to your new files only.
- Models parked in `_hold` (section 7) get their entry in `assets/models_voxel/_hold/styles_hold.json`, in the
  same format, under the key they will have when installed (for example `"terrace/Sunderland_Cottage_A.glb"`).
  When the owner installs one, its entry moves to `styles.json`.

What the game does with a stone house when the village's stone has no model (S6): it tries stand-ins, then falls
back to the village's second finish. It never uses "any stone".

| village stone | stand-ins |
|---|---|
| sand | grit, lime |
| grit | sand |
| whin, slate | grit, sand |
| lime, granite | lime, sand |
| cots | none |
| redsand | red brick |

This is why honey (`cots`), red sandstone and slate-stone models matter most.

---

## 6. Naming

- File names are ASCII letters, digits and underscores, ending `.glb`, and unique within the folder. Follow the
  existing pattern `<Prefix>_<Code>_<Words>.glb`.
- **The name still sets the look in old worlds.** Worlds without a regions block deal by keywords in the file
  name (`voxel_houses.gd finish_of`). Every name must give the same family as its `styles.json` finish. The check:

```python
def finish_of(name):            # = voxel_houses.gd finish_of, applied to the lower-case file name
    n = name.lower()
    if any(w in n for w in ("stone", "grit", "cotswold")): return "stone"
    if any(w in n for w in ("yellow", "buff")): return "yellow"
    if any(w in n for w in ("white", "render", "pebbledash", "roughcast", "cream", "thatch", "lakeland", "flint")):
        return "light"
    return "red"
```

- Watch for accidental keywords:
  - "Whitehaven" contains "white", so it reads as light.
  - "Buffer" contains "buff", so it reads as yellow.
  - "Lakeland" reads as light even on a stone house.
  - "Flint" reads as light.

  Stone names must contain `stone` (`Limestone`, `Sandstone`, `Gritstone` and `Slate_Stone` all do).
- Re-tone prefixes are fixed in section 8: `Honey_Stone_`, `Red_Sandstone_`, `Slate_Stone_`, `Grey_Limestone_`,
  `Dark_Gritstone_`, `Sandstone_`, `Granite_Stone_` and `Whin_Stone_`. Do not reuse the existing prefixes
  `Dale_Stone_`, `HW_` or `Modern_`.
- Never rename, overwrite or delete an installed model. Adding a model changes which model stands on which plot
  in existing worlds, because dealing hashes over the sorted file list. That is expected; mention it in your
  report.

---

## 7. Where each model goes: install now, or hold

The V-011 game rules deal houses by finish and stone. They do not yet deal farms or churches by stone, they may
not deal pubs by finish, and they cannot keep a house form to one region. To stop a red sandstone farm turning up
in Weardale, follow this install rule:

| kind | install straight into its set folder | park in `assets/models_voxel/_hold/<set>/` |
|---|---|---|
| houses (terrace, cottage_row, cottage, semi, detached, bungalow) | every stone tone; brick and render looks that suit any region of their finish | forms right in one region only whose finish is not a stone tone (Sunderland cottages, North York Moors pantile houses, black-and-white houses) |
| farm and church | `sand` and `grit` tones, and non-stone looks that read right anywhere | every other stone tone (waits for G2) |
| pub | render pubs, and `sand` and `grit` stone pubs | other tones (waits for G3, unless the region test of section 11 shows the game already deals pubs by finish and tone) |
| chapel, field barn, sheepfold | their own new folders `chapel/`, `field_barn/` and `sheepfold/` (not read by the game yet; G5) | n/a |

The owner may move any held model into its set folder whenever he likes. Moving one changes nothing else.

**Ask the owner before you install the first houses in a stone other than `sand` or `grit`.** That is re-tone
wave 1, or M7, M8 or M12 if one of them comes first. Worlds without a regions block (every
world built before V-011, unless retrofitted) deal houses by file name. Every `*_Stone_*` model is then dealt
to any stone plot, so honey, red and slate-stone houses would mix into the stone streets of his existing
Pennine worlds (G4). He chooses one of:

- (a) install them now, and retrofit his worlds with `tools/add_regions.py` or accept the mix until G4;
- (b) keep those models in `_hold/<set>/` until G4 is done.

Write his answer in the batch's backlog item.

The game changes these models wait for are listed below. **They are not your job.** Add any that are missing to
the Inbox of `BACKLOG.md` as text, and leave them for the owner and Claude.

- **G1. Region allow-list for one-region house forms.** This needs an S7 change first, for example an optional
  `"regions": [ids]` key that `scatter.gd` honours.
- **G2. Farms and churches by stone.** Within the tag the region picks, prefer models whose tone is the local
  stone (`furniture.gd _build_farmsteads`, the church dealing in `scatter.gd`).
- **G3. Pubs dealt by `styles.json` finish and tone**, if V-011 does not already do it.
- **G4. Worlds without a regions block.** These still deal stone houses by file name, so the new tones would mix
  into their stone areas. Either keep regional tones out of that path, or retrofit those worlds with
  `tools/add_regions.py`.
- **G5. Wire up the new kinds:**
  - chapels on church plots in chapel country;
  - field barns and sheepfolds beside the moor bothies (`furniture.gd`);
  - stone stiles and gateposts by wall family;
  - bilberry and bracken in `hd_grass.gd _pick_moor`;
  - hedge banks in `hedge_rows.gd`.

---

## 8. The re-tone tool: `tools/voxel_retone.py`

### 8.1 What it does

It copies an installed **stone** voxel model and re-colours only the cells of its albedo atlas that show:

- the house stone;
- the roof;
- the garden wall, brick chimneys and brick outbuildings.

It writes the result as a new model in another stone. Nothing else changes:

- the mesh, UVs and triangle count;
- the emissive atlas;
- every other cell;
- the pixel layout of the changed cells. Only colours move.

The existing `Dale_Stone_*` models were made in a similar way. Each has exactly the same mesh and UVs as its brick
original, and only one atlas cell differs: cell (0, 2), where the brick wall tile became a stone tile. For
example, `Dale_Stone_R02` comes from `R02_Terrace_All_Brick_Slate`. The tool repeats the idea for stone to stone,
with a recorded cell map and a re-colouring rule in place of hand edits.

Two rules on sources:

- **Sources must already be stone.** Re-colouring a brick cell gives stone-coloured brick bond, which is wrong.
  The tool refuses a source whose `styles.json` finish is not `stone`.
- **Never edit the source file.** Write a new one.

### 8.2 Inputs

**A. The cell map sidecar, `assets/models_voxel/cellmaps.json`** (new). There is one entry per source model,
found by colour and UV use (8.4), then checked by a person:

```json
{
  "version": 1,
  "models": {
    "terrace/Dale_Stone_R02_Terrace_All_Brick_Slate.glb": {
      "sha1": "<40 hex: sha1 of the source file's bytes>",
      "wall": [[0, 2]],
      "roof": [[1, 4]],
      "stone_copy": [[2, 0]],
      "note": "front boundary is railings (cell 5,0) and a hedge (0,5); both left alone",
      "checked": "2027-01-05 owner"
    }
  }
}
```

- Cells are written as [row, column], counted from the top left as in 4.4.
- `wall` lists the stone cells of the house walls; the garden wall is included when it uses the same cell.
  These are re-coloured to the new stone.
- `roof` lists the roof covering cells. They are re-coloured to the tone's roof colour.
- `stone_copy` lists cells that must become the new stone on a stone house: brick garden walls, brick chimney
  stacks, brick outbuildings (`F1`'s shed). They are **overwritten with the re-toned first wall cell**.
- `checked` is empty until a person has looked at the review sheet. `build` refuses unchecked entries and
  entries whose `sha1` no longer matches the source file.

**B. The job and colour table, `tools/voxel_retone.json`** (new). The owner can tune it without touching code:

```json
{
  "version": 1,
  "wall_json": "assets/textures_hd2d/country/wall.json",
  "contrast": 1.0,
  "tones": {
    "cots":    {"prefix": "Honey_Stone_",    "roof": "cots_slate", "lift": 1.0},
    "redsand": {"prefix": "Red_Sandstone_",  "roof": "welsh_slate", "lift": 1.0},
    "slate":   {"prefix": "Slate_Stone_",    "roof": "lakeland_slate", "lift": 1.0},
    "lime":    {"prefix": "Grey_Limestone_", "roof": "welsh_slate", "lift": 1.0},
    "grit":    {"prefix": "Dark_Gritstone_", "roof": "grit_flags", "lift": 1.0},
    "sand":    {"prefix": "Sandstone_",      "roof": "sand_flags", "lift": 1.0},
    "granite": {"prefix": "Granite_Stone_",  "roof": "delabole_slate", "lift": 1.0},
    "whin":    {"prefix": "Whin_Stone_",     "roof": "scots_slate", "lift": 1.0}
  },
  "roofs": {"welsh_slate": "4e5560", "lakeland_slate": "505a63", "cots_slate": "7c7460",
            "grit_flags": "6a6557", "sand_flags": "6e6a5c", "red_flags": "8a5e52",
            "delabole_slate": "5f676b", "scots_slate": "50575e"},
  "jobs": [
    {"src": "terrace/Dale_Stone_R02_Terrace_All_Brick_Slate.glb", "tones": ["cots", "redsand", "slate"]},
    {"src": "cottage/C4_Gritstone.glb", "tones": ["redsand", "slate"], "roof": {"redsand": "red_flags"}},
    {"src": "farm/F1_Stone_Bank_Barn.glb", "tones": ["sand", "grit"], "hold_tones": ["cots", "redsand", "slate", "lime"]}
  ]
}
```

- The output name is the tone's prefix plus the source name with any leading `Dale_Stone_` removed, for example
  `Honey_Stone_R02_Terrace_All_Brick_Slate.glb`.
- The output goes into the source's set folder, or into `_hold/<set>/` for `hold_tones` and for church and farm
  tones other than `sand` and `grit` (section 7).
- A job's `roof` overrides the tone's roof for that source. `"keep"` leaves the roof alone.
- A job's `church` or `farm` (a map from tone to tag) overrides the tag copied from the source.
- A job may give `"stem"` to replace the source name after the prefix. Many sources carry brick words from their
  brick originals (`Dale_Stone_01_Red_Brick_Classic`), so `"stem": "01_Classic"` gives
  `Honey_Stone_01_Classic.glb`. The prefix keeps `stone` in the name either way.

**C. The stone palettes.** These come from `wall.json` `families[<tone>]`: `palette`, 13 hex colours in the order
VOID, JOINT, DARK, SHADE, MID, MIDL, LIGHT, HIGH, MOSS0-3, PALE; and `face_stone_mean`, an RGB value. Using
the field walls' own palette means houses and walls share a stone by construction. If a tone's family is
missing from `wall.json`, stop with a clear message. Do not invent one.

### 8.3 The re-colouring rule (exact, deterministic)

1. Decode the source albedo PNG to 8-bit RGB. For each pixel, luminance Y = 0.299 R + 0.587 G + 0.114 B
   (float64).
2. **Wall cells: stone ramp.**
   - The ramp is palette entries 1 to 7 (JOINT to HIGH) with their luminances L1 to L7.
   - The target mean is m_t = luminance(face_stone_mean) x the tone's `lift`. The source mean m_s is the mean Y
     over the cell's 160 x 160 pixels.
   - For each pixel, y' = m_t + contrast x (Y - m_s).
   - The colour is the ramp interpolated linearly at y' (in luminance):
     - below L1: entry 1 x y'/L1;
     - above L7: entry 7 + (255 - entry 7) x (y' - L7)/(255 - L7);
     - round half up and clamp to 0 to 255.
3. **Roof cells: single target colour.** For target colour T with luminance m_T, y' = m_T + contrast x (Y - m_s)
   and the colour is T x y'/m_T, clamped and rounded.
4. **`stone_copy` cells:** copy the re-toned first `wall` cell's 160 x 160 pixels.
5. Every other pixel of the albedo atlas is unchanged. Keep the emissive PNG's **original bytes**.
6. Re-encode the albedo atlas with Pillow: `save(buf, "PNG", compress_level=9)`, mode RGB, no extra chunks.
7. Rebuild the GLB:
   - Use the same JSON with only the albedo image's buffer view length changed, the later views' `byteOffset`
     moved, and `buffers[0].byteLength` updated.
   - Start every view on a 4-byte boundary.
   - Write the JSON with `json.dumps(..., separators=(",", ":"))`, padded with spaces; pad the binary chunk with
     zeros.
   - Add no generator string or extras. Where the model came from is recorded in `cellmaps.json` and
     `voxel_retone.json`.
8. Write a file only if its bytes differ from what is on disk, so the game does not re-cache unchanged models.

This mapping keeps every pixel in place and keeps the luminance order: a darker pixel never becomes lighter than
a lighter one. Each output pixel's luminance equals y', because luminance is linear in RGB; only rounding and
clamping change it. So each cell's mean luminance is m_t (or m_T), and its contrast stays as it was when `contrast`
is 1.0. The pixel structure and the approved look stay, and only the stone changes.

One known loss: pixels of equal luminance but different hue become one colour. Look for cells that turn flat on
the review sheet, and report any to the owner. Do not change the rule on your own.

### 8.4 Commands

```
.venv\Scripts\python.exe -I -B tools\voxel_retone.py map <set/file.glb> [...] [--sheet <dir>] [--write]
.venv\Scripts\python.exe -I -B tools\voxel_retone.py build [--only <output stem>,...] [--dry-run]
.venv\Scripts\python.exe -I -B tools\voxel_retone.py check
```

**`map`** proposes a cell map for each source and prints it. With `--write` it adds the proposals to
`cellmaps.json` with `"checked": ""`. With `--sheet` it writes a review PNG per model: the atlas with each role's
cells outlined and labelled, plus a front view and a plan view of the plot with each role's faces in a flat
colour. Heuristics, from the triangles of each used material cell:

- **roof**: the cell with the most sloped area (normal y between 0.3 and 0.97), at least 60% of its area sloped.
- **wall**: the masonry-coloured cell (low saturation, mid luminance, not green, not near white) with the most
  vertical area above 1.6 m.
- **garden wall**: masonry-coloured vertical area below 1.6 m within 6 m of the plot front. If this is the wall
  cell, note "shared". Black swatches (railings) and green cells (hedges) are not garden walls.
- **stone_copy candidates**: red-brick-coloured cells on a stone model. These include chimney cells (all faces
  above the eaves, under 25 m²) and outbuildings (a brick cell with 20 m² or more of vertical area).

Measured examples, for calibration:

| model | wall | roof | front boundary | brick cells |
|---|---|---|---|---|
| `Dale_Stone_R02` | (0, 2), 161 m² vertical above 1.6 m | (1, 4), 47 m² sloped, orange clay tile | railings (5, 0) and hedge (0, 5) | chimney (2, 0) |
| `C4_Gritstone` | (0, 2), which is also its garden wall (24 m² low at the front) | (2, 0), slate, 100 m² | the wall cell | none. (1, 6) is the cream upper storey and stays; check chimney cells (2, 2) and (2, 3) |
| `F1_Stone_Bank_Barn` | (0, 1) | (1, 5) | — | (2, 6), the brick outbuilding (232 m²), goes to stone_copy |

**`build`** makes every job and tone in `voxel_retone.json`. It adds or updates `styles.json` (or
`_hold/styles_hold.json`) entries for its outputs only:

- `{"finish": "stone", "tone": <tone>}`;
- plus the source's `church` or `farm` value, if it has one.

It writes the file in its existing layout (section 5). It prints one line per output: name, cells changed, mean
colour before and after, file size.

**`check`** re-tests every output (8.6) and exits with 1 on any failure.

### 8.5 The job list (what to make)

Sources are the installed stone models below:

| set | sources (tone today) |
|---|---|
| terrace | `Dale_Stone_R02` (sand, clay-tile roof), `Dale_Stone_R06` (grit), `Dale_Stone_R08` (sand) |
| cottage_row | `C6_Stone_Row` (grit) |
| cottage | `C4_Gritstone` (grit), `Dale_Stone_C3_Red_Brick_Porch` (sand) |
| semi | `Dale_Stone_01_Red_Brick_Classic`, `Dale_Stone_06_1930s_Brown_Brick_Hipped` (sand) |
| detached | `Dale_Stone_D01`, `Dale_Stone_D06`, `Dale_Stone_T06` (sand) |
| bungalow | `Dale_Stone_B1`, `Dale_Stone_B2` (sand) |
| church | `K1_Norman_Gritstone` (grit) |
| farm | `F1_Stone_Bank_Barn` |

Optional sources:

- `Modern_Stone_Ash` (lime).
- `C2_Cotswold_Stone` and `HW_Stone_Honeycomb_Cottage` (cots), for a `cots` copy of C2 with a stone-slate roof.

That gives 13 house sources. Make them in waves. Report each wave's file count and total size before you commit.

**Make one model before wave 1:** `cottage_row/Sandstone_C6_Stone_Row.glb`, the `sand` copy of `C6_Stone_Row`,
with `{"finish": "stone", "tone": "sand"}` in `styles.json`. Sandstone villages such as those in Weardale have
no sandstone row house today, so they show the grit row next to sandstone walls. V-011's acceptance check
(S10.3: 90% of stone houses match the nearby wall stone; it is 78% today) waits on this one model. It needs no
owner choice. Once it is installed, the expected result on the Weardale test build is 40 of 40.

| wave | tones | count | why first |
|---|---|---|---|
| 1 | `cots`, `redsand`, `slate` | 39 houses | honey has no stand-in at all; red sandstone falls back to brick; slate falls back to Pennine grit. These are the Cotswolds, the Eden valley and the Lakes. |
| 2 | `lime` (13), `grit` for the 10 sand sources, `sand` for the 3 grit sources | 26 houses | grey and dark variants: White Peak, Kendal, the Magnesian coast and the Dark Peak |
| 3 | `granite`, `whin` | 26 houses | Cornwall, Dartmoor, Aberdeenshire, Galloway, Northern Ireland |
| with M1 | F1 with its brick shed turned to stone: `sand`, `grit` installed; `cots`, `redsand`, `slate`, `lime` held | 6 farms | stop-gap stone farm, until M1 lands |
| with M8 | K1 in `sand` (installed); `cots`, `redsand`, `slate`, `lime` (held until G2). The `cots` copy's `church` tag becomes `honey`: set `"church": {"cots": "honey"}` in the job | 5 churches | church dealing ignores tone until G2 |

Roofs:

- Stone sources with orange clay tiles (`Dale_Stone_R02`) get the tone's slate or stone slates. That is the point.
- Do not overwrite the installed `Dale_Stone_R02` or `C2_Cotswold_Stone`. Offer the owner re-roofed copies
  instead, and let him decide whether to move the originals to `_hold`.

**Honey stone is an open decision for the owner.** A review of the older kit house art called its Cotswold stone
"over-saturated and very regular". His A/B choice on that is still open (`tools/make_house_pixel_art.py`
`--cotswold-alt`). Before wave 1 is committed, show him an A/B sheet with:

- the re-toned honey cell at two or three `lift` values;
- the stone cells of `C2_Cotswold_Stone` and `K2_Cotswold_Spire` (find them with `map`);
- `wall_face_cots_v0.png`.

All at the same pixel scale. Wait for his choice.

### 8.6 Invariants and tests

`tools/test_voxel_retone.py` uses plain asserts and runs with `python -I -B`, with no test framework. It must
check:

1. A job with empty cell lists rebuilds a source to a GLB whose accessors, buffer view bytes and both decoded
   images equal the source's.
2. On `Dale_Stone_R02` to `cots`, and on `F1_Stone_Bank_Barn` to `sand`:
   - only the mapped cells differ, by decoded pixels;
   - the emissive PNG bytes are identical;
   - inside every changed cell, luminance order is preserved within rounding: sort the pixels by source
     luminance, and no output luminance may be more than 1.0 below the running maximum;
   - the mean luminance of each re-toned wall and roof cell is within ±3 of its target (m_t or m_T);
   - every re-toned wall pixel lies on the stone ramp: between two adjacent ramp entries, or beyond the ends as
     8.3 says, within rounding;
   - the output passes `tools/check_voxel_plot.py`;
   - `finish_of(output name) == "stone"`.
3. Two runs give byte-identical files. Compare sha1 lists.
4. `build` refuses an unchecked cell map, a `sha1` mismatch, a non-stone source and a tone missing from
   `wall.json`.

---

## 9. The other tools to write or extend

### 9.1 `tools/check_voxel_plot.py` (new, write this first)

```
.venv\Scripts\python.exe -I -B tools\check_voxel_plot.py <file.glb or folder> [...]
```

It checks every rule of section 4 for each file. It prints one line per failure and exits with 1 if any fail.

- The set (taken from the parent folder; `_hold/<set>` counts as `<set>`) decides the plot depth, width and
  height limits and the triangle budget.
- It also checks the `styles.json` entry (or `_hold/styles_hold.json`) in two levels:
  - Always: there must be an entry, and every key and value must be in the S7 vocabulary.
  - With `--strict`: `finish` present; `tone` present when the finish is stone; `church` in `church/` and
    `farm` in `farm/`; and `finish_of(name)` agrees with the finish. Run `--strict` on your new files. Several
    installed entries would fail it (section 5).

**Calibrate it first:** all 110 installed models must pass without `--strict`. Measured 18 Dec 2026, they meet
every format rule of section 4.

### 9.2 `tools/voxel_plots/` (new): the writer for new voxel buildings

There is no generator for this format in the repository, so write one. It is a small Python package that takes
voxel designs and writes section 4 files:

- **Designs.** Either Python design scripts (numpy arrays of material ids on the 0.2 m grid, built with helpers
  like those in `tools/voxel_cottages/cottages`), or MagicaVoxel `.vox` files committed under
  `assets/source/voxel/<set>/<Name>.vox`. **The sources must be in the repository** so every model can be rebuilt.
- **Meshing.** Greedy meshing per material and face direction. Sloped roof planes are allowed. UVs at 12 px/m
  inside the material's cell. Split faces over 13 m.
- **Material cell library.** Keep it in `tools/voxel_plots/cells/<material>.png` (160 x 160). Extract the cells
  from installed models and record where each came from in `tools/voxel_plots/cells/cells.json`
  (`{"<material>": {"from": "<set/file.glb>", "cell": [r, c], "retone": "<tone or empty>"}}`).
  Re-colour with the 8.3 rule where a stone is needed. Draw a new cell only for a material no installed model
  has: pantile, Westmorland green slate, harl, black-and-white panels. Draw it as pixel art from structural rules
  with a designed palette, at 12 px/m.
- **Sprites.** Copy them from `semi/01_Red_Brick_Classic.glb` (4.5).
- **Output.** A section 4 GLB written with struct, json, numpy and Pillow only, deterministic.
- **Command:**
  `.venv\Scripts\python.exe -I -B tools\voxel_plots\build_plots.py --only <Name>,... [--out <folder>]`.
  The default output is the model's set folder or `_hold` folder, as listed in section 10.

### 9.3 `tools/stone_props.py` (new): stone stiles and gateposts, offline (M10)

It builds simple slab meshes textured with the field-wall art of each family: `wall_face_<fam>_v*.png`,
`wall_cope_<fam>_v*.png` and `gate_pillar_<fam>.png` in `assets/textures_hd2d/country`, at their own 32 px/m.
The stone then matches the walls exactly, and no outside service is needed.

### 9.4 `tools/make_grass_pixel_art.py` (extend): bilberry and bracken cells

Specified under M13.

### 9.5 `tools/make_bank_pixel_art.py` (new): hedge-bank faces

Specified under M14.

### 9.6 Not to be edited

Do **not** edit `tools/make_wall_pixel_art.py`. Its wall structure is the owner's approved look, and V-011 has
just added its new families.

---

## 10. The models, in priority order

The order is the priority list from the V-011 design review. It puts first what the owner's own routes show
most: the North Pennines and County Durham, then the Peak, Cumbria and Wales.

Each item gives:

- **folder**, plot and install rule (section 7);
- **regions** served (S1 ids);
- **look**, with research colours;
- **variants**: the owner orders sets of 4 to 7;
- **styles**: the `styles.json` entry.

### M1. Stone farmyard with no brick shed (priority 1)

- **Folder:** `farm/`, on a 26.0 x 18.0 m plot.
  - Install the `sand`, `grit` and whitewashed variants.
  - Hold the `lime` variant in `_hold/farm/` until G2.
- **Regions:** north_pennines, teesdale, yorkshire_dales, pennine_gritstone, bowland, white_peak, northumberland,
  scottish_borders_galloway, mid_west_wales. It shows on every upland climb.
- **Look:**
  - **Bank barn.** Two storeys, built into the slope, with a cart door at the upper level on one side. It has
    small square pitching holes and ventilation slits, and large quoins and through-stones.
  - **Farmhouse.** Plain two storeys, 3 bays, with gable chimneys in stone, small sashes with stone surrounds
    and a stone porch.
  - **Roof.** Sandstone flags in diminishing courses, #6E6A5C, pitch 30-35 degrees. Or Welsh slate #4E5560 on
    the house.
  - **Yard.** Drystone yard walls in the same stone, a galvanised gate between square stone gateposts, a stone
    trough, a midden, a few hurdles. Bare earth and setts in the yard.
  - **No brick anywhere.** No sheet-metal shed in this set: F4 is the modern one.
- **Variants (4):**
  - M1a: buff sandstone #A2937A, weathered #8C8068.
  - M1b: gritstone #8A7F6A, with one sooty-dark barn #5B5448.
  - M1c: White Peak limestone #B9B7AE with gritstone dressings #A8926E, roof flags #6A6557.
  - M1d: Teesdale (Raby estate). House and barn whitewashed #E8E6DE, doors and window frames dark, slate roof.
- **Styles:**
  - M1a: `{"finish": "stone", "tone": "sand", "farm": "stone"}`.
  - M1b: `{"finish": "stone", "tone": "grit", "farm": "stone"}`.
  - M1c: `{"finish": "stone", "tone": "lime", "farm": "stone"}`.
  - M1d: `{"finish": "light", "farm": "stone"}`.
- **Names:** for example `F6_Stone_Farm_Sandstone.glb`, `F7_Stone_Farm_Gritstone.glb`,
  `F8_Stone_Farm_Limestone.glb`, `F9_Teesdale_White_Farm.glb`.
- **Stop-gap:** the F1 re-tone of section 8.5, until M1 is approved.

### M2. Regional re-tone pack (priority 2)

This is the tool and waves of section 8. Outputs go into `terrace/`, `cottage_row/`, `cottage/`, `semi/`,
`detached/` and `bungalow/` (installed). Church and farm outputs follow the hold rule.

### M3. North East colliery brick row with back lane, and Sunderland single-storey cottages (priority 3)

- **Folder:** `terrace/`, on a 5.2 x 17.0 m plot.
  - Install the colliery rows.
  - Hold the Sunderland cottages in `_hold/terrace/` (G1). They would otherwise show in every red-brick town
    in Britain. Unless the owner says he is happy with that.
- **Regions:** durham_coalfield (Consett to Bishop Auckland, Tyne and Wear), durham_magnesian_coast (Seaham to
  Hartlepool). The Sunderland cottages are for Sunderland and Wearside.
- **Look, colliery row.**
  - Two storeys, one bay (door and one window per floor), flat-fronted.
  - Red-brown colliery brick #8E4A3A, with darker headers #6E3A30 *(suggested)*. Pale stone or painted sills and
    lintels #D8CDB0 *(suggested)*.
  - Welsh slate roof #4E5560 at 35 degrees. A chimney on the party wall with buff or terracotta pots.
  - The door opens onto a 1 m forecourt behind a low brick wall, or straight onto the pavement.
  - **The back of the plot.**
    - A yard with a 1.8 m brick yard wall and a timber back gate.
    - A mono-pitch coal house and outhouse.
    - A **1.5 m strip of back lane** in setts or tarmac along the rear edge, so a row of plots reads as one lane.
- **Look, Sunderland cottage.**
  - Single storey, eaves about 3 m and ridge about 5.5 m, front door and one window (often a bay).
  - Brick, or a painted front in cream or pastel, under a slate roof.
  - A small front garden behind a low brick wall with railings. Some have a later attic dormer. A back yard.
- **Variants:**
  - Colliery row (4): plain; soot-dark brick; a Tyneside flat pair (two front doors side by side); modernised
    (uPVC windows and a satellite dish).
  - Sunderland cottage (4): plain brick; painted cream front; bay window; dormer.
- **Styles:** `{"finish": "red"}` for brick variants; `{"finish": "light"}` for painted fronts. Painted fronts
  need `Cream` or `Render` in the name.
- **Names:** for example `NE_Pit_Row_A.glb`, `NE_Tyneside_Flats.glb`, `Sunderland_Cottage_A.glb`,
  `Sunderland_Cottage_Cream.glb`.

### M4. Stone pub and render pub (priority 4)

- **Folder:** `pub/`, on a 13.1 x 14.0 m plot: the plot of the installed pubs `S01` and `S05`, and the same depth
  as the shops.
  Install the render pubs and the `sand` and `grit` stone pubs. Hold the other tones until G3 (section 7).
- **Regions:** stone pubs for all stone regions, one variant per tone. Render pubs anywhere, especially the
  Lakes, Wales, Devon and Cornwall.
- **Look:**
  - A two-storey village pub or coaching inn, 3 bays, with a central door under a porch.
  - Sash windows, gable chimneys, a hanging-sign bracket with **no sign board**. The game places its own pub
    sign prop.
  - A plain painted fascia band with no lettering, hanging baskets, and two picnic benches on a small forecourt
    within the plot.
  - Stone pubs: the tone's stone, with a slate or stone-slate roof.
  - Render pubs: white #E8E4D8 or cream #E6DCC0 render, a black plinth band #2A2A2A and dark window surrounds.
- **Variants (6 to 7):**
  - stone in `sand`, `grit`, `cots`, `lime` and `slate`;
  - render in white and cream.
- **Styles:** `{"finish": "stone", "tone": "<tone>"}` or `{"finish": "light"}`.
- **Names:** for example `P1_Pub_Sandstone.glb`, `P2_Pub_Gritstone.glb`, `P6_Pub_White_Render.glb`.

### M5. Valley field barn and drystone sheepfold (priority 5)

- **Folders:** `field_barn/` (12.0 x 10.0 m plot) and `sheepfold/` (12.0 x 12.0 m plot). The game does not read
  these yet (G5).
- **Regions:**
  - Field barns: yorkshire_dales, north_pennines, teesdale, white_peak (square field barns), pennine_gritstone,
    bowland.
  - Sheepfolds: northumberland and scottish_borders_galloway (round stells), lake_district and the Dales
    (square folds).
- **Look, field barn (cow-house).**
  - About 9 x 6 m, two storeys at one end.
  - Mixed limestone and sandstone rubble #9A9078 with big sandstone quoins and projecting through-stones, or
    Craven limestone #A8A69C.
  - Sandstone flag roof #6E6A5C at 30-35 degrees, with a forking door high on one side, small square pitching
    holes and a muck door.
  - Short stubs of field wall at two corners. No yard.
  - Centred on the plot, with the side that faces the road towards +Z.
- **Look, sheepfold.**
  - Round stell: about 10 m across, wall 1.5 m, one opening.
  - Square fold: about 10 x 8 m with 2 to 3 pens.
  - **Use the field-wall family palette** for its stone (`wall.json`), so it matches the walls nearby. Show it
    on the check sheet beside the matching `wall_face_<fam>_v0.png`. If it cannot be made to sit with the pixel
    walls, say so: the game could build folds from wall runs instead.
- **Variants:**
  - Field barn (4 to 5): `sand`, `lime` (Craven), `grit`, a White Peak square barn, and one roofless ruin.
  - Sheepfold (4): round in `sand` and `whin`, square in `slate` and `lime`.
- **Styles:** `{"finish": "stone", "tone": "<tone>"}`. No farm or church key.

### M6. Methodist chapel, stone and brick (priority 6)

- **Folder:** `chapel/`, on a 22.0 x 19.0 m plot: the church plot, so the game can later deal chapels on church
  plots with no builder change (G5).
- **Regions:**
  - Stone: pennine_gritstone, north_pennines, yorkshire_dales, teesdale.
  - Brick: durham_coalfield, durham_magnesian_coast.
  - Slate-stone and render: north_wales_slate, mid_west_wales, south_wales_valleys. Cornwall has chapels in
    every village.
- **Look:**
  - A plain gable-fronted box, about 11 x 15 m, with the gable facing the street.
  - Two tall round-headed windows each side of a central door, a round window in the gable, and a **blank**
    date tablet.
  - Slate roof #4E5560, a forecourt with railings on a low wall, and no tower.
  - Welsh chapels: a pedimented classical front with pilasters, often rendered and painted.
- **Variants (5):** gritstone #8A7F6A; sandstone #A2937A; red brick #8E4A3A with cream dressings; Welsh
  slate-stone #6A6C6E with a pedimented front; Welsh painted render.
- **Styles:**
  - stone: `{"finish": "stone", "tone": "<tone>", "church": "dark"}`;
  - brick: `{"finish": "red", "church": "brick"}`;
  - render: `{"finish": "light"}`.

### M7. Lakeland farmhouse and slate-stone cottages (priority 7)

- **Folders:**
  - The farmhouse goes in `farm/` (26.0 x 18.0 m), **held** in `_hold/farm/` until G2.
  - Cottages go in `cottage/` (8.6 x 17.0 m) and cottage rows in `cottage_row/` (5.2 x 17.0 m), both installed.
- **Regions:** lake_district (Keswick, Ambleside, Coniston), and slate parts of north_wales_slate.
- **Look:**
  - **Farmhouse:** white roughcast and limewash #E5E2D8, tall round chimneys on square bases, a slate porch and
    slate drip courses over the windows.
  - **Bank barn:** bare slate-stone #6F7872.
  - **Roofs:** Westmorland green slate #66756A, or Burlington blue-grey #505A63.
  - **Yard:** walls of slate-stone, and a short upright slate-slab fence.
  - **Cottages:** grey-green slate-stone rubble #6F7872 with recessed mortar, slate drip courses, round
    chimneys, green slate roofs, slate porches and low slate-stone garden walls.
- **Variants:**
  - Farmhouse (3): bank barn; house and barn in line under one roof; with a spinning gallery.
  - Cottages (4): two bare stone; one with a slate porch; one with a gabled dormer.
  - Rows (2).
- **Styles:**
  - farmhouse: `{"finish": "light", "farm": "stone"}`;
  - cottages and rows: `{"finish": "stone", "tone": "slate"}`.

### M8. Red sandstone terrace and church (priority 8)

- **Folders:**
  - Terraces go in `terrace/` (5.2 x 17.0 m), installed.
  - Churches go in `church/` (22.0 x 19.0 m), **held** in `_hold/church/` until G2.
- **Regions:** eden_valley (Penrith, Appleby), west_cumbria (St Bees, Whitehaven), scottish_borders_galloway
  (Dumfries), and Carlisle, Chester and the Wirral where the table says redsand.
- **Look, terrace:**
  - A Victorian two-storey terrace in red sandstone ashlar #9B5545, with a rock-faced plinth.
  - A canted bay, plain sashes, Welsh slate roof #4E5560.
  - Sandstone gate piers and a low sandstone wall with railings.
- **Look, church:** a squat west tower and nave in red sandstone, slate roof, and a churchyard wall in the same
  stone (Penrith St Andrew's, Appleby).
- **Variants:**
  - Terrace (4): ashlar; rubble with ashlar dressings; with bay; with a painted ground-floor shopfront band and
    no text.
  - Church (2).
- **Styles:**
  - terrace: `{"finish": "stone", "tone": "redsand"}`;
  - church: `{"finish": "stone", "tone": "redsand", "church": "dark"}`.

### M9. Welsh slate terrace and chapel (priority 9)

- **Folder:** `terrace/` (5.2 x 17.0 m), installed. The chapel variant is part of M6.
- **Regions:** north_wales_slate (Blaenau Ffestiniog, Bethesda, Llanberis), and slate districts of
  mid_west_wales. clwyd_wrexham (Llangollen, Horseshoe Pass) gets whatever stone the table gives it.
- **Look:**
  - A quarrymen's terrace, two storeys, in dark grey slate-stone rubble #6A6C6E with heavy pale pointing.
  - Slate sills, lintels and doorsteps; Welsh purple-blue slate roof #5A5566 (or blue-grey #4F5862).
  - A slate-slab front fence or a low slate wall.
- **Variants (4):** bare rubble; rubble with yellow brick window dressings #C6AE78; whitewashed #E8E6DE; grey
  pebbledash.
- **Styles:**
  - stone: `{"finish": "stone", "tone": "slate"}`;
  - whitewashed and pebbledash: `{"finish": "light"}`. Names must contain `White` or `Pebbledash`.

### M10. Stone step stile, squeeze stile and stone gateposts (priority 10)

- **Folders:** `assets/models/stile_stone/px_<name>/` and `assets/models/gatepost_stone/px_<name>/`, each
  holding `px_<name>.glb` and `px.json`. The game does not read these folders yet (G5).
  - Do **not** put them in `assets/models/stile/`: every file in a slot folder becomes a variant everywhere,
    including hedge country.
- **Regions:** every walled region. Gateposts: Pennine stone "stoops", Cornish and Dartmoor granite posts with
  drilled hinge holes, Lakeland slate posts.
- **Route:** offline, with `tools/stone_props.py` and the wall family's own art (section 9.3).
- **Shape:**
  - **Step stile:** a 1.9 m wall section with three through-stones about 0.6 x 0.12 m, sticking 0.35 m out
    on both sides, at 0.3, 0.6 and 0.9 m. The installed wooden `px_stile` is 1.9 x 0.52 x 1.1 m. The game's
    stile slot is a "frame" fit, stretched across the wall gap, so keep to that size.
  - **Squeeze stile:** a 1.9 m wall section with a V-shaped gap of 0.25 m at the foot and 0.4 m at the top,
    between two upright slabs.
  - **Gatepost:** a single monolith about 0.35 x 0.3 x 1.5 m, with iron hinge pins or holes. Pennine stoops
    are slightly tapered.
- **Geometry:**
  - Real metres, ground at y = 0, the wall line along x, front +Z.
  - Texture at 32 px/m, nearest filtering. Up to 600 triangles.
- **`px.json`:** `{"px_texels": <texture size>, "texels_per_m": 32.0, "size_m": [x, y, z], "tris": <n>,
  "colours": <n>, "source": "tools/stone_props.py <family>"}`.
- **Variants:** step and squeeze stiles in every wall family with art (lime, cots, grit, sand, slate, granite,
  redsand, whin), 16 in all; 8 gateposts.
- **Styles:** none. These are not voxel models.

### M11. Cheshire black-and-white farmhouse (priority 11)

- **Folder:** `farm/`, on a 26.0 x 18.0 m plot.
  - Install the red-brick Georgian variant (it reads right anywhere brick farms are dealt).
  - Hold the black-and-white variants in `_hold/farm/` (G1 and G2).
- **Regions:** lancashire_cheshire_plain, west_midlands_marches.
- **Look:**
  - **Black-and-white farmhouse.** A box-framed farmhouse with black-painted timbers #24211F and white panels
    #E8E4D8, on a red sandstone plinth #9A5A48. Two storeys with a gabled cross-wing, big brick chimney stacks,
    and plain clay tiles #6E483C or Welsh slate.
  - **Outbuildings.** A red-brick shippon and barn #8E4A3A with round pitching holes, and a silage clamp.
  - **Georgian variant.** A plain three-storey red-brick house in place of the timber one.
- **Variants (3):** black-and-white; black-and-white wing on a brick house; Georgian red brick.
- **Styles:** `{"finish": "red", "farm": "brick"}` for all three.

### M12. Honey Cotswold and Ham stone houses; North York Moors pantile houses (priority 12)

- **Folders:**
  - `cottage/`, `detached/` and `cottage_row/` within the section 4.3 widths.
  - Cotswold models are installed.
  - Ham stone and North York Moors models are **held** (G1): their roofs are only right in their own regions.
- **Regions:** cotswolds; somerset_lias_ham; north_york_moors.
- **Look, Cotswolds.**
  - Two storeys plus attic, steep 50-55 degree gables facing the street, gabled stone dormers.
  - Stone mullions with drip moulds, and ashlar chimneys with moulded caps.
  - Honey-gold #C4A060 (north) or cream-buff #C5B58C (central).
  - Cotswold stone slates in diminishing courses #7C7460. Low honey garden walls with upright coping.
- **Look, Ham stone.**
  - Golden-brown #B98E55, or blue lias #8F9494 with Ham dressings #C0935A.
  - Mullions and hood moulds; clay pantiles #A8553A or thatch.
- **Look, North York Moors.**
  - Honey-brown sandstone #A8926A in large squared blocks.
  - Red pantiles #B0583A at 35-40 degrees, with stone kneelers and gable copings and 2 to 3 courses of stone
    slate at the eaves.
  - Longhouse forms, and small Yorkshire sliding sashes.
- **Variants:**
  - Cotswolds (5): 2 cottages, 2 detached, 1 row.
  - Ham stone (2).
  - North York Moors (3).
- **Styles:** `{"finish": "stone", "tone": "cots"}` for Cotswold and Ham stone. North York Moors:
  `{"finish": "stone", "tone": <north_york_moors' stone in regions_gb.json>}`.

### M13. Bilberry and bracken plant cards (priority 13)

- **File:** extend `tools/make_grass_pixel_art.py`. It writes `assets/textures_hd2d/country/grass_atlas.png`
  (512 x 160) and `grass.json`.
  - **Add the new drawing after all existing drawing**, so the seeded random stream of every existing cell is
    unchanged.
  - **Existing cells must stay byte-identical.** Crop the old and new atlases at every old rectangle and compare.
  - Use free space only. The 60 existing cells cover 28,900 of the 81,920 px. None reaches past x = 432, so the
    strip from x 432 to 512 (80 x 160 px) is free and holds all the cells below. If they do not fit, stop and
    ask: growing the atlas is a game-visible change.
  - The game does not use the new cells yet (G5).
- **Regions:**
  - bilberry: with heather above 300 m in the Pennines, the Lakes, Wales, Exmoor and Dartmoor;
  - bracken: slopes of 10-30 degrees between 100 and 450 m in all western and northern regions, and the moor
    edge and ffridd.
- **Look:** chunky pixel tufts like the existing heather and fern cells, at 32 px/m, with the base row at the
  bottom of each cell. No lone texels of a colour.

| cell | size (px) | look |
|---|---|---|
| `bilberry_0` to `_2` | about 24 x 14 (0.75 x 0.45 m) | low, dense, twiggy; leaves #4E8A2E to #7FB04A; red-brown stems #7A3A2A; a few dark blue berries in `_2` |
| `bilberry_red_0` | about 24 x 14 | autumn: crimson and orange leaves #A8322A and #C8642E |
| `bilberry_bare_0` | about 24 x 12 | winter: green stems only, #3E6A2A |
| `bracken_0` to `_2` | about 28 x 34 (0.9 x 1.05 m) | tall arching fronds, #6E9A3A to #9DBA56 |
| `bracken_rust_0` to `_1` | about 28 x 30 | October to April: rust #8A4F2B, dark #5E331E, pale dead tips #B07A48 |
| `bracken_crozier_0` | about 16 x 14 | May: short curled shoots |

All colours in this table are *(suggested)*, except bracken rust #8A4F2B, which is from the research.

- **Seasons.** The owner wants every element to change with the season. Give the new cells `[0.0, 4.0]` in the
  `FLOWERS` table: present all year, as the heather cells are. State the intended season states in the tool's
  docstring, so the game change can switch them. Season numbers: 0 = 1 March, 1 = 1 June, 2 = 1 September,
  3 = 1 December.
- **Check:** extend the tool's existing `--check <png>` sheet. Show the new cells at 8x next to `heather_0`,
  `heather_rust_0` and `fern_0`.

### M14. Cornish and Devon hedge banks (priority 14)

- **Files:**
  - a new `tools/make_bank_pixel_art.py`;
  - its output in `assets/textures_hd2d/country/`:
    - `bank_face_<style>_v0..3.png`: 192 x 48 px, 6 x 1.5 m at 32 px/m, tileable left to right;
    - `bank_top_<style>.png`: 192 x 24 px, the turf, gorse or thorn top, 0.75 m deep;
    - `bank_end_<style>.png`: 48 x 48 px;
    - `bank.json`: ppm 32, sizes, and dimensions (height 1.5 m, base 1.5 m, top 0.75 m, batter "concave").
  - The game does not use them yet: banks are drawn as untrimmed hedges today (G5).
- **Regions:** cornwall, dartmoor, devon_exmoor, pembrokeshire, north_wales_slate (Llŷn and Anglesey cloddiau),
  mid_west_wales.
- **Styles (4):**

| style | look | palette |
|---|---|---|
| `cornish_granite` | big rounded and squared granite blocks in 3 to 4 courses with turf joints | wall.json `granite` |
| `cornish_slate` | herringbone ("Jack and Jill") courses of slate on edge, alternate rows leaning opposite ways, a flat foot course | wall.json `slate` |
| `devon_earth` | a turf-faced earth bank with red earth #8C4A3A showing, grass, ferns and primrose leaves | `make_grass_pixel_art.py` greens and red earth |
| `clawdd` | Pembrokeshire and Llŷn slate rubble herringbone, with gorse on top | wall.json `slate` |

- **Rules:** structural pixel art with a seeded random stream, the same approach as `make_wall_pixel_art.py`.
  Structure differs; palettes are reused. Write a `--check <png>` sheet of each style tiled three times beside
  `wall_face_<fam>_v0.png`.
- **This is a new look.** Show it to the owner before anything else is built on it.

---

## 11. Acceptance checks (every batch)

Run these and report the exact commands and results in the commit message, or in the backlog item. Never report
a check you did not run.

1. **Format.**
   - `.venv\Scripts\python.exe -I -B tools\check_voxel_plot.py assets\models_voxel` exits with 0. This covers
     installed, held and new models: plot size, budgets, atlas rules and `styles.json` entries.
   - `... check_voxel_plot.py --strict <every new file>` exits with 0.
2. **Re-tone invariants** (for M2 and the F1 stop-gap):
   - `.venv\Scripts\python.exe -I -B tools\test_voxel_retone.py` passes;
   - `tools\voxel_retone.py check` exits with 0.
3. **Determinism.** Build the batch twice into two scratch folders outside the repository and compare sha1
   lists: all identical.
4. **Renders.**
   - Four views of every new model:
     `.venv\Scripts\python.exe -I tools\model_shots.py --project game_hd2d --out docs\shots\regional_models\<batch> <files>`.
     - It needs the Godot console build at `tools\godot\Godot_v4.7.2-stable_win64_console.exe`. That file is
       local and not in git. If it is missing, ask the owner to run this step.
     - It must print none of the lines it flags: `SCRIPT ERROR`, `SHADER ERROR`, `Parse Error`, `ERROR:`.
   - Plus one sheet per model with both atlases side by side on the 8 x 8 grid. Use PNG for pixel art.
   - For re-tones and stone models, plus a "same stone" strip:
     - the model's stone cell, the matching `wall_face_<fam>_v0.png` and the matching `gate_pillar_<fam>.png`,
       at the same pixel scale;
     - for re-tones, before and after of every changed cell.
5. **Game smoke test** (AGENTS.md), with the batch installed:
   - `godot --headless --path game_hd2d --import`, then the smoke-test ride.
   - No new errors in the log.
   - The `Voxel houses:` line counts the new files in each set.
   - Then put back any `*.import` file the run rewrote (`git status`, `git checkout -- <file>`).
6. **The right model in the right region.** Build test worlds as if they were in the region. They are built
   offline, on a machine whose map cache holds the route. On the owner's PC that is County Durham, so the
   Crawleyside Bank climb from Stanhope works:

   ```powershell
   $env:VELOSCAPE_NO_DOWNLOAD = "1"
   .\.venv\Scripts\python.exe -I builder\build_world.py --climb crawleyside_bank --region cotswolds --name "test region cotswolds"
   Remove-Item Env:VELOSCAPE_NO_DOWNLOAD
   ```

   - The world lands in the repository's `worlds/` folder (the builder's default `--out`). Do not add `--offline`:
     its help text says it gives procedural terrain and land cover, so the world would have no villages.
   - **Check the build log.** If it shows `WARNING: ... download failed`, the cache did not hold the data. The
     world then has procedural land and no villages: stop and ask the owner to build it.
   - **Ride into a village.**
     - Find the village in the world's `world.json`. `regions.settlements[i].s0` is in metres along the route.
     - Run:
       `godot --path game_hd2d -- --world=<the folder the builder printed> --start-km=<s0/1000> --autostart --no-tour --camera=chase --weather=clear --season=spring --power=165 --time=12 --no-hud --screenshot=<png> --shot-after=20`.
     - Take one screenshot per region test.
   - **Expect:**
     - The stone houses show the new tone: honey for `cotswolds`, red for `eden_valley`, slate-stone for
       `lake_district`, grey for `white_peak`, dark for `pennine_gritstone`, buff for `north_pennines`.
     - The game's stone-fallback count for that stone (S6 logs it) is lower than before, or zero, for the house
       types the batch covers.
   - **Negative check.** A `north_pennines` build shows none of the honey, red sandstone or slate-stone models.
     An `east_anglia` build shows none of them either. Its villages are about 15% stone with the key `lime`,
     which stands for flint there, so grey limestone re-tones (wave 2) will appear in East Anglia. Show the owner
     how they look there.
   - **Farms and churches:** check they follow section 7. Held models are absent.
   - **Pubs:** if the stone pubs follow the village stone, say so (G3 is then done). Otherwise keep the extra
     tones held.
   - **Clean up.** Test worlds land in `worlds/`, which is under source control. **Never stage them.** Remove
     the test worlds you made when the batch is done.
7. **The owner's approval.** Send him the check sheets and screenshots for the batch and wait for his OK before
   starting the next batch of the same kind. For honey stone, use the A/B sheet of section 8.5.

---

## 12. What not to do

- **No photo textures, scanned materials, AI-painted texture images or procedural noise.** Every texture is
  pixel art from structural rules and designed palettes, or a re-coloured copy of an installed cell.
- **No text** on any model, sprite or texture: no names, numbers, dates or signs.
- **No new art style.**
  - Buildings are voxel plots as in section 4.
  - Small things are pixel props.
  - Walls, hedges and banks are pixel art at 32 px/m.
  - No smooth low-poly Blender buildings, no Meshy buildings, no painted trees. The owner switched PixelLab
    conifer pictures off, except on Christmas tree farms.
- **Do not edit game or builder code:** nothing under `game_hd2d/` or `builder/`, no shaders, and not
  `builder/veloscape_builder/data/regions_gb.json`. Do not edit `tools/make_wall_pixel_art.py`. If the game needs
  a change, write it in the BACKLOG Inbox (section 7).
- **Keep within the plot sizes** of section 4.3. Nothing in front of the plot's front line. Exact depths.
- **Do not overwrite, rename, re-order or delete installed models.** Do not change existing `styles.json`
  entries. Do not change existing atlas cells, grass cells or wall art.
- **No downloads and no uploads without the owner's agreement** in the conversation, for that batch.
  - That includes models, textures, packages, fonts, map data and elevation data.
  - That includes sending pictures, models or route files to any service (PixelLab, Meshy, any image or 3D API).
  - The PixelLab picture, Meshy image-to-3D and `px_bake.py` route (`tools/pixel_props`) is the approved route
    for small props. It uploads to Meshy with the owner's own key and spends his credits. Only use it when he
    says so, and never read, print or copy his `MESHY_API_KEY`.
  - Run the builder with `VELOSCAPE_NO_DOWNLOAD=1`.
- **Keep the repository private.** Route files hold geographic data.
- **Do not commit** test worlds, caches, renders outside `docs/shots/regional_models/`, tool installs (Godot,
  Blender) or anything holding credentials.
- **No new Python dependencies.** numpy, scipy and Pillow only. No compiled extras.

---

## 13. Files to deliver (exact paths)

Tools and data:

| path | new or changed | what |
|---|---|---|
| `tools/check_voxel_plot.py` | new | format and styles checker (9.1) |
| `tools/voxel_retone.py` | new | re-tone tool (section 8) |
| `tools/voxel_retone.json` | new | tones, roof colours, jobs (8.2 B) |
| `tools/test_voxel_retone.py` | new | plain-assert tests (8.6) |
| `assets/models_voxel/cellmaps.json` | new | checked cell maps of every re-tone source (8.2 A) |
| `tools/voxel_plots/build_plots.py` and the package's other modules | new | writer for new voxel plots (9.2) |
| `tools/voxel_plots/cells/<material>.png`, `tools/voxel_plots/cells/cells.json` | new | material cell library and where each came from |
| `assets/source/voxel/<set>/<Name>.vox` | new, if you model in MagicaVoxel | design sources |
| `tools/stone_props.py` | new | stone stiles and gateposts (9.3, M10) |
| `tools/make_grass_pixel_art.py` | changed | bilberry and bracken cells (M13) |
| `tools/make_bank_pixel_art.py` | new | hedge-bank art (M14) |
| `assets/models_voxel/styles.json` | changed, additions only | one entry per installed new model |
| `assets/models_voxel/_hold/styles_hold.json` | new | entries for held models |
| `BACKLOG.md` | changed | your batch items; Inbox items G1 to G5 if missing |

Models and art:

| path | what |
|---|---|
| `assets/models_voxel/<set>/<Name>.glb` | installed new models and re-tones (M1 to M4, M7 to M9, M11 and M12 as section 7 allows) |
| `assets/models_voxel/_hold/<set>/<Name>.glb` | held models (section 7) |
| `assets/models_voxel/chapel/<Name>.glb` | chapels (M6, M9) |
| `assets/models_voxel/field_barn/<Name>.glb`, `assets/models_voxel/sheepfold/<Name>.glb` | field barns and sheepfolds (M5) |
| `assets/models/stile_stone/px_<name>/px_<name>.glb` and `px.json` | stone stiles (M10) |
| `assets/models/gatepost_stone/px_<name>/px_<name>.glb` and `px.json` | stone gateposts (M10) |
| `assets/textures_hd2d/country/grass_atlas.png`, `grass.json` | regenerated with the new cells (M13) |
| `assets/textures_hd2d/country/bank_face_<style>_v0..3.png`, `bank_top_<style>.png`, `bank_end_<style>.png`, `bank.json` | hedge-bank art (M14) |
| `docs/shots/regional_models/<batch>/` | renders, atlas sheets, "same stone" strips, A/B sheets, region-test screenshots |

For each batch, report:

- the files added, with sizes;
- the commands of section 11 and their results;
- the styles entries;
- which models are held and why;
- anything you could not do.
