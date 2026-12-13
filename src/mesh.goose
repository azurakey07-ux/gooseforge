// Pure-Goose 3D Mesh Engine:
// - GPU-ready packed Vertex struct (pos, normal, uv, color)
// - Analytic Hard-Surface Primitives (Box, Beveled Box, Cylinder/Cone, Sphere, Torus,
//   Sharp Weapon Blade, Lathe/Revolve)
// - Transforms (Translate, Scale, Rotate XYZ, Mirror X, Radial Array)
// - Mesh Cleanup, Normals, Box/Triplanar UV Projection, Pivot Grounding (Y=0)
// - Quadric-Weighted Spatial Decimation & Auto-LOD (LOD0 / LOD1 / LOD2)
namespace mesh;

import std;
import math;
import vec;

struct Vert {
    pos: float3,
    normal: float3,
    uv: float2,
    color: u8[4],
}

fn push_tri(indices: u32[>..]&, a: u32, b: u32, c: u32) {
    indices.push(a);
    indices.push(b);
    indices.push(c);
}

fn push_quad(indices: u32[>..]&, a: u32, b: u32, c: u32, d: u32) {
    indices.push(a); indices.push(b); indices.push(c);
    indices.push(a); indices.push(c); indices.push(d);
}

fn safe_norm(v: float3) -> float3 {
    let l2 = dot(v, v);
    if l2 < 1e-12 { return float3 { 0.0, 1.0, 0.0 }; }
    return v / sqrt(l2);
}

// --- Analytic Hard-Surface Primitives ---

fn add_box(verts: Vert[>..]&, indices: u32[>..]&, center: float3, size: float3, col: u8[3]) {
    let hx = size.x * 0.5;
    let hy = size.y * 0.5;
    let hz = size.z * 0.5;
    let rgba: u8[4] = [col[0], col[1], col[2], 255];

    let normals: float3[6] = [
        float3 {  0.0,  0.0,  1.0 },
        float3 {  0.0,  0.0, -1.0 },
        float3 {  1.0,  0.0,  0.0 },
        float3 { -1.0,  0.0,  0.0 },
        float3 {  0.0,  1.0,  0.0 },
        float3 {  0.0, -1.0,  0.0 },
    ];
    let p: float3[24] = [
        // +Z
        float3 { -hx, -hy,  hz }, float3 {  hx, -hy,  hz }, float3 {  hx,  hy,  hz }, float3 { -hx,  hy,  hz },
        // -Z
        float3 {  hx, -hy, -hz }, float3 { -hx, -hy, -hz }, float3 { -hx,  hy, -hz }, float3 {  hx,  hy, -hz },
        // +X
        float3 {  hx, -hy,  hz }, float3 {  hx, -hy, -hz }, float3 {  hx,  hy, -hz }, float3 {  hx,  hy,  hz },
        // -X
        float3 { -hx, -hy, -hz }, float3 { -hx, -hy,  hz }, float3 { -hx,  hy,  hz }, float3 { -hx,  hy, -hz },
        // +Y
        float3 { -hx,  hy,  hz }, float3 {  hx,  hy,  hz }, float3 {  hx,  hy, -hz }, float3 { -hx,  hy, -hz },
        // -Y
        float3 { -hx, -hy, -hz }, float3 {  hx, -hy, -hz }, float3 {  hx, -hy,  hz }, float3 { -hx, -hy,  hz },
    ];
    let uvs: float2[4] = [
        float2 { 0.0, 0.0 }, float2 { 1.0, 0.0 }, float2 { 1.0, 1.0 }, float2 { 0.0, 1.0 },
    ];

    for f in 6 {
        let base = verts.len as! u32;
        for c in 4 {
            verts.push(Vert {
                pos: center + p[f * 4 + c],
                normal: normals[f],
                uv: uvs[c],
                color: rgba,
            });
        }
        push_quad(indices, base, base + 1, base + 2, base + 3);
    }
}

