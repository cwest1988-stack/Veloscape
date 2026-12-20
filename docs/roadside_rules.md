# Veloscape roadside rules

How the world builder decides what you see beside the road. It follows real British roads,
using the research listed at the end. Only villages and towns come from the map. Everything
else is generated from the shape of the land, with fixed randomness, so a route always rebuilds
the same way.

The rules live in `builder/veloscape_builder/plan.py`. The numbers below are the ones in the code.

---

## The five settings

Every stretch of road is one of five settings. "Rural" and "farmland" are separate:

- **Lane** is the winding country lane: tall, untrimmed hedges and lots of trees.
- **Farmland** is open, flatter ground with neat fields.

| Setting | Where it happens |
|---|---|
| Village / town | Where the map shows houses close together beside the road |
| Lane ("rural") | Rolling, middling ground, and around villages |
| Farmland | Flatter, lower ground |
| Woodland | Sometimes on long, steady, gentle slopes (about 1.5–6%) |
| Moorland | Above the upland line (300 m by default) |

A setting always lasts at least **400 m** (woods at least 300 m), so nothing flickers on and off.
The builder also ignores a dip of a few metres either side of the moor line.

### Village / town
**What you'd see:** houses fronting the road behind a pavement, with a granite kerb, all standing
level with the road. Street lights. Terraces, cottages and the odd block of flats in the middle;
detached houses, bungalows and semis towards the edges. Front-garden walls and drives.
A pillar box. Bus stops. Drains in the gutter. Speed-limit and village-name signs at each edge.

**Rules:**
- The map only says *where* a built-up area is: mapped buildings close to the road, or a housing
  estate (land the map marks residential) whose houses the map hasn't drawn. The houses themselves
  are made up: none follows a mapped building, and every one runs parallel with the road.
- An estate counts only beside a street a house could front: not a trunk road or motorway, and not
  a cycle path or footpath (estates back onto those behind a fence or verge), and not caravan or
  holiday parks. Where the estate's land stops for a school, a park or a field, that side of the
  road stops too (where both sides stop for less than 200 m, the place carries on, as any village
  does). A stretch built-up only by an undrawn estate inside a town is part of the town
  however short: no cottages, no village church, and its pub goes as in a town's suburbs. One out
  in the country is a village like any other.
- Six kinds of plot:
  - **Terrace:** a row of 3–6 two-storey houses, on the pavement or behind small front gardens.
  - **Cottages:** 1–3 low cottages with steep roofs, usually right on the pavement, often whitewashed.
  - **Semi-detached pair:** set back 4–7 m, a drive down each side.
  - **Detached:** set back 6–9 m behind a front garden, usually with a garage and a drive at one side.
  - **Bungalow:** wide and single-storey, often with a hipped roof, a drive at one side.
  - **Flats:** a block of three or four storeys with parking in front.
- Terraces, semi-detached pairs and cottages are real 3D models when they are installed
  (`tools/import_house_models.py`): a Victorian brick terrace of three with railed front gardens
  (one or two of it end to end), a 1930s pair on its lawn, and a thatched cottage in its garden.
  The plot takes the model's size. Detached houses, bungalows and flats are still built from
  simple shapes.
- Streets keep a character: each 70–180 m of roadside has one main kind (about 70% of its
  plots), and the two sides of the road match about half the time.
- A built-up stretch of up to 300 m of road is a **small village**: mostly cottages (58%), with
  detached houses (20%), bungalows (12%) and the odd semi or short terrace, and gaps between most
  plots. Anything longer (a large village or a town) has no cottages.
- Middle of a town: terraces 43%, semis 23%, detached 16%, bungalows 10%, flats 8%.
  Edge of a town: detached 38%, bungalows 29%, semis 26%, terraces 7%, no flats, and more gaps
  between plots. Stone country gets more terraces.
