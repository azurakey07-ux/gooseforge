// Tri-Mode Pure-Goose Image-to-3D Reconstruction Engine (Zero External AI!):
//   Mode 1 (depth / single): Auto BG removal + 2D Distance Transform + Shape-from-Shading +
//                            Our Own Self-Supervised Depth MLP -> Watertight double-sided 3D mesh
//   Mode 2 (hull / multiview): 2-3 images (Front + Side + optional Top) -> 3D Visual Hull
//                              Voxel Carving + Dual Surface Nets + Color Projection
//   Mode 3 (extrude / bevel): Crisp beveled low-poly extrusion for sprites, icons, logos, weapons
namespace img2mesh;

import std;
import math;
import vec;
import src.img_io;
import src.mesh;
import src.neural;

let MODE_DEPTH: i32 = 0;
let MODE_HULL: i32 = 1;
let MODE_EXTRUDE: i32 = 2;

// 2-pass Chamfer 2D Euclidean Distance Transform to foreground silhouette boundary
fn compute_distance_field(mask: const u8[:], w: i32, h: i32, dist: f32[>..]&) -> f32 {
    dist.resize(0);
    let total = (w as i64) * (h as i64);
    for i in total {
        dist.push(if mask[i] != 0 { 9999.0 } else { 0.0 });
    }
    // Forward pass
    for y: i32 in h {
        for x: i32 in w {
            let i = (y as i64) * (w as i64) + (x as i64);
            var d = dist[i];
            if d == 0.0 { continue; }
            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { d = 1.0; }
            if x > 0 { d = min(d, dist[i - 1] + 1.0); }
            if y > 0 { d = min(d, dist[i - w] + 1.0); }
            if x > 0 && y > 0 { d = min(d, dist[i - w - 1] + 1.4142); }
            if x + 1 < w && y > 0 { d = min(d, dist[i - w + 1] + 1.4142); }
            dist[i] = d;
        }
    }
    // Backward pass
    var max_d: f32 = 1.0;
    var y = h - 1;
    while y >= 0 {
        var x = w - 1;
        while x >= 0 {
            let i = (y as i64) * (w as i64) + (x as i64);
            var d = dist[i];
            if d > 0.0 {
                if x + 1 < w { d = min(d, dist[i + 1] + 1.0); }
                if y + 1 < h { d = min(d, dist[i + w] + 1.0); }
                if x + 1 < w && y + 1 < h { d = min(d, dist[i + w + 1] + 1.4142); }
                if x > 0 && y + 1 < h { d = min(d, dist[i + w - 1] + 1.4142); }
                dist[i] = d;
                if d > max_d { max_d = d; }
            }
            x--;
        }
        y--;
    }
    return max_d;
}