// Beveled hard-surface box built via 3-slab chamfered extrusion (crisp edges for weapons/UI/props)
fn add_beveled_box(verts: Vert[>..]&, indices: u32[>..]&, center: float3, size: float3, bevel_in: f32, col: u8[3]) {
    let b = clamp(bevel_in, 0.0, min(size.x, min(size.y, size.z)) * 0.35);
    if b <= 0.0005 {
        add_box(verts, indices, center, size, col);
        return;
    }
    let hx = size.x * 0.5;
    let hy = size.y * 0.5;
    let hz = size.z * 0.5;
    let ix = hx - b;
    let iy = hy - b;
    let iz = hz - b;
    let rgba: u8[4] = [col[0], col[1], col[2], 255];

    // 4 horizontal rings along Y: -hy (inset), -iy (full chamfered oct), +iy (full), +hy (inset)
    let ys: f32[4] = [-hy, -iy, iy, hy];
    let rs: f32[4] = [0.0, 1.0, 1.0, 0.0];
    let ring_base = verts.len as! u32;

    for r in 4 {
        let y = ys[r];
        let ox = if rs[r] > 0.5 { hx } else { ix };
        let oz = if rs[r] > 0.5 { hz } else { iz };
        let cx = ix;
        let cz = iz;
        // 8-point chamfered octagon CCW in XZ (looking from +Y)
        let pts: float2[8] = [
            float2 {  cx,  oz }, float2 {  ox,  cz },
            float2 {  ox, -cz }, float2 {  cx, -oz },
            float2 { -cx, -oz }, float2 { -ox, -cz },
            float2 { -ox,  cz }, float2 { -cx,  oz },
        ];
        for k in 8 {
            let pos = center + float3 { pts[k].x, y, pts[k].y };
            let n = safe_norm(float3 { pts[k].x, y, pts[k].y });
            verts.push(Vert {
                pos: pos,
                normal: n,
                uv: float2 { (k as f32) / 8.0, (r as f32) / 3.0 },
                color: rgba,
            });
        }
    }

    for r in 3 {
        let r0 = ring_base + (r as! u32) * 8;
        let r1 = r0 + 8;
        for k: u32 in 8 {
            let kn = (k + 1) % 8;
            push_quad(indices, r0 + k, r0 + kn, r1 + kn, r1 + k);
        }
    }

    // Bottom & Top caps
    let bot_c = verts.len as! u32;
    verts.push(Vert { pos: center + float3 { 0.0, -hy, 0.0 }, normal: float3 { 0.0, -1.0, 0.0 }, uv: float2 { 0.5, 0.5 }, color: rgba });
    let top_c = verts.len as! u32;
    verts.push(Vert { pos: center + float3 { 0.0,  hy, 0.0 }, normal: float3 { 0.0,  1.0, 0.0 }, uv: float2 { 0.5, 0.5 }, color: rgba });
    let top_ring = ring_base + 24;
    for k: u32 in 8 {
        let kn = (k + 1) % 8;
        push_tri(indices, bot_c, ring_base + kn, ring_base + k);
        push_tri(indices, top_c, top_ring + k, top_ring + kn);
    }
}

// Cylinder / Frustum / Cone (base at center.y, top at center.y + height)
fn add_cylinder(
    verts: Vert[>..]&, indices: u32[>..]&,
    base_center: float3, r_bot: f32, r_top: f32, height: f32, segs_in: i32, col: u8[3]
) {
    let segs = max(3, segs_in);
    let rgba: u8[4] = [col[0], col[1], col[2], 255];
    let base_idx = verts.len as! u32;

    for i in 0..segs + 1 {
        let u = (i as f32) / (segs as f32);
        let ang = u * 6.2831853;
        let ca = cos(ang);
        let sa = sin(ang);
        let n = safe_norm(float3 { ca, (r_bot - r_top) / max(0.001, height), sa });

        verts.push(Vert {
            pos: base_center + float3 { ca * r_bot, 0.0, sa * r_bot },
            normal: n, uv: float2 { u, 0.0 }, color: rgba,
        });
        verts.push(Vert {
            pos: base_center + float3 { ca * r_top, height, sa * r_top },
            normal: n, uv: float2 { u, 1.0 }, color: rgba,
        });
    }

    for i: u32 in segs as! u32 {
        let a = base_idx + i * 2;
        let b = a + 1;
        let c = a + 2;
        let d = a + 3;
        push_quad(indices, a, c, d, b);
    }

    // Bottom cap
    if r_bot > 0.0005 {
        let bc = verts.len as! u32;
        verts.push(Vert { pos: base_center, normal: float3 { 0.0, -1.0, 0.0 }, uv: float2 { 0.5, 0.5 }, color: rgba });
        for i: u32 in segs as! u32 {
            let a = base_idx + i * 2;
            let c = base_idx + (i + 1) * 2;
            push_tri(indices, bc, c, a);
        }
    }
    // Top cap
    if r_top > 0.0005 {
        let tc = verts.len as! u32;
        verts.push(Vert { pos: base_center + float3 { 0.0, height, 0.0 }, normal: float3 { 0.0, 1.0, 0.0 }, uv: float2 { 0.5, 0.5 }, color: rgba });
        for i: u32 in segs as! u32 {
            let b = base_idx + i * 2 + 1;
            let d = base_idx + (i + 1) * 2 + 1;
            push_tri(indices, tc, b, d);
        }
    }
}

