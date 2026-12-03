// WG2: Exact Java 26.3 6D Multi-Noise Climate Sampling & Biome Parameter Selection.
// Matches net.minecraft.world.level.biome.Climate (quantizeCoord, fitness, RTree/nearest search)
// and canonical Minecraft 26.3 biome IDs (67 biomes, 0..66).
//
// Public invariants:
// - Pure deterministic 6D fixed-point climate math (`CLIMATE_QUANTIZATION_FACTOR = 10000.0`); `climate_param_distance`
//   and `climate_fitness` are always non-negative (`>= 0`).
namespace worldgen;

import std;
import world.terrain.biomes;

const CLIMATE_QUANTIZATION_FACTOR: f32 = 10000.0;

struct ClimateParam {
    min: i64 = 0,
    max: i64 = 0,
}

struct ClimateTarget {
    temperature:     i64 = 0,
    humidity:        i64 = 0,
    continentalness: i64 = 0,
    erosion:         i64 = 0,
    depth:           i64 = 0,
    weirdness:       i64 = 0,
}

struct ClimatePoint {
    temperature:     ClimateParam = ClimateParam {},
    humidity:        ClimateParam = ClimateParam {},
    continentalness: ClimateParam = ClimateParam {},
    erosion:         ClimateParam = ClimateParam {},
    depth:           ClimateParam = ClimateParam {},
    weirdness:       ClimateParam = ClimateParam {},
    offset:          i64          = 0,
    biome:           u8           = terrain::BIOME_PLAINS,
}

// Exact Java Climate.quantizeCoord(float): (long)(v * 10000.0F)
fn climate_quantize(v: f32) -> i64 {
    return (v * CLIMATE_QUANTIZATION_FACTOR) as i64;
}

fn climate_unquantize(v: i64) -> f32 {
    return v / CLIMATE_QUANTIZATION_FACTOR;
}

fn climate_param_point(v: f32) -> ClimateParam {
    let q = climate_quantize(v);
    return ClimateParam { min: q, max: q };
}

fn climate_param_span(lo: f32, hi: f32) -> ClimateParam {
    return ClimateParam { min: climate_quantize(lo), max: climate_quantize(hi) };
}

fn climate_target(t: f32, h: f32, c: f32, e: f32, d: f32, w: f32) -> ClimateTarget {
    return ClimateTarget {
        temperature:     climate_quantize(t),
        humidity:        climate_quantize(h),
        continentalness: climate_quantize(c),
        erosion:         climate_quantize(e),
        depth:           climate_quantize(d),
        weirdness:       climate_quantize(w),
    };
}

fn climate_param_distance(p: ClimateParam, v: i64) -> i64 {
    let above = v - p.max;
    let below = p.min - v;
    if above > 0 { return above; }
    if below > 0 { return below; }
    return 0;
}

// Exact Java Climate.ParameterPoint.fitness(TargetPoint): sum of squared 6D distances + offset^2.
fn climate_fitness(pt: ClimatePoint, target: ClimateTarget) -> i64 {
    let dt = climate_param_distance(pt.temperature, target.temperature);
    let dh = climate_param_distance(pt.humidity, target.humidity);
    let dc = climate_param_distance(pt.continentalness, target.continentalness);
    let de = climate_param_distance(pt.erosion, target.erosion);
    let dd = climate_param_distance(pt.depth, target.depth);
    let dw = climate_param_distance(pt.weirdness, target.weirdness);
    let doff = pt.offset;
    return dt * dt + dh * dh + dc * dc + de * de + dd * dd + dw * dw + doff * doff;
}

// Official Java 26.3 Nether 5-biome multi-noise parameter points
// (net.minecraft.world.level.biome.MultiNoiseBiomeSourceParameterList.Preset.NETHER).
fn nether_biome_points() -> ClimatePoint[5] {
    return [
        ClimatePoint {
            temperature:     climate_param_point(0.0),
            humidity:        climate_param_point(0.0),
            continentalness: climate_param_point(0.0),
            erosion:         climate_param_point(0.0),
            depth:           climate_param_point(0.0),
            weirdness:       climate_param_point(0.0),
            offset:          climate_quantize(0.0),
            biome:           terrain::BIOME_NETHER_WASTES,
        },
        ClimatePoint {
            temperature:     climate_param_point(0.0),
            humidity:        climate_param_point(-0.5),
            continentalness: climate_param_point(0.0),
            erosion:         climate_param_point(0.0),
            depth:           climate_param_point(0.0),
            weirdness:       climate_param_point(0.0),
            offset:          climate_quantize(0.0),
            biome:           terrain::BIOME_SOUL_SAND_VALLEY,
        },
        ClimatePoint {
            temperature:     climate_param_point(0.4),
            humidity:        climate_param_point(0.0),
            continentalness: climate_param_point(0.0),
            erosion:         climate_param_point(0.0),
            depth:           climate_param_point(0.0),
            weirdness:       climate_param_point(0.0),
            offset:          climate_quantize(0.0),
            biome:           terrain::BIOME_CRIMSON_FOREST,
        },
        ClimatePoint {
            temperature:     climate_param_point(0.0),
            humidity:        climate_param_point(0.5),
            continentalness: climate_param_point(0.0),
            erosion:         climate_param_point(0.0),
            depth:           climate_param_point(0.0),
            weirdness:       climate_param_point(0.0),
            offset:          climate_quantize(0.375),
            biome:           terrain::BIOME_WARPED_FOREST,
        },
        ClimatePoint {
            temperature:     climate_param_point(-0.5),
            humidity:        climate_param_point(0.0),
            continentalness: climate_param_point(0.0),
            erosion:         climate_param_point(0.0),
            depth:           climate_param_point(0.0),
            weirdness:       climate_param_point(0.0),
            offset:          climate_quantize(0.175),
            biome:           terrain::BIOME_BASALT_DELTAS,
        },
    ];
}

