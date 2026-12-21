"""Land-cover rasterisation (OSM polygons + procedural gap filling) and shader weight maps."""
from __future__ import annotations

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import gaussian_filter

from .noise import Noise, smoothstep
from .osm import (FARMLAND, FOREST_BROAD, FOREST_CONIFER, FOREST_MIXED, GRASS, HEATH, MEADOW, PARK, ROCK, SAND,
                  SCRUB, URBAN, WATER, WETLAND)

UNSET = 255
LAND_HOUSING = 1        # LandcoverRasteriser.housing_codes: housing land (osm.is_housing) ...
LAND_WATER = 2          # ... the sea, a river or a lake (WATER) ...
LAND_TOWN = 3           # ... other town land (URBAN: industry, shops, railway yards); 0 any other land (and
                        # residential land that is no housing: rural, caravan sites, holiday parks)


class LandcoverRasteriser:
    def __init__(self, osm):
        self.areas = sorted(osm.areas, key=lambda a: -a.area) if osm and osm.available else []
        if self.areas:
            self.bb = np.array([[min(p[:, 0].min() for p in a.outer), min(p[:, 1].min() for p in a.outer),
                                 max(p[:, 0].max() for p in a.outer), max(p[:, 1].max() for p in a.outer)]
                                for a in self.areas])
        else:
            self.bb = np.zeros((0, 4))

    def rasterise(self, x0, z0, res, nx, nz) -> np.ndarray:
        """Class raster with pixel (r, c) centred at (x0 + c*res, z0 + r*res). Unmapped pixels = UNSET."""
        return self._draw(x0, z0, res, nx, nz, UNSET, lambda a: int(a.cls))

    def housing_codes(self, x0, z0, res, nx, nz) -> np.ndarray:
        """Per pixel of the same grid: LAND_HOUSING (osm.is_housing), LAND_WATER (the class raster's WATER, the sea
        included), LAND_TOWN (the rest of URBAN but residential land) or 0 (backlog V-015: plan.housing_gate measures
        an estate's share of the land, not of the sea beside it). Residential land that is no housing (rural, a
        caravan site or holiday park) is 0, not town land: a caravan park beside a village doesn't make it a town's
        estate (plan.estate_in_town). The areas are drawn in the same order as the class raster's, so a park or a
        wood mapped over an estate's polygon is not housing."""
        from .osm import is_housing
        return self._draw(x0, z0, res, nx, nz, 0,
                          lambda a: LAND_HOUSING if is_housing(a) else LAND_WATER if a.cls == WATER
                          else LAND_TOWN if a.cls == URBAN and (getattr(a, "tags", None) or {}).get("landuse")
                          != "residential" else 0)

    def _draw(self, x0, z0, res, nx, nz, background, value) -> np.ndarray:
        """Every area hitting the grid filled with value(area), largest first, over `background`."""
        img = Image.new("L", (nx, nz), background)
        if not len(self.areas):
            return np.asarray(img).copy()
        x1, z1 = x0 + nx * res, z0 + nz * res
        hit = np.nonzero((self.bb[:, 0] < x1) & (self.bb[:, 2] > x0) & (self.bb[:, 1] < z1) & (self.bb[:, 3] > z0))[0]
        draw = ImageDraw.Draw(img)

        def px(p):
            return [((pt[0] - x0) / res + 0.5, (pt[1] - z0) / res + 0.5) for pt in p]

        for k in hit:
            a = self.areas[k]
            if not a.inner:
                for ring in a.outer:
                    if len(ring) >= 3:
                        draw.polygon(px(ring), fill=value(a))
            else:
                mask = Image.new("L", (nx, nz), 0)
                md = ImageDraw.Draw(mask)
                for ring in a.outer:
                    if len(ring) >= 3:
                        md.polygon(px(ring), fill=255)
                for ring in a.inner:
                    if len(ring) >= 3:
                        md.polygon(px(ring), fill=0)
                img.paste(value(a), mask=mask)
        return np.asarray(img).copy()


def treeline_for_latitude(lat: float) -> float:
    return float(np.clip(5600 - 80 * abs(lat), 400, 3800))