fn add_sphere(verts: Vert[>..]&, indices: u32[>..]&, center: float3, rad: f32, stacks_in: i32, slices_in: i32, col: u8[3]) {
    let stacks = max(4, stacks_in);
    let slices = max(6, slices_in);
    let rgba: u8[4] = [col[0], col[1], col[2], 255];
    let base = verts.len as! u32;

    for st in 0..stacks + 1 {
        let v = (st as f32) / (stacks as f32);
        let phi = v * 3.14159265;
        let sp = sin(phi);
        let cp = cos(phi);
        for sl in 0..slices + 1 {
            let u = (sl as f32) / (slices as f32);
            let theta = u * 6.2831853;
            let n = float3 { sp * cos(theta), cp, sp * sin(theta) };
            verts.push(Vert {
                pos: center + n * rad,
                normal: n,
                uv: float2 { u, 1.0 - v },
                color: rgba,
            });
        }
    }

    let stride = (slices + 1) as! u32;
    for st: u32 in stacks as! u32 {
        for sl: u32 in slices as! u32 {
            let a = base + st * stride + sl;
            let b = a + 1;
            let c = a + stride;
            let d = c + 1;
            push_quad(indices, a, c, d, b);
        }
    }
}

fn add_torus(verts: Vert[>..]&, indices: u32[>..]&, center: float3, major_r: f32, minor_r: f32, segs_in: i32, tube_in: i32, col: u8[3]) {
    let segs = max(6, segs_in);
    let tube = max(4, tube_in);
    let rgba: u8[4] = [col[0], col[1], col[2], 255];
    let base = verts.len as! u32;

    for i in 0..segs + 1 {
        let u = (i as f32) / (segs as f32);
        let a = u * 6.2831853;
        let ca = cos(a);
        let sa = sin(a);
        for j in 0..tube + 1 {
            let v = (j as f32) / (tube as f32);
            let b = v * 6.2831853;
            let cb = cos(b);
            let sb = sin(b);
            let r = major_r + minor_r * cb;
            let pos = center + float3 { r * ca, minor_r * sb, r * sa };
            let n = safe_norm(float3 { cb * ca, sb, cb * sa });
            verts.push(Vert { pos: pos, normal: n, uv: float2 { u, v }, color: rgba });
        }
    }
    let stride = (tube + 1) as! u32;
    for i: u32 in segs as! u32 {
        for j: u32 in tube as! u32 {
            let a = base + i * stride + j;
            let b = a + 1;
            let c = a + stride;
            let d = c + 1;
            push_quad(indices, a, b, d, c);
        }
    }
}

