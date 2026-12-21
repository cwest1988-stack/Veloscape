# V-012 C6 sandstone pilot

The owner approved the three mapped changes. The new model is 240,580 bytes and has the original 1,472 triangles. Its style entry is `{"finish": "stone", "tone": "sand"}`.

| Atlas cell | Change | Mean RGB before | Mean RGB after |
|---|---|---|---|
| (0, 2) | House and boundary stone | 165.7, 148.9, 127.3 | 131.9, 119.8, 95.9 |
| (1, 4) | Buff sandstone roof flags | 53.2, 74.0, 105.4 | 110.0, 106.1, 91.9 |
| (2, 0) | Chimney stack becomes the same sandstone | 162.7, 81.0, 55.7 | 131.9, 119.8, 95.9 |

The retone uses the existing sandstone field-wall palette. Geometry, UVs, the emissive PNG and all other albedo cells are unchanged. The checker recognizes the original row's flat two-band paint swatches separately from window sprites.

## Verification

- `python -I -B tools/test_voxel_retone.py` passed C6, the R02 honey reference and the F1 sandstone reference. It checks the byte-identical geometry and emissive buffer views, exact changed cells, colour constraints, deterministic output and invalid-input refusals.
- `python -I -B tools/voxel_retone.py build` and `check` passed.
- `python -I -B tools/check_voxel_plot.py --strict assets/models_voxel/cottage_row/Sandstone_C6_Stone_Row.glb` passed.
- Godot model studio rendered four views of the original and sandstone models without script or shader errors.
- The offline Crawleyside Bank preview used cached OSM data. An elevation tile was missing and the builder used procedural elevation. The preview contained one North Pennines sandstone settlement, where Godot loaded three new C6 row instances. [In-game view](weardale-in-game.png). This local run does not measure the separate 40-house acceptance route.
- The Sogocycle smoke test reached riding and produced a frame log. It emitted the existing Garage v14 missing Upright messages. Headless import emitted editor safe-save permission errors.
