// Pure-Goose Signed Distance Field (SDF) Smooth-Boolean Engine + Dual Surface Nets Extractor.
// Produces clean, watertight, smooth-shaded organic & hybrid 3D meshes with zero heap allocation.
namespace sdf;

import std;
import math;
import vec;
import src.mesh;

// SDF primitive types
let PRIM_SPHERE: i32 = 0;
let PRIM_BOX: i32 = 1;
let PRIM_CAPSULE: i32 = 2;
let PRIM_TORUS: i32 = 3;

// Boolean combination operators
let OP_UNION: i32 = 0;
let OP_SUBTRACT: i32 = 1;
let OP_INTERSECT: i32 = 2;

struct SdfNode {
    prim: i32,
    op: i32,
    pos: float3,
    size: float3, // sphere: x=r; box: half-extents; capsule: x=r, y=half_h; torus: x=R, y=r
    smooth_k: f32,
    color: u8[3],
}

fn sd_sphere(p: float3, r: f32) -> f32 {
    return length(p) - r;
}

fn sd_box(p: float3, b: float3) -> f32 {
    let q = float3 { abs(p.x) - b.x, abs(p.y) - b.y, abs(p.z) - b.z };
    let out_d = length(float3 { max(q.x, 0.0), max(q.y, 0.0), max(q.z, 0.0) });
    let in_d = min(max(q.x, max(q.y, q.z)), 0.0);
    return out_d + in_d;
}

fn sd_capsule_y(p: float3, r: f32, half_h: f32) -> f32 {
    let py = p.y - clamp(p.y, -half_h, half_h);
    return length(float3 { p.x, py, p.z }) - r;
}

fn sd_torus(p: float3, major_r: f32, minor_r: f32) -> f32 {
    let q = float2 { length(float2 { p.x, p.z }) - major_r, p.y };
    return length(q) - minor_r;
}

// Polynomial smooth minimum (returns blended distance and color mix factor h in [0,1])
fn smin(a: f32, b: f32, k: f32) -> f32, f32 {
    if k <= 0.0001 {
        if a < b { return a, 0.0; }
        return b, 1.0;
    }
    let h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    let d = b * (1.0 - h) + a * h - k * h * (1.0 - h);
    return d, 1.0 - h;
}

fn eval_node(n: SdfNode, p: float3) -> f32 {
    let lp = p - n.pos;
    if n.prim == PRIM_SPHERE { return sd_sphere(lp, n.size.x); }
    if n.prim == PRIM_BOX { return sd_box(lp, n.size * 0.5); }
    if n.prim == PRIM_CAPSULE { return sd_capsule_y(lp, n.size.x, n.size.y * 0.5); }
    return sd_torus(lp, n.size.x, n.size.y);
}

fn eval_scene(nodes: const SdfNode[:], p: float3) -> f32, u8[3] {
    if nodes.len == 0 {
        return 100.0, [200, 200, 200];
    }
    var d = eval_node(nodes[0], p);
    var cr: f32 = nodes[0].color[0];
    var cg: f32 = nodes[0].color[1];
    var cb: f32 = nodes[0].color[2];

    for i in 1..nodes.len {
        let n = nodes[i];
        let nd = eval_node(n, p);
        if n.op == OP_UNION {
            let sd, t = smin(d, nd, n.smooth_k);
            d = sd;
            cr = cr * (1.0 - t) + (n.color[0] as f32) * t;
            cg = cg * (1.0 - t) + (n.color[1] as f32) * t;
            cb = cb * (1.0 - t) + (n.color[2] as f32) * t;
        } else if n.op == OP_SUBTRACT {
            let sd, _t = smin(-d, nd, n.smooth_k);
            d = -sd;
        } else {
            // Intersect
            let sd, t = smin(-d, -nd, n.smooth_k);
            d = -sd;
            cr = cr * (1.0 - t) + (n.color[0] as f32) * t;
            cg = cg * (1.0 - t) + (n.color[1] as f32) * t;
            cb = cb * (1.0 - t) + (n.color[2] as f32) * t;
        }
    }
    return d, [
        clamp(cr, 0.0, 255.0) as! u8,
        clamp(cg, 0.0, 255.0) as! u8,
        clamp(cb, 0.0, 255.0) as! u8,
    ];
}