// Sharp diamond-cross-section weapon blade with tapered tip (swords, daggers, spears, crystals)
fn add_blade(
    verts: Vert[>..]&, indices: u32[>..]&,
    base_center: float3, width: f32, height: f32, depth: f32, tip_h: f32, col: u8[3]
) {
    let rgba: u8[4] = [col[0], col[1], col[2], 255];
    let hw = width * 0.5;
    let hd = depth * 0.5;
    let body_h = max(0.05, height - tip_h);
    let top_hw = hw * 0.72;
    let top_hd = hd * 0.75;

    let base = verts.len as! u32;
    // Bottom diamond (0..3)
    verts.push(Vert { pos: base_center + float3 { -hw, 0.0, 0.0 }, normal: float3 { -1.0, 0.0, 0.0 }, uv: float2 { 0.0, 0.0 }, color: rgba });
    verts.push(Vert { pos: base_center + float3 { 0.0, 0.0,  hd }, normal: float3 { 0.0, 0.0, 1.0 },  uv: float2 { 0.5, 0.0 }, color: rgba });
    verts.push(Vert { pos: base_center + float3 {  hw, 0.0, 0.0 }, normal: float3 { 1.0, 0.0, 0.0 },  uv: float2 { 1.0, 0.0 }, color: rgba });
    verts.push(Vert { pos: base_center + float3 { 0.0, 0.0, -hd }, normal: float3 { 0.0, 0.0, -1.0 }, uv: float2 { 0.5, 0.0 }, color: rgba });
    // Shoulder diamond (4..7)
    verts.push(Vert { pos: base_center + float3 { -top_hw, body_h, 0.0 }, normal: float3 { -1.0, 0.0, 0.0 }, uv: float2 { 0.0, 0.75 }, color: rgba });
    verts.push(Vert { pos: base_center + float3 { 0.0, body_h,  top_hd }, normal: float3 { 0.0, 0.0, 1.0 },  uv: float2 { 0.5, 0.75 }, color: rgba });
    verts.push(Vert { pos: base_center + float3 {  top_hw, body_h, 0.0 }, normal: float3 { 1.0, 0.0, 0.0 },  uv: float2 { 1.0, 0.75 }, color: rgba });
    verts.push(Vert { pos: base_center + float3 { 0.0, body_h, -top_hd }, normal: float3 { 0.0, 0.0, -1.0 }, uv: float2 { 0.5, 0.75 }, color: rgba });
    // Tip (8) and bottom center (9)
    verts.push(Vert { pos: base_center + float3 { 0.0, height, 0.0 }, normal: float3 { 0.0, 1.0, 0.0 }, uv: float2 { 0.5, 1.0 }, color: rgba });
    verts.push(Vert { pos: base_center, normal: float3 { 0.0, -1.0, 0.0 }, uv: float2 { 0.5, 0.0 }, color: rgba });

    for k: u32 in 4 {
        let kn = (k + 1) % 4;
        push_quad(indices, base + k, base + kn, base + 4 + kn, base + 4 + k);
        push_tri(indices, base + 4 + k, base + 4 + kn, base + 8);
        push_tri(indices, base + 9, base + kn, base + k);
    }
}

// Lathe / Revolve profile around Y axis (great for potion bottles, pillars, lamps, goblets)
fn add_lathe(
    verts: Vert[>..]&, indices: u32[>..]&,
    base_center: float3, radii: const f32[:], ys: const f32[:], segs_in: i32, col: u8[3]
) {
    if radii.len < 2 || ys.len != radii.len { return; }
    let segs = max(6, segs_in);
    let rgba: u8[4] = [col[0], col[1], col[2], 255];
    let base = verts.len as! u32;
    let rings = radii.len;

    for r in rings {
        let v = (r as f32) / max(1.0, (rings - 1) as f32);
        let rad = radii[r];
        let y = ys[r];
        for s in 0..segs + 1 {
            let u = (s as f32) / (segs as f32);
            let ang = u * 6.2831853;
            let ca = cos(ang);
            let sa = sin(ang);
            verts.push(Vert {
                pos: base_center + float3 { ca * rad, y, sa * rad },
                normal: float3 { ca, 0.0, sa },
                uv: float2 { u, v },
                color: rgba,
            });
        }
    }
    let stride = (segs + 1) as! u32;
    for r: u32 in (rings - 1) as! u32 {
        for s: u32 in segs as! u32 {
            let a = base + r * stride + s;
            let b = a + 1;
            let c = a + stride;
            let d = c + 1;
            push_quad(indices, a, b, d, c);
        }
    }
}