- **A church in every village** (2 Dec 2026): a stone parish church with a tower, in its churchyard
  (22 x 19 m) behind a low stone wall, with a roofed lychgate at the gate, gravestones and two yews.
  One per village (a built-up stretch of up to 650 m), never in a town, on a straight, level piece of
  road away from side roads, junctions, bridges and streams. If the main road has no such spot, it may
  stand up one of the village's side streets instead.
- **Pubs** (2 Dec 2026): a two-storey pub with its name on a board, a sign on a post, hanging baskets
  and a beer garden at the side. One in each village (not right next to the church) and in the
  suburbs of towns (not the centre), at least 800 m apart along the route. Three looks: stone
  ("The Royal Oak"), white render ("The Crown") and red brick ("The Bell Inn"); stone country gets
  more of the stone one.
- In the middle of a town a second row of houses often stands behind the back gardens.
- The ground is level with the road for 26 m either side, so houses, gardens and drives are not
  down (or up) a bank from the road. On a steep hillside it is 13 m and only terraces and
  cottages are built there.
- No house on a river, across a side road, or round a tight bend.
- Pavement on both sides. A street light every 33 m. One pillar box near the middle of each
  village.
- Bus shelters at least 320 m apart. Drains every 22 m.
- A village doesn't stop for a gap of less than 200 m.

### Lane ("rural")
**What you'd see:** tall, overgrown hedgerows, often with oak and ash trees growing out of them,
close to the road. Narrow grass verges. Stone walls instead of hedges on steep ground in stone
country. The odd gate into a field.

**Rules:**
- Hedges about 2.5 m tall and 1.9 m deep, untrimmed and uneven.
- A hedgerow tree in about 1 in 12 lengths of hedge.
- Walls become likely on steep ground (4–9%+ gradient), less so in brick country.
- Field gates every 90–300 m.
- Fields behind: sheep 30%, cattle 15%, crops otherwise.

### Farmland
**What you'd see:** neat, flail-trimmed hedges, lower than in the lanes. Wider verges. Big
fields behind, with sheep or cattle grazing. Regular field gates. Fewer trees. Stone walls on
high ground in stone country, and sometimes post-and-wire fencing.

**Rules:**
- Hedges trimmed to about 1.6 m tall and 1.3 m deep, neat and even.
- Hedgerow trees rare (about 1 in 40).
- Walls on high or steep ground (stone country). Wire fence about 1 stretch in 6.
- Fields: sheep 45%, cattle 25%, crops 30%. High walled fields are always grazing.
- A stile with a wooden **PUBLIC FOOTPATH** fingerpost every 0.7–1.6 km (lane or farmland).
  Highway authorities must signpost every path where it leaves a road.

### Woodland
**What you'd see:** trees in clumps with small clearings, holly, hazel and bramble underneath,
and broadleaf low down giving way to conifer plantations higher up. The edge is sometimes open,
sometimes a sagging wire fence, sometimes an old wall.

**Rules:**
- The wood reaches 38–70 m back from the road, with a ragged back edge.
- Trees start 3–4.6 m from the tarmac.
- A wood on one side only about 1 time in 6.

### Moorland
**What you'd see:** open, unfenced road across heather, grass and gorse, with sheep grazing
loose, some right on the verge. Red-and-white snow poles on the highest parts. A cattle grid
wherever the fences end. Where the road climbs very steeply the moor may be walled instead.

**Rules:**
- Each continuous moor is either **open** or **walled**, never switching back and forth. Steep
  moors are more likely to be walled.
- Open moor gets a cattle grid at each end, and sheep can be anywhere more than about 1.3 m
  from the tarmac.
- Snow poles every 40 m, alternating sides, above 400 m.
- No hedges on the moor: a planned hedge there becomes a wall.

---

## How settings change into each other