// Helper: emit watertight front + back surface + stitched perimeter wall from a 2D height grid
fn build_double_sided_mesh(
    img: const img_io::Image&,
    mask: const u8[:],
    z_front: const f32[:],
    z_back: const f32[:],
    verts: mesh::Vert[>..]&,
    indices: u32[>..]&
) {
    let w = img.w;
    let h = img.h;
    let total = (w as i64) * (h as i64);
    var f_vid: i32[>..] = [];
    var b_vid: i32[>..] = [];
    for i in total {
        f_vid.push(-1);
        b_vid.push(-1);
    }

    let inv_w = 1.0 / max(1.0, (w - 1) as f32);
    let inv_h = 1.0 / max(1.0, (h - 1) as f32);
    let aspect = (w as f32) / max(1.0, h as f32);

    for y: i32 in h {
        let v = (y as f32) * inv_h;
        let py = (0.5 - v) * 2.0; // top of image = +Y
        for x: i32 in w {
            let i = (y as i64) * (w as i64) + (x as i64);
            if mask[i] == 0 { continue; }
            let u = (x as f32) * inv_w;
            let px = (u - 0.5) * 2.0 * aspect;
            let c = img_io::get_px(img, x, y);

            f_vid[i] = verts.len as! i32;
            verts.push(mesh::Vert {
                pos: float3 { px, py, z_front[i] },
                normal: float3 { 0.0, 0.0, 1.0 },
                uv: float2 { u, 1.0 - v },
                color: [c[0], c[1], c[2], 255],
            });
            b_vid[i] = verts.len as! i32;
            verts.push(mesh::Vert {
                pos: float3 { px, py, -z_back[i] },
                normal: float3 { 0.0, 0.0, -1.0 },
                uv: float2 { u, 1.0 - v },
                color: [c[0], c[1], c[2], 255],
            });
        }
    }

    // Front and back quad faces for every 2x2 foreground cell
    for y: i32 in 0..h - 1 {
        for x: i32 in 0..w - 1 {
            let i00 = (y as i64) * (w as i64) + (x as i64);
            let i10 = i00 + 1;
            let i01 = i00 + (w as i64);
            let i11 = i01 + 1;
            if mask[i00] != 0 && mask[i10] != 0 && mask[i01] != 0 && mask[i11] != 0 {
                // Front (+Z, CCW)
                mesh::push_quad(indices, f_vid[i00] as! u32, f_vid[i01] as! u32, f_vid[i11] as! u32, f_vid[i10] as! u32);
                // Back (-Z, reversed winding)
                mesh::push_quad(indices, b_vid[i00] as! u32, b_vid[i10] as! u32, b_vid[i11] as! u32, b_vid[i01] as! u32);
            }
        }
    }

    // Stitch silhouette boundary edges between front and back shells for watertight manifold!
    for y: i32 in 0..h - 1 {
        for x: i32 in 0..w - 1 {
            let i00 = (y as i64) * (w as i64) + (x as i64);
            let i10 = i00 + 1;
            let i01 = i00 + (w as i64);
            // Horizontal edge (i00 -> i10)
            if mask[i00] != 0 && mask[i10] != 0 {
                let top_out = (y == 0) || (mask[i00 - w] == 0) || (mask[i10 - w] == 0);
                let bot_out = (y + 1 >= h) || (mask[i01] == 0) || (mask[i01 + 1] == 0);
                if top_out {
                    mesh::push_quad(indices, f_vid[i00] as! u32, f_vid[i10] as! u32, b_vid[i10] as! u32, b_vid[i00] as! u32);
                }
                if bot_out {
                    mesh::push_quad(indices, f_vid[i10] as! u32, f_vid[i00] as! u32, b_vid[i00] as! u32, b_vid[i10] as! u32);
                }
            }
            // Vertical edge (i00 -> i01)
            if mask[i00] != 0 && mask[i01] != 0 {
                let left_out = (x == 0) || (mask[i00 - 1] == 0) || (mask[i01 - 1] == 0);
                let right_out = (x + 1 >= w) || (mask[i10] == 0) || (mask[i01 + 1] == 0);
                if left_out {
                    mesh::push_quad(indices, f_vid[i01] as! u32, f_vid[i00] as! u32, b_vid[i00] as! u32, b_vid[i01] as! u32);
                }
                if right_out {
                    mesh::push_quad(indices, f_vid[i00] as! u32, f_vid[i01] as! u32, b_vid[i01] as! u32, b_vid[i00] as! u32);
                }
            }
        }
    }

    mesh::remove_degenerate_tris(verts[..], indices);
    mesh::recompute_normals(verts, indices[..]);
    mesh::normalize_and_ground(verts, 1.8);
}