def procedural_classes(X, Z, H, slope_deg, noise: Noise, treeline: float, allow_forest: bool, allow_urban: bool,
                       road_d=None):
    """Plausible land cover from noise, altitude and slope."""
    X, Z = noise.at(X, Z)   # journey plane (noise.py); X / Z are only used for noise here
    n1 = noise.fbm(X / 700.0, Z / 700.0, 4) + 0.35 * noise.fbm(X / 160.0, Z / 160.0, 2)
    n2 = noise.fbm(X / 900.0 + 50, Z / 900.0 - 30, 3)
    cls = np.full(X.shape, GRASS, dtype=np.uint8)
    farm = (slope_deg < 11) & (H < treeline - 300) & (n2 > 0.12)
    cls[farm] = FARMLAND
    meadow = (~farm) & (n2 > -0.55)
    cls[meadow] = MEADOW
    heath = (H > treeline - 450) & (n1 < 0.15)
    cls[heath] = HEATH
    if allow_forest:
        forest = (n1 > 0.3) & (H < treeline + 50 * n2) & (slope_deg < 42)
        conifer_bias = smoothstep(treeline - 700, treeline - 100, H) + 0.4 * noise.fbm(X / 400, Z / 400, 2)
        cls[forest & (conifer_bias > 0.55)] = FOREST_CONIFER
        cls[forest & (conifer_bias <= 0.55) & (conifer_bias > 0.25)] = FOREST_MIXED
        cls[forest & (conifer_bias <= 0.25)] = FOREST_BROAD
        scrub = (~forest) & (n1 > 0.2) & (n1 <= 0.3)
        cls[scrub & (cls != FARMLAND)] = SCRUB
    rock = (slope_deg > 38) | (H > treeline + 350 + 120 * n1)
    cls[rock] = ROCK
    if allow_urban and road_d is not None:
        v = noise.fbm(X / 1600.0 + 300, Z / 1600.0, 3)
        urban = (v > 0.42) & (np.nan_to_num(road_d, nan=1e9, posinf=1e9) < 110) & (slope_deg < 14)
        cls[urban] = URBAN
    return cls


FBM2_SIGMA = 0.23        # spread of a two-octave Noise.fbm (measured, 18 Dec 2026): its normal CDF is near uniform


def moor_cover_noise(noise: Noise, X, Z):
    """0..1, near uniform, in patches a few hundred metres across: a moor pixel is heather where this is below the
    region's moor_cover, else moor grass (procedural_classes_gb, roadside.restyle_ground use the same field)."""
    from scipy.special import ndtr
    gX, gZ = noise.at(X, Z)   # journey plane (noise.py)
    return ndtr(noise.fbm(gX / 240.0 + 31.0, gZ / 240.0 - 57.0, 2) / FBM2_SIGMA)


def region_rule(field, X, Z, ridx, table, grid=None):
    """A region rule at points (float32): the world's RegionGrid's (blurred across region edges, regions.py) when
    given, else the value of each point's own region (ridx, table.vector). Points without a region: NaN."""
    if grid is not None:
        return grid.rule(field, X, Z)
    r = np.asarray(ridx)
    v = table.vector(field)
    return np.where(r >= 0, v[np.maximum(r, 0)], np.nan).astype(np.float32)