| From → to | What happens |
|---|---|
| Lane ↔ farmland | The change happens at a field corner. Over 60 m the hedge gets trimmed lower (or grows out) and the hedgerow trees thin out (or appear). |
| Lane / farmland → woodland | Over 150 m the hedgerow trees thicken (up to 1 in 4 lengths of hedge) and single trees appear in the field behind. The wood's depth grows over its first 60 m, so the trees close in gradually. Leaving a wood does the same in reverse. |
| Lane / farmland → moorland | The last 250 m becomes walled rough pasture: walls replace hedges, fields get bigger with fewer gates, and sheep graze. Then the last wall ends at a **cattle grid**: steel bars over a pit, low stone walls at each side, a bypass gate across the verge beside it, a "cattle grid" warning sign 45–100 m before it and a "sheep" sign 30 m after it. Then open moor. Leaving the moor is the same in reverse. A walled moor just carries its walls on, with no grid. |
| Woodland → moorland | The wood's edge (wire or wall) runs right up to the cattle grid, then open moor. |
| Countryside → village | The last 250 m before a village gets scattered houses, more of them closer to the village. Each sits 5–14 m back behind its own garden wall, hedge or fence, with a gap for the drive, and some have a post box on a post. Hedges are trimmed. For the last 80 m a footway runs on the left, with street lights along it. At the edge: speed-limit and village-name signs, then pavements on both sides. The first 70 m of the village has detached houses and semis with gaps between, then terraces. Leaving reverses all of it, with a national-speed-limit sign. |
| Moorland → village | The same village-edge rules apply, after the cattle grid and the walled fringe. |

Wherever a boundary type changes (hedge to wall, for example), it changes at a field corner,
never in the middle of a field.

## Gaps in hedges and walls

A boundary only breaks for one of these reasons:
- a field gate (3.6–4.4 m wide; about 1 in 5 stands open);
- a stile;
- a driveway;
- a side road or farm track;
- a bridge;
- a stream;
- a building;
- the road passing the same place a second time.

## Other details

- **Grit bins (yellow):** at junctions on gradients steeper than 1 in 15 (6.7%), at junctions in
  villages on gradients over 4%, and every 350–600 m up lanes steeper than 10%.
- **Side roads:** every 110–320 m in villages and every 0.5–2 km in the country, sometimes as a
  crossroads.
- **Farm and forestry tracks:** every 0.5–1.7 km, each with a gate.
- **Road markings (unchanged):** a centre line only where the road is wider than about 5.4 m;
  edge lines only on roads wider than about 6.8 m.
- **Verges:** level with the tarmac, about 2 m of grass before the hedge or wall.

## Not done yet (would need models or more work)

- Passing places on single-track roads. The road width still comes from the map.
- Benches and village greens (churches and pubs: done 2 Dec 2026, see Village / town).
- Telephone boxes and noticeboards.
- Bracken as its own plant on the moor.
- Livestock that moves (the sheep and cattle stand still).
- Proper Friesian (black-and-white) markings on cows: they're plain black, brown or red.
- Stone stiles in walls: all stiles are wooden.

## Sources