// Mode 1: Single-Image SfS + Distance-Transform Inflation + Our Own Self-Supervised Depth MLP!
fn single_image_depth_to_3d(
    src_img: const img_io::Image&,
    depth_net: const neural::Mlp&,
    grid_res: i32,
    depth_scale: f32,
    verts: mesh::Vert[>..]&,
    indices: u32[>..]&
) {
    verts.resize(0);
    indices.resize(0);
    let res = clamp(grid_res, 24, 96);
    var work = img_io::resize_bilinear(src_img, res, res);
    img_io::remove_bg_floodfill(work, 36);

    let total = (res as i64) * (res as i64);
    var mask: u8[>..] = [];
    var luma: f32[>..] = [];
    for y: i32 in res {
        for x: i32 in res {
            let c = img_io::get_px(work, x, y);
            mask.push(if c[3] >= 64 { 1 } else { 0 });
            luma.push(img_io::luma_px(c));
        }
    }

    var dist: f32[>..] = [];
    let max_d = compute_distance_field(mask[..], res, res, dist);

    var z_front: f32[>..] = [];
    var z_back: f32[>..] = [];
    var feat: f32[8] = [0.0; 8];

    for y: i32 in res {
        let ny = ((y as f32) / max(1.0, (res - 1) as f32)) * 2.0 - 1.0;
        for x: i32 in res {
            let i = (y as i64) * (res as i64) + (x as i64);
            if mask[i] == 0 {
                z_front.push(0.0);
                z_back.push(0.0);
                continue;
            }
            let nx = ((x as f32) / max(1.0, (res - 1) as f32)) * 2.0 - 1.0;
            let d_norm = clamp(dist[i] / max(1.0, max_d), 0.0, 1.0);
            let xl = max(0, x - 1); let xr = min(res - 1, x + 1);
            let yt = max(0, y - 1); let yb = min(res - 1, y + 1);
            let gx = luma[(y as i64) * res + xr] - luma[(y as i64) * res + xl];
            let gy = luma[(yb as i64) * res + x] - luma[(yt as i64) * res + x];
            let c = img_io::get_px(work, x, y);
            let cmax = max(c[0], max(c[1], c[2])) as f32;
            let cmin = min(c[0], min(c[1], c[2])) as f32;
            let sat = if cmax > 1.0 { (cmax - cmin) / cmax } else { 0.0 };

            feat[0] = nx;
            feat[1] = ny;
            feat[2] = d_norm;
            feat[3] = luma[i];
            feat[4] = clamp(gx * 2.5, -1.0, 1.0);
            feat[5] = clamp(gy * 2.5, -1.0, 1.0);
            feat[6] = sat;
            feat[7] = min(1.0, sqrt(nx * nx + ny * ny));

            // Blend Own Neural Depth MLP prediction with smooth analytic distance-inflation & shading
            let nn_z = neural::mlp_predict_scalar(depth_net, feat[..]);
            let inflate = sqrt(max(0.0, 2.0 * d_norm - d_norm * d_norm));
            let sfs_relief = (luma[i] - 0.5) * 0.22 * d_norm;
            let zf = max(0.015, (0.55 * nn_z + 0.45 * inflate + sfs_relief) * depth_scale);
            let zb = max(0.015, (0.45 * nn_z + 0.55 * inflate) * depth_scale * 0.85);
            z_front.push(zf);
            z_back.push(zb);
        }
    }

    build_double_sided_mesh(work, mask[..], z_front[..], z_back[..], verts, indices);
}

// Mode 3: Crisp Bevel Extrusion (sprites, logos, UI icons, sharp weapons -> crisp 3D low-poly!)
fn crisp_bevel_extrude_to_3d(
    src_img: const img_io::Image&,
    grid_res: i32,
    thickness: f32,
    bevel_px: f32,
    verts: mesh::Vert[>..]&,
    indices: u32[>..]&
) {
    verts.resize(0);
    indices.resize(0);
    let res = clamp(grid_res, 24, 96);
    var work = img_io::resize_nearest(src_img, res, res);
    img_io::remove_bg_floodfill(work, 36);

    var mask: u8[>..] = [];
    for y: i32 in res {
        for x: i32 in res {
            mask.push(if img_io::get_px(work, x, y)[3] >= 64 { 1 } else { 0 });
        }
    }
    var dist: f32[>..] = [];
    let _md = compute_distance_field(mask[..], res, res, dist);

    var z_front: f32[>..] = [];
    var z_back: f32[>..] = [];
    let half_t = max(0.04, thickness * 0.5);
    let bpx = max(1.0, bevel_px);

    for i in mask.len {
        if mask[i] == 0 {
            z_front.push(0.0);
            z_back.push(0.0);
        } else {
            let t = clamp(dist[i] / bpx, 0.0, 1.0);
            let profile = half_t * (0.35 + 0.65 * smoothstep(0.0 as f32, 1.0 as f32, t));
            z_front.push(profile);
            z_back.push(profile);
        }
    }

    build_double_sided_mesh(work, mask[..], z_front[..], z_back[..], verts, indices);
}

