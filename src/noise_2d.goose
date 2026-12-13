// Pure-Goose deterministic PRNG, periodic seamless 2D noise (Value, FBM, Worley/Voronoi),
// and Seamless PBR Texture Synthesizer (Albedo, Normal, Roughness, Metallic, AO,
// plus Unity MaskMap and Unreal ORM channel packers).
namespace noise_2d;

import std;
import math;
import vec;
import src.img_io;

struct Rng {
    state: u64,
}

fn rng_new(seed: u64) -> Rng {
    var s = seed ^ 0x9E3779B97F4A7C15;
    if s == 0 { s = 0xDEADBEEFCAFEBABE; }
    return Rng { state: s };
}

fn rng_u64(r: Rng&) -> u64 {
    var x = r.state;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    r.state = x;
    return x * 0x2545F4914F6CDD1D;
}

fn rng_f32(r: Rng&) -> f32 {
    return ((rng_u64(r) >> 40) as f32) / 16777216.0;
}

fn rng_range(r: Rng&, lo: f32, hi: f32) -> f32 {
    return lo + rng_f32(r) * (hi - lo);
}

fn hash2d(ix: i32, iy: i32, seed: u32) -> f32 {
    var h: u32 = ((ix as! u32) * 374761393) ^ ((iy as! u32) * 668265263) ^ (seed * 2246822519);
    h = (h ^ (h >> 13)) * 1274126177;
    h = h ^ (h >> 16);
    return ((h & 0xFFFFFF) as f32) / 16777216.0;
}

fn wrap_i(v: i32, period: i32) -> i32 {
    if period <= 0 { return v; }
    var m = v % period;
    if m < 0 { m += period; }
    return m;
}

// Seamless tileable 2D value noise over [0, period)
fn tile_value_noise(u: f32, v: f32, period: i32, seed: u32) -> f32 {
    let px = u * (period as f32);
    let py = v * (period as f32);
    let x0 = floor(px) as! i32;
    let y0 = floor(py) as! i32;
    let fx = px - (x0 as f32);
    let fy = py - (y0 as f32);
    let sx = fx * fx * (3.0 - 2.0 * fx);
    let sy = fy * fy * (3.0 - 2.0 * fy);

    let ix0 = wrap_i(x0, period);
    let iy0 = wrap_i(y0, period);
    let ix1 = wrap_i(x0 + 1, period);
    let iy1 = wrap_i(y0 + 1, period);

    let v00 = hash2d(ix0, iy0, seed);
    let v10 = hash2d(ix1, iy0, seed);
    let v01 = hash2d(ix0, iy1, seed);
    let v11 = hash2d(ix1, iy1, seed);

    let top = v00 + (v10 - v00) * sx;
    let bot = v01 + (v11 - v01) * sx;
    return top + (bot - top) * sy;
}

// Tileable Fractal Brownian Motion (FBM)
fn tile_fbm(u: f32, v: f32, base_period: i32, octaves: i32, seed: u32) -> f32 {
    var sum: f32 = 0.0;
    var amp: f32 = 0.5;
    var norm: f32 = 0.0;
    var per = max(2, base_period);
    for o in octaves {
        sum += tile_value_noise(u, v, per, seed + (o as! u32) * 1013) * amp;
        norm += amp;
        amp *= 0.5;
        per *= 2;
    }
    return sum / max(0.0001 as f32, norm);
}

// Seamless tileable Worley/Voronoi cellular distance (great for cobblestone, scales, rock)
fn tile_worley(u: f32, v: f32, cells: i32, seed: u32) -> f32, f32 {
    let px = u * (cells as f32);
    let py = v * (cells as f32);
    let cx = floor(px) as! i32;
    let cy = floor(py) as! i32;
    var f1: f32 = 999.0;
    var f2: f32 = 999.0;
    for dy: i32 in -1..2 {
        for dx: i32 in -1..2 {
            let nx = wrap_i(cx + dx, cells);
            let ny = wrap_i(cy + dy, cells);
            let ox = hash2d(nx, ny, seed + 17);
            let oy = hash2d(nx, ny, seed + 79);
            let rx = ((cx + dx) as f32 + ox) - px;
            let ry = ((cy + dy) as f32 + oy) - py;
            let d = sqrt(rx * rx + ry * ry);
            if d < f1 {
                f2 = f1;
                f1 = d;
            } else if d < f2 {
                f2 = d;
            }
        }
    }
    return min(1.0 as f32, f1), min(1.0 as f32, f2 - f1);
}