fn eval_normal(nodes: const SdfNode[:], p: float3, eps: f32) -> float3 {
    let dx1, _c1 = eval_scene(nodes, p + float3 { eps, 0.0, 0.0 });
    let dx0, _c2 = eval_scene(nodes, p - float3 { eps, 0.0, 0.0 });
    let dy1, _c3 = eval_scene(nodes, p + float3 { 0.0, eps, 0.0 });
    let dy0, _c4 = eval_scene(nodes, p - float3 { 0.0, eps, 0.0 });
    let dz1, _c5 = eval_scene(nodes, p + float3 { 0.0, 0.0, eps });
    let dz0, _c6 = eval_scene(nodes, p - float3 { 0.0, 0.0, eps });
    return mesh::safe_norm(float3 { dx1 - dx0, dy1 - dy0, dz1 - dz0 });
}

// Compute tight bounding box for an SDF node list with margin
fn scene_bounds(nodes: const SdfNode[:]) -> float3, float3 {
    if nodes.len == 0 {
        return float3 { -1.0, -1.0, -1.0 }, float3 { 1.0, 1.0, 1.0 };
    }
    var lo = float3 { 1e6, 1e6, 1e6 };
    var hi = float3 { -1e6, -1e6, -1e6 };
    for n in nodes {
        let r = max(n.size.x, max(n.size.y, n.size.z)) + n.smooth_k + 0.18;
        lo = float3 { min(lo.x, n.pos.x - r), min(lo.y, n.pos.y - r), min(lo.z, n.pos.z - r) };
        hi = float3 { max(hi.x, n.pos.x + r), max(hi.y, n.pos.y + r), max(hi.z, n.pos.z + r) };
    }
    return lo, hi;
}