// Mode 2: Multi-View Visual Hull Carving (Front + Side + optional Top -> 3D Voxel Surface Nets + Color Projection!)
fn multiview_hull_to_3d(
    front_src: const img_io::Image&,
    side_src: const img_io::Image&,
    has_top: bool,
    top_src: const img_io::Image&,
    vox_res: i32,
    verts: mesh::Vert[>..]&,
    indices: u32[>..]&
) {
    verts.resize(0);
    indices.resize(0);
    let n = clamp(vox_res, 16, 40);
    let gp = n + 1;

    var front = img_io::resize_bilinear(front_src, gp, gp);
    var side = img_io::resize_bilinear(side_src, gp, gp);
    img_io::remove_bg_floodfill(front, 36);
    img_io::remove_bg_floodfill(side, 36);

    var top_img = img_io::new_image(gp, gp, 255, 255, 255, 255);
    if has_top && top_src.w > 0 && top_src.h > 0 {
        top_img = img_io::resize_bilinear(top_src, gp, gp);
        img_io::remove_bg_floodfill(top_img, 36);
    }

    // Compute signed occupancy field via intersection of orthogonal silhouette projections
    var field: f32[>..] = [];
    for z: i32 in gp {
        for y: i32 in gp {
            let iy = gp - 1 - y; // image Y=0 is top (+Y)
            for x: i32 in gp {
                let fa = img_io::get_px(front, x, iy)[3];
                let sa = img_io::get_px(side, z, iy)[3];
                var inside = (fa >= 64) && (sa >= 64);
                if has_top {
                    let ta = img_io::get_px(top_img, x, z)[3];
                    inside = inside && (ta >= 64);
                }
                // Boundary guard so mesh stays closed
                if x == 0 || y == 0 || z == 0 || x == gp - 1 || y == gp - 1 || z == gp - 1 {
                    inside = false;
                }
                field.push(if inside { -1.0 } else { 1.0 });
            }
        }
    }

    // 1-pass 3x3x3 box smooth on scalar field for clean, anti-aliased surface extraction
    var smooth_f: f32[>..] = [];
    smooth_f.append(field[..]);
    for z: i32 in 1..gp - 1 {
        for y: i32 in 1..gp - 1 {
            for x: i32 in 1..gp - 1 {
                var sum: f32 = 0.0;
                for dz: i32 in -1..2 {
                    for dy: i32 in -1..2 {
                        for dx: i32 in -1..2 {
                            sum += field[(((z + dz) * gp + (y + dy)) * gp + (x + dx)) as i64];
                        }
                    }
                }
                smooth_f[((z * gp + y) * gp + x) as i64] = sum / 27.0;
            }
        }
    }

    // Surface Nets extraction over carved hull field + front/side color projection!
    let cell_count = (n as i64) * (n as i64) * (n as i64);
    var cell_vid: i32[>..] = [];
    for i in cell_count { cell_vid.push(-1); }

    let cx_o: i32[8] = [0, 1, 0, 1, 0, 1, 0, 1];
    let cy_o: i32[8] = [0, 0, 1, 1, 0, 0, 1, 1];
    let cz_o: i32[8] = [0, 0, 0, 0, 1, 1, 1, 1];
    let e0: i32[12] = [0, 1, 2, 3, 4, 5, 6, 7, 0, 1, 2, 3];
    let e1: i32[12] = [1, 3, 0, 2, 5, 7, 4, 6, 4, 5, 6, 7];

    let step = 2.0 / (n as f32);
    for z: i32 in n {
        for y: i32 in n {
            for x: i32 in n {
                var vals: f32[8] = [0.0; 8];
                var mask: i32 = 0;
                for c in 8 {
                    let fi = (((z + cz_o[c]) * gp + (y + cy_o[c])) * gp + (x + cx_o[c])) as i64;
                    vals[c] = smooth_f[fi];
                    if vals[c] < 0.0 { mask |= (1 << c); }
                }
                if mask == 0 || mask == 255 { continue; }

                var acc = float3_0;
                var cnt = 0;
                for e in 12 {
                    let a = e0[e]; let b = e1[e];
                    if (vals[a] < 0.0) != (vals[b] < 0.0) {
                        let t = clamp(vals[a] / (vals[a] - vals[b]), 0.0, 1.0);
                        let px = (x + cx_o[a]) as f32 + ((cx_o[b] - cx_o[a]) as f32) * t;
                        let py = (y + cy_o[a]) as f32 + ((cy_o[b] - cy_o[a]) as f32) * t;
                        let pz = (z + cz_o[a]) as f32 + ((cz_o[b] - cz_o[a]) as f32) * t;
                        acc = acc + float3 { -1.0 + px * step, -1.0 + py * step, -1.0 + pz * step };
                        cnt++;
                    }
                }
                if cnt == 0 { continue; }
                let vp = acc / (cnt as f32);
                // Project color from front & side views
                let ix = clamp(x, 0, gp - 1);
                let iy = clamp(gp - 1 - y, 0, gp - 1);
                let iz = clamp(z, 0, gp - 1);
                let fc = img_io::get_px(front, ix, iy);
                let sc = img_io::get_px(side, iz, iy);
                let col: u8[4] = [
                    (((fc[0] as i32) + (sc[0] as i32)) / 2) as! u8,
                    (((fc[1] as i32) + (sc[1] as i32)) / 2) as! u8,
                    (((fc[2] as i32) + (sc[2] as i32)) / 2) as! u8,
                    255,
                ];
                cell_vid[((z * n + y) * n + x) as i64] = verts.len as! i32;
                verts.push(mesh::Vert {
                    pos: vp,
                    normal: float3 { 0.0, 1.0, 0.0 },
                    uv: float2 { (x as f32) / (n as f32), (y as f32) / (n as f32) },
                    color: col,
                });
            }
        }
    }

    for z: i32 in 1..n {
        for y: i32 in 1..n {
            for x: i32 in 1..n {
                let v0 = smooth_f[((z * gp + y) * gp + x) as i64];
                let vx = smooth_f[((z * gp + y) * gp + (x + 1)) as i64];
                if (v0 < 0.0) != (vx < 0.0) {
                    let c0 = cell_vid[((z - 1) * n + (y - 1)) * n + x];
                    let c1 = cell_vid[((z - 1) * n + y) * n + x];
                    let c2 = cell_vid[(z * n + y) * n + x];
                    let c3 = cell_vid[(z * n + (y - 1)) * n + x];
                    if c0 >= 0 && c1 >= 0 && c2 >= 0 && c3 >= 0 {
                        if v0 < 0.0 { mesh::push_quad(indices, c0 as! u32, c1 as! u32, c2 as! u32, c3 as! u32); }
                        else { mesh::push_quad(indices, c0 as! u32, c3 as! u32, c2 as! u32, c1 as! u32); }
                    }
                }
                let vy = smooth_f[((z * gp + (y + 1)) * gp + x) as i64];
                if (v0 < 0.0) != (vy < 0.0) {
                    let c0 = cell_vid[((z - 1) * n + y) * n + (x - 1)];
                    let c1 = cell_vid[(z * n + y) * n + (x - 1)];
                    let c2 = cell_vid[(z * n + y) * n + x];
                    let c3 = cell_vid[((z - 1) * n + y) * n + x];
                    if c0 >= 0 && c1 >= 0 && c2 >= 0 && c3 >= 0 {
                        if v0 < 0.0 { mesh::push_quad(indices, c0 as! u32, c1 as! u32, c2 as! u32, c3 as! u32); }
                        else { mesh::push_quad(indices, c0 as! u32, c3 as! u32, c2 as! u32, c1 as! u32); }
                    }
                }
                let vz = smooth_f[(((z + 1) * gp + y) * gp + x) as i64];
                if (v0 < 0.0) != (vz < 0.0) {
                    let c0 = cell_vid[(z * n + (y - 1)) * n + (x - 1)];
                    let c1 = cell_vid[(z * n + (y - 1)) * n + x];
                    let c2 = cell_vid[(z * n + y) * n + x];
                    let c3 = cell_vid[(z * n + y) * n + (x - 1)];
                    if c0 >= 0 && c1 >= 0 && c2 >= 0 && c3 >= 0 {
                        if v0 < 0.0 { mesh::push_quad(indices, c0 as! u32, c1 as! u32, c2 as! u32, c3 as! u32); }
                        else { mesh::push_quad(indices, c0 as! u32, c3 as! u32, c2 as! u32, c1 as! u32); }
                    }
                }
            }
        }
    }

    mesh::remove_degenerate_tris(verts[..], indices);
    mesh::recompute_normals(verts, indices[..]);
    mesh::compute_box_uvs(verts);
    mesh::normalize_and_ground(verts, 1.8);
}