def procedural_classes_gb(X, Z, H, slope_deg, noise: Noise, ridx, table, grid=None, road_d=None, moor_m=None):
    """Land cover for the unmapped ground of a British world (backlog V-011, docs/british_regions.md S3), from the
    region's heights rather than the latitude's tree line: above the moor line (wobbling 15 m with the noise) heather
    moor where moor_cover_noise < moor_cover, else moor grass; bare rock on cliffs and far above the moor line; below
    it woods (more or fewer by the region's woodland, none above its tree limit, conifer plantations from 200 m by its
    conifer share), crops only below its arable limit where it grows them, else meadow and grass. X, Z, H, slope
    may be any shape (fill_unset passes only the unset pixels); rules are read only where they are needed. ridx:
    region index per point (-1 none: plain GRASS, fill_unset gives those the old classes). moor_m: one moor line for
    every point (--upland), as the roadside zones and the plan then use, instead of the region's."""
    X = np.asarray(X, np.float64)
    Z = np.asarray(Z, np.float64)
    H = np.asarray(H, np.float64)
    slope_deg = np.asarray(slope_deg, np.float64)
    ridx = np.asarray(ridx)
    gX, gZ = noise.at(X, Z)   # journey plane (noise.py)
    n1 = noise.fbm(gX / 700.0, gZ / 700.0, 4) + 0.35 * noise.fbm(gX / 160.0, gZ / 160.0, 2)
    n2 = noise.fbm(gX / 900.0 + 50, gZ / 900.0 - 30, 3)
    cls = np.full(X.shape, GRASS, dtype=np.uint8)
    ok = ridx >= 0

    def rule(field, m):
        return region_rule(field, X[m], Z[m], ridx[m], table, grid).astype(np.float64)
    ml = np.full(X.shape, np.inf)
    ml[ok] = rule("moor_line", ok) if moor_m is None else float(moor_m)
    moor = ok & (H > ml + 15.0 * n1)
    if moor.any():
        cls[moor] = np.where(moor_cover_noise(noise, X[moor], Z[moor]) < rule("moor_cover", moor), HEATH, GRASS)
    low = ok & ~moor
    if low.any():
        h, sl, a1, a2 = H[low], slope_deg[low], n1[low], n2[low]
        farm = (sl < 11) & (h < rule("arable_max", low)) & (a2 > 0.12) & (rule("stock_arable", low) > 0.15)
        sub = np.where(farm, FARMLAND, np.where(a2 > -0.55, MEADOW, GRASS)).astype(np.uint8)
        forest = (a1 > 0.3 / rule("woodland", low)) & (h < rule("tree_limit", low)) & (sl < 42)
        if forest.any():
            # conifer plantations on the upland fringe: the region's conifer share of the wood, from 200 to 550 m
            # (worked out on the wood's own pixels only: the noise and the rule are per point)
            fw = np.flatnonzero(low)[forest]
            xf, zf = X.ravel()[fw], Z.ravel()[fw]
            share = region_rule("conifer", xf, zf, ridx.ravel()[fw], table, grid).astype(np.float64) \
                * smoothstep(200.0, 550.0, h[forest])
            v = moor_cover_noise(noise, xf + 913.0, zf - 577.0)
            sub[forest] = np.where(v < share, FOREST_CONIFER, np.where(v < 1.5 * share, FOREST_MIXED, FOREST_BROAD))
        scrub = (~forest) & (a1 > 0.2) & (a1 <= 0.3) & (sub != FARMLAND)
        sub[scrub] = SCRUB
        cls[low] = sub
    rock = (slope_deg > 38) | (H > ml + 450.0)
    cls[rock] = ROCK
    if road_d is not None:
        v = noise.fbm(gX / 1600.0 + 300, gZ / 1600.0, 3)
        urban = (v > 0.42) & (np.nan_to_num(np.asarray(road_d, np.float64), nan=1e9, posinf=1e9) < 110) & (slope_deg < 14)
        cls[urban] = URBAN
    return cls


TOWN_CTX = 800.0         # m: square in which ...
TOWN_CTX_SHARE = 0.25    # ... this much mapped town land makes an unmapped gap town grass, not a field (plan.URBAN_CTX)


def town_context(cls, res):
    """Share of mapped town land (URBAN) in the TOWN_CTX square round each pixel of a raw (unfilled) class raster."""
    from scipy.ndimage import uniform_filter
    return uniform_filter((cls == URBAN).astype(np.float32), int(TOWN_CTX / res) | 1, mode="nearest")


def town_at(tctx, X, Z):
    """Town mask at points from build's (share raster, origin x, origin z, res); None without one."""
    if tctx is None:
        return None
    share, ox, oz, res = tctx
    c = np.clip(np.round((X - ox) / res).astype(int), 0, share.shape[1] - 1)
    r = np.clip(np.round((Z - oz) / res).astype(int), 0, share.shape[0] - 1)
    return share[r, c] >= TOWN_CTX_SHARE