- Traffic Signs Manual, Chapter 5 (centre lines on rural roads under 5.5 m) and Chapter 4
  (cattle grid warning sign, diagram 552):
  [Chapter 5](https://assets.publishing.service.gov.uk/media/5c4ace6ded915d38a0611abc/traffic-signs-manual-chapter-05.pdf),
  [Chapter 4](https://assets.publishing.service.gov.uk/government/uploads/system/uploads/attachment_data/file/772037/traffic-signs-manual-chapter-4.pdf)
- Cattle grids: [Highland Council cattle grid details](https://www.highland.gov.uk/downloads/file/7488/sd-2600-02-cattle-grid-details)
  (signs about 45–100 m before, bypass gate);
  [British Horse Society advice](https://www.bhs.org.uk/media/l0dmwjqn/cattle-grids-0626.pdf)
  (bypass gate in line with the grid, separated from it);
  [GOV.UK common land guidance sheet 10](https://www.gov.uk/government/publications/common-land-guidance-sheet-10-highways-and-cattle-grids)
- Peak District landscape (gritstone walls on higher ground, hedges lower down, open moor grazed
  by sheep, walled fields on the moor fringe):
  [Derbyshire Landscape Character: Dark Peak](https://www.derbyshire.gov.uk/site-elements/documents/pdf/environment/conservation/landscapecharacter/part-1.1-dark-peak.pdf),
  [Peak Fringe](https://www.derbyshire.gov.uk/site-elements/documents/pdf/environment/conservation/landscapecharacter/part-1.3-derbyshire-peak-fringe-and-lower-derwent.pdf),
  [Dark Peak character statement](https://www.peakdistrict.gov.uk/__data/assets/pdf_file/0021/76800/51-Dark-Peak-Character-Statement-13-Nov-2017.pdf),
  [White Peak character statement](https://www.peakdistrict.gov.uk/__data/assets/pdf_file/0038/76799/52-White-Peak-Character-Statement-21-Nov-2017.pdf),
  [Boundaries and enclosure (PDNPA)](https://reports.peakdistrict.gov.uk/ccva/docs/assessments/culturallandscapes/boundaries/summary)
- Hedgerows (flail trimming, hedgerow trees, lanes being species-rich):
  [Hedgelink management cycle](https://ptes.org/wp-content/uploads/2014/09/Hedgelink_Hedge_Management_Cycle.pdf),
  [GOV.UK CHRW4 manage hedgerows](https://www.gov.uk/find-funding-for-land-or-farms/chrw4-manage-hedgerows),
  [Exmoor hedge management guide](https://www.exmoor-nationalpark.gov.uk/__data/assets/pdf_file/0021/148314/Hedge-Management-Guide-lo-res.pdf)
- Verges (about 2–4 m, a 1 m safety cut by the road):
  [Plantlife verge management](https://www.plantlife.org.uk/learning-resource/road-verge-green-space-management-best-practice/),
  [Cumbria Wildlife Trust verges leaflet](https://www.cumbriawildlifetrust.org.uk/sites/default/files/2026-03/road-verges-leaflet.pdf)
- Village gateways (speed-limit and name signs together, slow down from the gateway):
  [GOV.UK traffic calming](https://gov.uk/government/publications/know-your-traffic-signs/traffic-calming),
  [TAL 1/04 village speed limits](https://tsrgd.co.uk/pdf/tal/2004/tal-1-04.pdf)
- Woodland edges (graded edges, scrub between wood and open ground):
  [Forestry Commission: why woodland edge matters](https://forestrycommission.blog.gov.uk/2025/04/16/why-woodland-edge-matters/),
  [GOV.UK edge design guidance](https://www.gov.uk/guidance/edge-design-for-woodland-integration-resilience-and-biodiversity)
- Footpath signposts where a path leaves a road:
  [Countryside Act 1968 s27](https://www.legislation.gov.uk/ukpga/1968/41/section/27),
  [Ramblers: signposts and waymarks](https://ramblers.org.uk/go-walking-hub/signposts-and-waymarks)
- Grit bins (steep gradients, bends, junctions; 1 in 15 thresholds):
  [Ayrshire grit bin criteria](https://www.ayrshireroadsalliance.org/Resources/pdf/Winter-and-gritting/Grit-Bin-Policy-and-Request-Form/Grit-bin-request-form.pdf),
  [York assessment](https://democracy.york.gov.uk/%28S%28er5fig3cbkjmjx55ekdxrgfc%29%29/documents/s83967/Annex%201.pdf)
- Snow poles (taller edge markers where snow can hide normal ones):
  [SABRE: edge of carriageway marker](https://www.sabre-roads.org.uk/wiki/index.php?title=560)
- Village layout (villages around a centre or strung along a road, dispersed farmsteads in the
  Peak): [Historic England: South West Peak](https://historicengland.org.uk/research/results/reports/8070/SouthWestPeakUplandandUplandFringe)

---

## Roundabouts

How every roundabout must look (mini or regular) is set out in `docs/roundabout_rules.md`.