// Material kinds for seamless PBR synthesis
let MAT_STONE: i32 = 0;
let MAT_WOOD: i32 = 1;
let MAT_BRICK: i32 = 2;
let MAT_METAL: i32 = 3;
let MAT_GRASS: i32 = 4;
let MAT_CRYSTAL: i32 = 5;
let MAT_SCIFI: i32 = 6;
let MAT_SAND: i32 = 7;

struct PbrParams {
    mat_kind: i32,
    size: i32,
    seed: u32,
    base_color: u8[3],
    accent_color: u8[3],
    roughness_base: f32,
    metallic_base: f32,
    bump_strength: f32,
}

// Generate seamless heightfield + Albedo, Roughness, Metallic, AO, and Tangent-Space Normal maps.
fn generate_pbr_maps(
    p: PbrParams,
    albedo: img_io::Image&,
    normal_map: img_io::Image&,
    roughness_map: img_io::Image&,
    metallic_map: img_io::Image&,
    ao_map: img_io::Image&
) {
    let n = p.size;
    var heights: f32[>..] = [];
    for i in (n as i64) * (n as i64) { heights.push(0.5); }

    for y in n {
        let v = (y as f32) / (n as f32);
        for x in n {
            let u = (x as f32) / (n as f32);
            var h: f32 = 0.5;
            var mix_t: f32 = 0.0;
            var rough = p.roughness_base;
            var metal = p.metallic_base;

            if p.mat_kind == MAT_STONE {
                let f1, edge = tile_worley(u, v, 6, p.seed);
                let grain = tile_fbm(u, v, 8, 4, p.seed + 55);
                let crack = smoothstep(0.02 as f32, 0.14 as f32, edge);
                h = clamp(crack * (0.55 + 0.45 * grain) - 0.15 * f1, 0.0 as f32, 1.0 as f32);
                mix_t = clamp(1.0 - crack + 0.35 * grain, 0.0 as f32, 1.0 as f32);
                rough = clamp(p.roughness_base + (1.0 - crack) * 0.25 + (grain - 0.5) * 0.15, 0.25 as f32, 0.98 as f32);
            } else if p.mat_kind == MAT_WOOD {
                let warp = tile_fbm(u, v, 4, 3, p.seed + 19) * 0.14;
                let rings = sin((u * 12.0 + warp * 8.0) * 6.2831853) * 0.5 + 0.5;
                let fibers = tile_fbm(u * 1.0, v * 4.0, 8, 3, p.seed + 91);
                // Plank seams
                let plank_x = fract(u * 4.0);
                let seam = smoothstep(0.0 as f32, 0.03 as f32, plank_x) * smoothstep(0.0 as f32, 0.03 as f32, 1.0 - plank_x);
                h = clamp((0.35 * rings + 0.65 * fibers) * seam, 0.0 as f32, 1.0 as f32);
                mix_t = clamp(rings * 0.65 + (1.0 - seam) * 0.6, 0.0 as f32, 1.0 as f32);
                rough = clamp(p.roughness_base + (1.0 - rings) * 0.2, 0.3 as f32, 0.95 as f32);
            } else if p.mat_kind == MAT_BRICK {
                let rows = 8.0 as f32;
                let cols = 4.0 as f32;
                let row_i = floor(v * rows) as! i32;
                let u_off = if (row_i % 2) == 0 { 0.0 as f32 } else { 0.5 as f32 };
                let bu = fract(u * cols + u_off);
                let bv = fract(v * rows);
                let mx = smoothstep(0.0 as f32, 0.05 as f32, bu) * smoothstep(0.0 as f32, 0.05 as f32, 1.0 - bu);
                let my = smoothstep(0.0 as f32, 0.08 as f32, bv) * smoothstep(0.0 as f32, 0.08 as f32, 1.0 - bv);
                let brick_mask = mx * my;
                let grain = tile_fbm(u, v, 8, 4, p.seed + 31);
                let col_var = hash2d(floor(u * cols + u_off) as! i32, row_i, p.seed + 7);
                h = clamp(brick_mask * (0.65 + 0.35 * grain), 0.0 as f32, 1.0 as f32);
                mix_t = clamp((1.0 - brick_mask) * 0.9 + col_var * 0.25, 0.0 as f32, 1.0 as f32);
                rough = clamp(0.65 + (1.0 - brick_mask) * 0.3 + (grain - 0.5) * 0.15, 0.4 as f32, 0.98 as f32);
            } else if p.mat_kind == MAT_METAL {
                let brush = tile_fbm(u, v, 16, 4, p.seed + 41);
                let streak = tile_value_noise(u, v * 0.25, 32, p.seed + 83);
                let scratch = smoothstep(0.75 as f32, 0.92 as f32, streak);
                h = clamp(0.45 + 0.25 * brush + 0.25 * scratch, 0.0 as f32, 1.0 as f32);
                mix_t = clamp(scratch * 0.7 + brush * 0.3, 0.0 as f32, 1.0 as f32);
                rough = clamp(p.roughness_base + brush * 0.22 - scratch * 0.12, 0.08 as f32, 0.85 as f32);
                metal = clamp(max(0.75 as f32, p.metallic_base) - (1.0 - brush) * 0.08, 0.0 as f32, 1.0 as f32);
            } else if p.mat_kind == MAT_GRASS {
                let turf = tile_fbm(u, v, 12, 5, p.seed + 11);
                let blades = tile_value_noise(u, v, 32, p.seed + 29);
                h = clamp(0.35 + 0.45 * turf + 0.2 * blades, 0.0 as f32, 1.0 as f32);
                mix_t = clamp(turf * 0.65 + blades * 0.35, 0.0 as f32, 1.0 as f32);
                rough = clamp(0.75 + (1.0 - blades) * 0.2, 0.55 as f32, 0.98 as f32);
                metal = 0.0;
            } else if p.mat_kind == MAT_CRYSTAL {
                let f1, edge = tile_worley(u, v, 5, p.seed + 71);
                let facet = clamp(1.0 - f1 * 1.15, 0.0 as f32, 1.0 as f32);
                let shine = smoothstep(0.05 as f32, 0.25 as f32, edge);
                h = clamp(0.2 + 0.8 * facet * shine, 0.0 as f32, 1.0 as f32);
                mix_t = clamp(1.0 - facet, 0.0 as f32, 1.0 as f32);
                rough = clamp(0.08 + (1.0 - shine) * 0.25, 0.05 as f32, 0.5 as f32);
                metal = 0.35;
            } else if p.mat_kind == MAT_SCIFI {
                let gx = fract(u * 4.0);
                let gy = fract(v * 4.0);
                let px = smoothstep(0.0 as f32, 0.04 as f32, gx) * smoothstep(0.0 as f32, 0.04 as f32, 1.0 - gx);
                let py = smoothstep(0.0 as f32, 0.04 as f32, gy) * smoothstep(0.0 as f32, 0.04 as f32, 1.0 - gy);
                let panel = px * py;
                let detail = tile_fbm(u, v, 16, 3, p.seed + 61);
                h = clamp(0.25 + 0.65 * panel + 0.1 * detail, 0.0 as f32, 1.0 as f32);
                mix_t = clamp(1.0 - panel, 0.0 as f32, 1.0 as f32);
                rough = clamp(0.25 + (1.0 - panel) * 0.55, 0.15 as f32, 0.9 as f32);
                metal = clamp(0.8 * panel + 0.2, 0.0 as f32, 1.0 as f32);
            } else {
                // Sand / dunes
                let ripples = sin((u * 6.0 + tile_fbm(u, v, 4, 3, p.seed) * 1.6) * 6.2831853) * 0.5 + 0.5;
                let fine = tile_fbm(u, v, 24, 3, p.seed + 97);
                h = clamp(0.25 + 0.55 * ripples + 0.2 * fine, 0.0 as f32, 1.0 as f32);
                mix_t = clamp(ripples * 0.6 + fine * 0.4, 0.0 as f32, 1.0 as f32);
                rough = clamp(0.82 + fine * 0.15, 0.65 as f32, 0.99 as f32);
                metal = 0.0;
            }

            let idx = (y as i64) * (n as i64) + (x as i64);
            heights[idx] = h;

            let cr = img_io::clamp_u8((p.base_color[0] as f32) * (1.0 - mix_t) + (p.accent_color[0] as f32) * mix_t);
            let cg = img_io::clamp_u8((p.base_color[1] as f32) * (1.0 - mix_t) + (p.accent_color[1] as f32) * mix_t);
            let cb = img_io::clamp_u8((p.base_color[2] as f32) * (1.0 - mix_t) + (p.accent_color[2] as f32) * mix_t);
            img_io::set_px(albedo, x, y, cr, cg, cb, 255);

            let rv = img_io::clamp_u8(rough * 255.0);
            img_io::set_px(roughness_map, x, y, rv, rv, rv, 255);

            let mv = img_io::clamp_u8(metal * 255.0);
            img_io::set_px(metallic_map, x, y, mv, mv, mv, 255);

            let aov = img_io::clamp_u8(clamp(0.35 + 0.65 * h, 0.0 as f32, 1.0 as f32) * 255.0);
            img_io::set_px(ao_map, x, y, aov, aov, aov, 255);
        }
    }

    // Sobel tangent-space Normal map from seamless wrapped heightfield
    let strength = max(0.5 as f32, p.bump_strength);
    for y in n {
        let ym = wrap_i(y - 1, n);
        let yp = wrap_i(y + 1, n);
        for x in n {
            let xm = wrap_i(x - 1, n);
            let xp = wrap_i(x + 1, n);

            let tl = heights[(ym as i64) * (n as i64) + (xm as i64)];
            let t  = heights[(ym as i64) * (n as i64) + (x as i64)];
            let tr = heights[(ym as i64) * (n as i64) + (xp as i64)];
            let l  = heights[(y as i64) * (n as i64) + (xm as i64)];
            let r  = heights[(y as i64) * (n as i64) + (xp as i64)];
            let bl = heights[(yp as i64) * (n as i64) + (xm as i64)];
            let b  = heights[(yp as i64) * (n as i64) + (x as i64)];
            let br = heights[(yp as i64) * (n as i64) + (xp as i64)];

            let dx = (tr + 2.0 * r + br) - (tl + 2.0 * l + bl);
            let dy = (bl + 2.0 * b + br) - (tl + 2.0 * t + tr);
            let nv = normalize(float3 { -dx * strength, -dy * strength, 1.0 });

            let nr = img_io::clamp_u8((nv.x * 0.5 + 0.5) * 255.0);
            let ng = img_io::clamp_u8((nv.y * 0.5 + 0.5) * 255.0);
            let nb = img_io::clamp_u8((nv.z * 0.5 + 0.5) * 255.0);
            img_io::set_px(normal_map, x, y, nr, ng, nb, 255);
        }
    }
}