// --- Range Modifiers (Transform, Mirror, Radial Array) ---

fn rotate_pt(p: float3, rx: f32, ry: f32, rz: f32) -> float3 {
    var v = p;
    if rx != 0.0 {
        let c = cos(rx); let s = sin(rx);
        v = float3 { v.x, v.y * c - v.z * s, v.y * s + v.z * c };
    }
    if ry != 0.0 {
        let c = cos(ry); let s = sin(ry);
        v = float3 { v.x * c + v.z * s, v.y, -v.x * s + v.z * c };
    }
    if rz != 0.0 {
        let c = cos(rz); let s = sin(rz);
        v = float3 { v.x * c - v.y * s, v.x * s + v.y * c, v.z };
    }
    return v;
}

fn transform_range(verts: Vert[>..]&, v_start: i64, offset: float3, rot_deg: float3, scale: float3) {
    let rx = radians(rot_deg.x);
    let ry = radians(rot_deg.y);
    let rz = radians(rot_deg.z);
    for i in v_start..verts.len {
        let sp = float3 { verts[i].pos.x * scale.x, verts[i].pos.y * scale.y, verts[i].pos.z * scale.z };
        verts[i].pos = rotate_pt(sp, rx, ry, rz) + offset;
        verts[i].normal = safe_norm(rotate_pt(verts[i].normal, rx, ry, rz));
    }
}

fn mirror_x_range(verts: Vert[>..]&, indices: u32[>..]&, v_start: i64, i_start: i64) {
    let v_end = verts.len;
    let i_end = indices.len;
    let v_shift = (v_end - v_start) as! u32;
    for i in v_start..v_end {
        var v = verts[i];
        v.pos.x = -v.pos.x;
        v.normal.x = -v.normal.x;
        verts.push(v);
    }
    var k = i_start;
    while k + 2 < i_end {
        // Flip triangle winding to preserve outward normals after reflection
        let a = indices[k] + v_shift;
        let b = indices[k + 1] + v_shift;
        let c = indices[k + 2] + v_shift;
        push_tri(indices, a, c, b);
        k += 3;
    }
}

fn radial_array_range(verts: Vert[>..]&, indices: u32[>..]&, v_start: i64, i_start: i64, count: i32) {
    if count <= 1 { return; }
    let v_end = verts.len;
    let i_end = indices.len;
    let v_count = v_end - v_start;
    for c in 1..count {
        let ang = (c as f32) * (6.2831853 / (count as f32));
        let v_shift = ((verts.len - v_start)) as! u32;
        for i in v_start..v_end {
            var v = verts[i];
            v.pos = rotate_pt(v.pos, 0.0, ang, 0.0);
            v.normal = safe_norm(rotate_pt(v.normal, 0.0, ang, 0.0));
            verts.push(v);
        }
        var k = i_start;
        while k + 2 < i_end {
            push_tri(indices, indices[k] + v_shift, indices[k + 1] + v_shift, indices[k + 2] + v_shift);
            k += 3;
        }
        let _unused = v_count;
    }
}

// --- Cleanup, Normals, Box UV Projection, Pivot Grounding ---

fn bounds(verts: const Vert[:]) -> float3, float3 {
    if verts.len == 0 {
        return float3_0, float3_0;
    }
    var lo = verts[0].pos;
    var hi = verts[0].pos;
    for v in verts {
        lo = float3 { min(lo.x, v.pos.x), min(lo.y, v.pos.y), min(lo.z, v.pos.z) };
        hi = float3 { max(hi.x, v.pos.x), max(hi.y, v.pos.y), max(hi.z, v.pos.z) };
    }
    return lo, hi;
}

fn remove_degenerate_tris(verts: const Vert[:], indices: u32[>..]&) {
    var clean: u32[>..] = [];
    var i: i64 = 0;
    while i + 2 < indices.len {
        let a = indices[i];
        let b = indices[i + 1];
        let c = indices[i + 2];
        if a != b && b != c && a != c && (a as i64) < verts.len && (b as i64) < verts.len && (c as i64) < verts.len {
            let e1 = verts[b].pos - verts[a].pos;
            let e2 = verts[c].pos - verts[a].pos;
            if length_sq(cross(e1, e2)) > 1e-12 {
                clean.push(a);
                clean.push(b);
                clean.push(c);
            }
        }
        i += 3;
    }
    indices.resize(0);
    indices.append(clean[..]);
}