fn select_nether_biome_climate(target: ClimateTarget) -> u8 {
    let pts = nether_biome_points();
    var best_idx: i32 = 0;
    var best_fit: i64 = climate_fitness(pts[0], target);
    for i in 1..5 {
        let f = climate_fitness(pts[i], target);
        if f < best_fit {
            best_fit = f;
            best_idx = i as i32;
        }
    }
    return pts[best_idx].biome;
}

// Nearest-neighbor 6D climate search over any caller-supplied biome table.
fn select_biome_nearest(pts: const ClimatePoint[:], target: ClimateTarget, fallback: u8) -> u8 {
    if pts.len == 0 { return fallback; }
    var best_biome: u8  = pts[0].biome;
    var best_fit:   i64 = climate_fitness(pts[0], target);
    for i in 1..pts.len {
        let f = climate_fitness(pts[i], target);
        if f < best_fit {
            best_fit = f;
            best_biome = pts[i].biome;
        }
    }
    return best_biome;
}

fn is_valid_263_biome(biome_id: u8) -> bool {
    return biome_id < terrain::BIOME_COUNT;
}

// Exact Java 26.3 LinearCongruentialGenerator.next(seed, salt) & BiomeManager 3D Voronoi zoom.
fn biome_lcg_next(seed: i64, salt: i64) -> i64 {
    let s = (seed as! u64) * ((seed as! u64) * 6364136223846793005 + 1442695040888963407) + (salt as! u64);
    return s as! i64;
}

fn biome_zoom_fiddle(seed: i64) -> f64 {
    let shifted = seed >> 24;
    var rem = shifted % 1024;
    if rem < 0 { rem += 1024; }
    return (rem / 1024.0 - 0.5) * 0.9;
}

fn biome_zoom_fiddled_dist(biome_seed: i64, qx: i32, qy: i32, qz: i32, fx: f64, fy: f64, fz: f64) -> f64 {
    var s = biome_lcg_next(biome_seed, qx);
    s = biome_lcg_next(s, qy);
    s = biome_lcg_next(s, qz);
    s = biome_lcg_next(s, qx);
    s = biome_lcg_next(s, qy);
    s = biome_lcg_next(s, qz);
    let dx = fx + biome_zoom_fiddle(s);
    s = biome_lcg_next(s, biome_seed);
    let dy = fy + biome_zoom_fiddle(s);
    s = biome_lcg_next(s, biome_seed);
    let dz = fz + biome_zoom_fiddle(s);
    return dx * dx + dy * dy + dz * dz;
}

struct QuartPos {
    qx: i32 = 0,
    qy: i32 = 0,
    qz: i32 = 0,
}

// Exact Java 26.3 BiomeManager.getBiome quart-cell selector (Voronoi 3D zoom from block coords).
fn biome_zoom_quart_coord(biome_seed: i64, bx: i32, by: i32, bz: i32) -> QuartPos {
    let sx = bx - 2;
    let sy = by - 2;
    let sz = bz - 2;
    let qx0 = sx >> 2;
    let qy0 = sy >> 2;
    let qz0 = sz >> 2;
    let fx = ((sx & 3) as f64) / 4.0;
    let fy = ((sy & 3) as f64) / 4.0;
    let fz = ((sz & 3) as f64) / 4.0;
    var best_mask: i32 = 0;
    var best_dist: f64 = 1.0e30;
    for mask in 8 {
        let m = mask as i32;
        let ox = (m & 4) >> 2;
        let oy = (m & 2) >> 1;
        let oz = m & 1;
        let d = biome_zoom_fiddled_dist(
            biome_seed,
            qx0 + ox,
            qy0 + oy,
            qz0 + oz,
            fx - ox,
            fy - oy,
            fz - oz,
        );
        if d < best_dist {
            best_dist = d;
            best_mask = m;
        }
    }
    return QuartPos {
        qx: qx0 + ((best_mask & 4) >> 2),
        qy: qy0 + ((best_mask & 2) >> 1),
        qz: qz0 + (best_mask & 1),
    };
}
