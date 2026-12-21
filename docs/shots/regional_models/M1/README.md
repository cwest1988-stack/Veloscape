# V-012 M1 stone farmyards

The four versions share a bank barn, a three-bay farmhouse, a front yard and stone boundary walls. The variants use the same 26 × 18 m plot and each has 940 triangles. The textures come from existing farm and semi-detached atlas cells. The generator adjusts the stone and roof palettes and copies the lit window sprite.

| File | Bytes | Style | Placement |
|---|---:|---|---|
| `F6_Stone_Farm_Sandstone.glb` | 130,288 | stone, sand, stone farm | Installed |
| `F7_Stone_Farm_Gritstone.glb` | 130,428 | stone, grit, stone farm | Installed |
| `F8_Stone_Farm_Limestone.glb` | 130,160 | stone, lime, stone farm | Held pending G2 |
| `F9_Teesdale_White_Farm.glb` | 136,224 | light, stone farm | Installed |

## Checks

- `tools/check_voxel_plot.py --strict <the four new GLBs>` passed 4/4.
- `tools/check_voxel_plot.py assets/models_voxel` passed 114/114 in compatibility mode, with UV warnings in 39 legacy models. Strict mode treats those crossings as errors. A truncated GLB failed the checker.
- `tools/voxel_plots/build_plots.py --out <scratch>` produced identical SHA-256 hashes across two builds and the installed copies.
- Godot model studio rendered four views of each GLB and reported no script or shader errors. The studio command used the available Godot executable outside the repository because `tools/godot` was absent.
- The Windows headless import reported an editor safe-save permission error. The Sogocycle smoke ride entered the riding state and placed five voxel farmyards, including one copy of each new installed variant. The ride emitted the existing Garage v14 missing `Upright` blend-shape messages.
- The offline North Pennines preview of the Stanhope GPX used cached OSM and elevation data. The builder assigned sandstone and found no qualifying settlements on that short route, so it cannot verify village selection. G2 is still required to tie the selected farmyard to the local stone.

The review set includes an overview, four-view sheets, both atlases for each model, and stone comparisons at the same displayed scale. The representative ride data and map caches stay in scratch.

The Stanhope ride placed the gritstone farm at km 4.24. The final in-game image shows the raised yard on that slope and records the current stone-selection mismatch.