fn recompute_normals(verts: Vert[>..]&, indices: const u32[:]) {
    for i in verts.len {
        verts[i].normal = float3_0;
    }
    var k: i64 = 0;
    while k + 2 < indices.len {
        let a = indices[k];
        let b = indices[k + 1];
        let c = indices[k + 2];
        let fn_v = cross(verts[b].pos - verts[a].pos, verts[c].pos - verts[a].pos);
        verts[a].normal = verts[a].normal + fn_v;
        verts[b].normal = verts[b].normal + fn_v;
        verts[c].normal = verts[c].normal + fn_v;
        k += 3;
    }
    for i in verts.len {
        verts[i].normal = safe_norm(verts[i].normal);
    }
}

// Triplanar/Box UV projection mapped cleanly to [0, 1] for PBR materials
fn compute_box_uvs(verts: Vert[>..]&) {
    let lo, hi = bounds(verts[..]);
    let ext = hi - lo;
    let scale = max(0.001, max(ext.x, max(ext.y, ext.z)));
    for i in verts.len {
        let p = (verts[i].pos - lo) / scale;
        let an = float3 { abs(verts[i].normal.x), abs(verts[i].normal.y), abs(verts[i].normal.z) };
        if an.y >= an.x && an.y >= an.z {
            verts[i].uv = float2 { clamp(p.x, 0.0, 1.0), clamp(p.z, 0.0, 1.0) };
        } else if an.x >= an.y && an.x >= an.z {
            verts[i].uv = float2 { clamp(p.z, 0.0, 1.0), clamp(p.y, 0.0, 1.0) };
        } else {
            verts[i].uv = float2 { clamp(p.x, 0.0, 1.0), clamp(p.y, 0.0, 1.0) };
        }
    }
}

// Normalize scale & place ground pivot cleanly at X=0, Y=0 (bottom), Z=0
fn normalize_and_ground(verts: Vert[>..]&, target_height: f32) {
    if verts.len == 0 { return; }
    let lo, hi = bounds(verts[..]);
    let cx = (lo.x + hi.x) * 0.5;
    let cz = (lo.z + hi.z) * 0.5;
    let cur_h = max(0.001, hi.y - lo.y);
    let sc = if target_height > 0.0 { target_height / cur_h } else { 1.0 };
    for i in verts.len {
        verts[i].pos = float3 {
            (verts[i].pos.x - cx) * sc,
            (verts[i].pos.y - lo.y) * sc,
            (verts[i].pos.z - cz) * sc,
        };
    }
}

// --- Quadric-Weighted Spatial Vertex Clustering Decimator (Auto-LOD0/1/2) ---
// Merges vertices inside adaptive 3D grid cells using quadric plane-error weighting,
// keeping silhouette corners crisp while reducing polygon counts smoothly for LOD1/LOD2.

struct ClusterCell {
    key: u64,
    sum_pos: float3,
    sum_norm: float3,
    sum_uv: float2,
    sum_r: f32,
    sum_g: f32,
    sum_b: f32,
    sum_w: f32,
    out_idx: u32,
}