// Pure-Goose Dual Surface Nets Isosurface Mesher!
// Extracts a clean, watertight triangle mesh from any continuous SDF field.
fn extract_surface_nets(
    nodes: const SdfNode[:],
    res_in: i32,
    verts: mesh::Vert[>..]&,
    indices: u32[>..]&
) {
    if nodes.len == 0 { return; }
    let n = clamp(res_in, 12, 48);
    let lo, hi = scene_bounds(nodes);
    let step = (hi - lo) / (n as f32);
    let gp = n + 1; // grid points per axis

    // Sample scalar field at all grid corners
    var field: f32[>..] = [];
    for z: i32 in gp {
        let pz = lo.z + (z as f32) * step.z;
        for y: i32 in gp {
            let py = lo.y + (y as f32) * step.y;
            for x: i32 in gp {
                let px = lo.x + (x as f32) * step.x;
                let d, _c = eval_scene(nodes, float3 { px, py, pz });
                field.push(d);
            }
        }
    }

    // Map each active cell (x,y,z) in [0..n-1]^3 to a vertex index (-1 if inactive)
    let cell_count = (n as i64) * (n as i64) * (n as i64);
    var cell_vid: i32[>..] = [];
    for i in cell_count { cell_vid.push(-1); }

    let e0: i32[12] = [0, 1, 2, 3, 4, 5, 6, 7, 0, 1, 2, 3];
    let e1: i32[12] = [1, 3, 0, 2, 5, 7, 4, 6, 4, 5, 6, 7];
    let cx_o: i32[8] = [0, 1, 0, 1, 0, 1, 0, 1];
    let cy_o: i32[8] = [0, 0, 1, 1, 0, 0, 1, 1];
    let cz_o: i32[8] = [0, 0, 0, 0, 1, 1, 1, 1];

    let eps = max(0.002, min(step.x, min(step.y, step.z)) * 0.45);

    for z: i32 in n {
        for y: i32 in n {
            for x: i32 in n {
                var vals: f32[8] = [0.0; 8];
                var mask: i32 = 0;
                for c in 8 {
                    let gx = x + cx_o[c];
                    let gy = y + cy_o[c];
                    let gz = z + cz_o[c];
                    let fi = ((gz * gp + gy) * gp + gx) as i64;
                    vals[c] = field[fi];
                    if vals[c] < 0.0 { mask |= (1 << c); }
                }
                if mask == 0 || mask == 255 { continue; }

                // Average zero-crossing points along the 12 cube edges
                var acc = float3_0;
                var cross_cnt = 0;
                for e in 12 {
                    let a = e0[e];
                    let b = e1[e];
                    let va = vals[a];
                    let vb = vals[b];
                    if (va < 0.0) != (vb < 0.0) {
                        let t = clamp(va / (va - vb), 0.0, 1.0);
                        let px = (x + cx_o[a]) as f32 + ((cx_o[b] - cx_o[a]) as f32) * t;
                        let py = (y + cy_o[a]) as f32 + ((cy_o[b] - cy_o[a]) as f32) * t;
                        let pz = (z + cz_o[a]) as f32 + ((cz_o[b] - cz_o[a]) as f32) * t;
                        acc = acc + float3 { lo.x + px * step.x, lo.y + py * step.y, lo.z + pz * step.z };
                        cross_cnt++;
                    }
                }
                if cross_cnt == 0 { continue; }
                let vp = acc / (cross_cnt as f32);
                let _d, col = eval_scene(nodes, vp);
                let norm = eval_normal(nodes, vp, eps);
                let vid = verts.len as! i32;
                verts.push(mesh::Vert {
                    pos: vp,
                    normal: norm,
                    uv: float2 { (x as f32) / (n as f32), (y as f32) / (n as f32) },
                    color: [col[0], col[1], col[2], 255],
                });
                let ci = ((z * n + y) * n + x) as i64;
                cell_vid[ci] = vid;
            }
        }
    }

    // Emit dual quads across every interior sign-changing grid edge
    for z: i32 in 1..n {
        for y: i32 in 1..n {
            for x: i32 in 1..n {
                let v0 = field[((z * gp + y) * gp + x) as i64];

                // Edge along +X -> dual quad in YZ cells around (x, y-1..y, z-1..z)
                let vx = field[((z * gp + y) * gp + (x + 1)) as i64];
                if (v0 < 0.0) != (vx < 0.0) {
                    let c0 = cell_vid[((z - 1) * n + (y - 1)) * n + x];
                    let c1 = cell_vid[((z - 1) * n + y) * n + x];
                    let c2 = cell_vid[(z * n + y) * n + x];
                    let c3 = cell_vid[(z * n + (y - 1)) * n + x];
                    if c0 >= 0 && c1 >= 0 && c2 >= 0 && c3 >= 0 {
                        if v0 < 0.0 {
                            mesh::push_quad(indices, c0 as! u32, c1 as! u32, c2 as! u32, c3 as! u32);
                        } else {
                            mesh::push_quad(indices, c0 as! u32, c3 as! u32, c2 as! u32, c1 as! u32);
                        }
                    }
                }

                // Edge along +Y -> dual quad in XZ cells
                let vy = field[((z * gp + (y + 1)) * gp + x) as i64];
                if (v0 < 0.0) != (vy < 0.0) {
                    let c0 = cell_vid[((z - 1) * n + y) * n + (x - 1)];
                    let c1 = cell_vid[(z * n + y) * n + (x - 1)];
                    let c2 = cell_vid[(z * n + y) * n + x];
                    let c3 = cell_vid[((z - 1) * n + y) * n + x];
                    if c0 >= 0 && c1 >= 0 && c2 >= 0 && c3 >= 0 {
                        if v0 < 0.0 {
                            mesh::push_quad(indices, c0 as! u32, c1 as! u32, c2 as! u32, c3 as! u32);
                        } else {
                            mesh::push_quad(indices, c0 as! u32, c3 as! u32, c2 as! u32, c1 as! u32);
                        }
                    }
                }

                // Edge along +Z -> dual quad in XY cells
                let vz = field[(((z + 1) * gp + y) * gp + x) as i64];
                if (v0 < 0.0) != (vz < 0.0) {
                    let c0 = cell_vid[(z * n + (y - 1)) * n + (x - 1)];
                    let c1 = cell_vid[(z * n + (y - 1)) * n + x];
                    let c2 = cell_vid[(z * n + y) * n + x];
                    let c3 = cell_vid[(z * n + y) * n + (x - 1)];
                    if c0 >= 0 && c1 >= 0 && c2 >= 0 && c3 >= 0 {
                        if v0 < 0.0 {
                            mesh::push_quad(indices, c0 as! u32, c1 as! u32, c2 as! u32, c3 as! u32);
                        } else {
                            mesh::push_quad(indices, c0 as! u32, c3 as! u32, c2 as! u32, c1 as! u32);
                        }
                    }
                }
            }
        }
    }
}