def fill_unset(cls, X, Z, H, slope_deg, noise, treeline, osm_cover, road_d=None, town=None, regions=None,
               moor_m=None):
    """Fill unmapped pixels. `osm_cover` (bool or bool array) marks where OSM was queried: there
    OSM maps woods and towns well but often leaves farmland unmapped, so gaps get open land only.
    Outside OSM coverage (or offline) everything is procedural.
    regions (British worlds, backlog V-011): the world's regions.RegionGrid; the unmapped pixels then take
    procedural_classes_gb (the region's moor line, tree limit, crops ...) where they have a region, the old classes
    elsewhere. None: exactly as before. moor_m: one moor line instead of the regions' (--upland)."""
    unset = cls == UNSET
    out = cls.copy()
    if unset.any() and regions is not None:
        shape = cls.shape
        Xb, Zb, Hb, Sb = (np.broadcast_to(np.asarray(a, np.float64), shape) for a in (X, Z, H, slope_deg))
        Xu, Zu = Xb[unset], Zb[unset]
        ridx = regions.region_at(Xu, Zu)
        rd = None if road_d is None else np.broadcast_to(np.asarray(road_d), shape)[unset]
        full = procedural_classes_gb(Xu, Zu, Hb[unset], Sb[unset], noise, ridx, regions.table, regions, road_d=rd,
                                     moor_m=moor_m)
        if (ridx < 0).any():
            old = procedural_classes(X, Z, H, slope_deg, noise, treeline, allow_forest=True, allow_urban=True,
                                     road_d=road_d)[unset]
            full = np.where(ridx >= 0, full, old)
        open_only = np.where(np.isin(full, [FOREST_BROAD, FOREST_CONIFER, FOREST_MIXED, SCRUB, URBAN]), MEADOW, full)
        cover = np.broadcast_to(np.asarray(osm_cover, bool), shape)[unset]
        out[unset] = np.where(cover, open_only, full)
    elif unset.any():
        full = procedural_classes(X, Z, H, slope_deg, noise, treeline, allow_forest=True, allow_urban=True, road_d=road_d)
        open_only = np.where(np.isin(full, [FOREST_BROAD, FOREST_CONIFER, FOREST_MIXED, SCRUB, URBAN]), MEADOW, full)
        proc = np.where(osm_cover, open_only, full)
        out[unset] = proc[unset]
    if town is not None:
        # In a town (town_at) the map's gaps (riversides, railway land, scraps between estates) and its grass / meadow
        # are town greens, not crops: PARK, which the game's crop fields keep off (WorldData.farmable reads it)
        # (owner, 10 Dec 2026: the Sunderland riverside came out as sunflower fields and ploughed soil).
        green = (unset & np.isin(out, [FARMLAND, MEADOW, HEATH, GRASS])) | (~unset & np.isin(cls, [MEADOW, GRASS]))
        out[town & osm_cover & green] = PARK
    return out


def slope_degrees(H, res):
    gz, gx = np.gradient(H, res)
    return np.degrees(np.arctan(np.hypot(gx, gz)))


def weights(cls: np.ndarray, road_d, road_hw, blur_px: float, sand_bed: bool = False):
    """Two RGBA8 weight maps for the terrain shader. Grass is the implicit remainder.
    A: R=forest floor, G=farmland, B=rock, A=heath/scrub
    B: R=meadow/wetland, G=gravel/urban/verge, B=park (mown), A=mud/water bed
    sand_bed (worlds with the sea, 10 Dec 2026: "Add sandy beach and pier"): beaches / sand go in with the water bed
    (B.A), which the game paints as sand near the sea's level (terrain.gdshader `sea_level`) and as mud elsewhere;
    without the sea they stay with the gravel as before.
    """
    def m(*cs):
        return np.isin(cls, cs).astype(np.float32)

    chans = [
        m(FOREST_BROAD, FOREST_CONIFER, FOREST_MIXED),
        m(FARMLAND),
        m(ROCK),
        m(HEATH) + 0.7 * m(SCRUB),
        m(MEADOW) + 0.6 * m(WETLAND),
        0.6 * m(URBAN) + (0.0 if sand_bed else m(SAND)),
        m(PARK) + 0.4 * m(URBAN),
        m(WATER) + 0.4 * m(WETLAND) + (m(SAND) if sand_bed else 0.0),
    ]
    if road_d is not None:
        # Grass verges (UK): a band of longer grass along every road, except paved town frontage.
        dd = np.nan_to_num(road_d, nan=1e9, posinf=1e9)
        verge = smoothstep(road_hw + 3.0, road_hw + 1.0, dd) * (1.0 - m(URBAN))
        chans[4] = np.maximum(chans[4], 0.75 * verge)
        for k in (0, 1, 2, 3, 5, 7):
            chans[k] *= 1 - verge
    chans = [gaussian_filter(c, blur_px, mode="nearest") if blur_px > 0 else c for c in chans]
    total = np.maximum(1.0, sum(chans))
    a = np.stack([c / total for c in chans[:4]], -1)
    b = np.stack([c / total for c in chans[4:]], -1)
    return (np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8), (np.clip(b, 0, 1) * 255 + 0.5).astype(np.uint8)


def detail_scale_for(cls):
    """How much micro relief each class gets (fields are smooth, moors are lumpy)."""
    lut = np.ones(256, dtype=np.float32)
    lut[FARMLAND] = 0.35
    lut[PARK] = 0.2
    lut[URBAN] = 0.15
    lut[MEADOW] = 0.7
    lut[HEATH] = 1.3
    lut[ROCK] = 1.6
    lut[WATER] = 0.0
    return lut[cls]