fn decimate_lod(
    src_verts: const Vert[:],
    src_indices: const u32[:],
    ratio: f32,
    out_verts: Vert[>..]&,
    out_indices: u32[>..]&
) {
    out_verts.resize(0);
    out_indices.resize(0);
    if src_verts.len == 0 || src_indices.len == 0 { return; }
    if ratio >= 0.98 {
        out_verts.append(src_verts);
        out_indices.append(src_indices);
        return;
    }

    let lo, hi = bounds(src_verts);
    let ext = hi - lo;
    let max_ext = max(0.001, max(ext.x, max(ext.y, ext.z)));
    // Choose grid resolution proportional to cube-root of target vertex count
    let target_v = max(12.0, (src_verts.len as f32) * clamp(ratio, 0.08, 0.95));
    let grid_n = clamp((pow(target_v * 2.4, 0.35 as f32) + 4.0) as! i32, 6, 96);
    let cell_size = max_ext / (grid_n as f32);

    // Compute per-vertex importance weight from incident triangle area + normal sharpness
    var v_weight: f32[>..] = [];
    for i in src_verts.len { v_weight.push(0.1); }
    var ti: i64 = 0;
    while ti + 2 < src_indices.len {
        let a = src_indices[ti];
        let b = src_indices[ti + 1];
        let c = src_indices[ti + 2];
        let area = length(cross(src_verts[b].pos - src_verts[a].pos, src_verts[c].pos - src_verts[a].pos)) * 0.5;
        v_weight[a] += area;
        v_weight[b] += area;
        v_weight[c] += area;
        ti += 3;
    }

    // Open-addressed hash table of cells (fixed power-of-2 capacity sized for vertices)
    var cap: i64 = 64;
    while cap < src_verts.len * 2 { cap *= 2; }
    let mask = (cap - 1) as! u64;

    var used: u8[>..] = [];
    var cells: ClusterCell[>..] = [];
    for i in cap {
        used.push(0);
        cells.push(ClusterCell {
            key: 0, sum_pos: float3_0, sum_norm: float3_0, sum_uv: float2_0,
            sum_r: 0.0, sum_g: 0.0, sum_b: 0.0, sum_w: 0.0, out_idx: 0,
        });
    }

    var remap: u32[>..] = [];
    for i in src_verts.len {
        let p = src_verts[i].pos;
        let gx = clamp(((p.x - lo.x) / cell_size) as! i32, 0, grid_n);
        let gy = clamp(((p.y - lo.y) / cell_size) as! i32, 0, grid_n);
        let gz = clamp(((p.z - lo.z) / cell_size) as! i32, 0, grid_n);
        let key: u64 = ((gx as! u64) << 40) | ((gy as! u64) << 20) | (gz as! u64) | 1;

        var slot = ((key * 11400714819323198485) >> 16) & mask;
        loop {
            if used[slot] == 0 {
                used[slot] = 1;
                cells[slot].key = key;
                cells[slot].out_idx = out_verts.len as! u32;
                out_verts.push(src_verts[i]); // placeholder, finalized below
                break;
            }
            if cells[slot].key == key { break; }
            slot = (slot + 1) & mask;
        }
        let w = v_weight[i];
        cells[slot].sum_pos = cells[slot].sum_pos + p * w;
        cells[slot].sum_norm = cells[slot].sum_norm + src_verts[i].normal * w;
        cells[slot].sum_uv = cells[slot].sum_uv + src_verts[i].uv * w;
        cells[slot].sum_r += (src_verts[i].color[0] as f32) * w;
        cells[slot].sum_g += (src_verts[i].color[1] as f32) * w;
        cells[slot].sum_b += (src_verts[i].color[2] as f32) * w;
        cells[slot].sum_w += w;
        remap.push(cells[slot].out_idx);
    }

    for s in cap {
        if used[s] != 0 {
            let inv = 1.0 / max(1e-6, cells[s].sum_w);
            let oi = cells[s].out_idx;
            out_verts[oi] = Vert {
                pos: cells[s].sum_pos * inv,
                normal: safe_norm(cells[s].sum_norm),
                uv: cells[s].sum_uv * inv,
                color: [
                    clamp(cells[s].sum_r * inv, 0.0, 255.0) as! u8,
                    clamp(cells[s].sum_g * inv, 0.0, 255.0) as! u8,
                    clamp(cells[s].sum_b * inv, 0.0, 255.0) as! u8,
                    255,
                ],
            };
        }
    }

    var k: i64 = 0;
    while k + 2 < src_indices.len {
        let a = remap[src_indices[k]];
        let b = remap[src_indices[k + 1]];
        let c = remap[src_indices[k + 2]];
        if a != b && b != c && a != c {
            push_tri(out_indices, a, b, c);
        }
        k += 3;
    }
    remove_degenerate_tris(out_verts[..], out_indices);
    recompute_normals(out_verts, out_indices[..]);
}