// Pack Unity HDRP/URP MaskMap: R = Metallic, G = AO, B = Detail(0), A = Smoothness (1 - Roughness)
fn pack_unity_maskmap(
    metallic: const img_io::Image&,
    ao: const img_io::Image&,
    roughness: const img_io::Image&
) -> img_io::Image {
    var out = img_io::new_image(metallic.w, metallic.h);
    for y in metallic.h {
        for x in metallic.w {
            let m = img_io::get_px(metallic, x, y)[0];
            let o = img_io::get_px(ao, x, y)[0];
            let r = img_io::get_px(roughness, x, y)[0];
            let smooth = (255 - (r as i32)) as! u8;
            img_io::set_px(out, x, y, m, o, 0, smooth);
        }
    }
    return out;
}

// Pack Unreal Engine / glTF ORM: R = AO, G = Roughness, B = Metallic
fn pack_unreal_orm(
    ao: const img_io::Image&,
    roughness: const img_io::Image&,
    metallic: const img_io::Image&
) -> img_io::Image {
    var out = img_io::new_image(ao.w, ao.h);
    for y in ao.h {
        for x in ao.w {
            let o = img_io::get_px(ao, x, y)[0];
            let r = img_io::get_px(roughness, x, y)[0];
            let m = img_io::get_px(metallic, x, y)[0];
            img_io::set_px(out, x, y, o, r, m, 255);
        }
    }
    return out;
}
