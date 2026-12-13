// GooseForge 3D DSL (.g3d) Dual-Engine Parser, Evaluator, AI Prompt-to-.g3d Synthesizer,
// and Editable Blender Python (.py) Exporter — 100% Pure Goose!
//
// Supported .g3d commands (one per line, # comments supported):
//   color R G B
//   box cx cy cz sx sy sz [rx ry rz]
//   bevel_box cx cy cz sx sy sz bevel [rx ry rz]
//   cylinder bx by bz r_bot r_top height segs [rx ry rz]
//   cone bx by bz radius height segs [rx ry rz]
//   sphere cx cy cz radius stacks slices
//   torus cx cy cz major_r minor_r segs tube [rx ry rz]
//   blade bx by bz width height depth tip_h [rx ry rz]
//   mirror_last_x
//   radial_last N
//   sdf_res N
//   sdf_sphere cx cy cz radius [union|sub|inter] [smooth_k]
//   sdf_box cx cy cz sx sy sz [union|sub|inter] [smooth_k]
//   sdf_capsule cx cy cz radius height [union|sub|inter] [smooth_k]
//   sdf_torus cx cy cz major_r minor_r [union|sub|inter] [smooth_k]
namespace g3d;

import std;
import math;
import vec;
import os;
import src.mesh;
import src.sdf;
import src.brain;

fn next_tok(line: const u8[:], pos: i64&) -> const u8[:], bool {
    let n = line.len;
    while pos < n && (line[pos] == ' ' || line[pos] == '\t' || line[pos] == '\r') { pos++; }
    if pos >= n || line[pos] == '#' { return line[..0], false; }
    let start = pos;
    while pos < n && line[pos] != ' ' && line[pos] != '\t' && line[pos] != '\r' && line[pos] != '#' { pos++; }
    return line[start..pos], true;
}

fn read_f(line: const u8[:], pos: i64&, def: f32) -> f32 {
    let tok, ok = next_tok(line, pos);
    if !ok { return def; }
    let v, fok = parse_flt(tok);
    if !fok { return def; }
    return v as f32;
}

fn read_i(line: const u8[:], pos: i64&, def: i32) -> i32 {
    let tok, ok = next_tok(line, pos);
    if !ok { return def; }
    let v, iok = parse_int(tok);
    if !iok { return def; }
    return v as! i32;
}

fn read_sdf_op(line: const u8[:], pos: i64&) -> i32 {
    let tok, ok = next_tok(line, pos);
    if !ok { return sdf::OP_UNION; }
    if tok == "sub" || tok == "subtract" { return sdf::OP_SUBTRACT; }
    if tok == "inter" || tok == "intersect" { return sdf::OP_INTERSECT; }
    return sdf::OP_UNION;
}

// Parse & evaluate a .g3d script into (verts, indices) using the Dual-Engine (Analytic + SDF).
fn evaluate(script: const u8[:], verts: mesh::Vert[>..]&, indices: u32[>..]&) -> i32 {
    verts.resize(0);
    indices.resize(0);
    var sdf_nodes: sdf::SdfNode[>..] = [];
    var sdf_res: i32 = 24;
    var cur_col: u8[3] = [190, 200, 215];
    var last_v_start: i64 = 0;
    var last_i_start: i64 = 0;
    var cmd_count: i32 = 0;

    var line_start: i64 = 0;
    let total = script.len;
    while line_start < total {
        var line_end = line_start;
        while line_end < total && script[line_end] != '\n' { line_end++; }
        let line = script[line_start..line_end];
        line_start = line_end + 1;

        var pos: i64 = 0;
        let cmd, ok = next_tok(line, pos);
        if !ok { continue; }

        if cmd == "color" {
            let r = clamp(read_i(line, pos, 200), 0, 255) as! u8;
            let g = clamp(read_i(line, pos, 200), 0, 255) as! u8;
            let b = clamp(read_i(line, pos, 200), 0, 255) as! u8;
            cur_col = [r, g, b];
            cmd_count++;
        } else if cmd == "box" {
            last_v_start = verts.len;
            last_i_start = indices.len;
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let sx = read_f(line, pos, 1.0); let sy = read_f(line, pos, 1.0); let sz = read_f(line, pos, 1.0);
            let rx = read_f(line, pos, 0.0); let ry = read_f(line, pos, 0.0); let rz = read_f(line, pos, 0.0);
            mesh::add_box(verts, indices, float3_0, float3 { sx, sy, sz }, cur_col);
            mesh::transform_range(verts, last_v_start, float3 { cx, cy, cz }, float3 { rx, ry, rz }, float3_1);
            cmd_count++;
        } else if cmd == "bevel_box" {
            last_v_start = verts.len;
            last_i_start = indices.len;
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let sx = read_f(line, pos, 1.0); let sy = read_f(line, pos, 1.0); let sz = read_f(line, pos, 1.0);
            let bev = read_f(line, pos, 0.06);
            let rx = read_f(line, pos, 0.0); let ry = read_f(line, pos, 0.0); let rz = read_f(line, pos, 0.0);
            mesh::add_beveled_box(verts, indices, float3_0, float3 { sx, sy, sz }, bev, cur_col);
            mesh::transform_range(verts, last_v_start, float3 { cx, cy, cz }, float3 { rx, ry, rz }, float3_1);
            cmd_count++;
        } else if cmd == "cylinder" {
            last_v_start = verts.len;
            last_i_start = indices.len;
            let bx = read_f(line, pos, 0.0); let by = read_f(line, pos, 0.0); let bz = read_f(line, pos, 0.0);
            let rb = read_f(line, pos, 0.3); let rt = read_f(line, pos, 0.3); let h = read_f(line, pos, 1.0);
            let segs = read_i(line, pos, 12);
            let rx = read_f(line, pos, 0.0); let ry = read_f(line, pos, 0.0); let rz = read_f(line, pos, 0.0);
            mesh::add_cylinder(verts, indices, float3_0, rb, rt, h, segs, cur_col);
            mesh::transform_range(verts, last_v_start, float3 { bx, by, bz }, float3 { rx, ry, rz }, float3_1);
            cmd_count++;
        } else if cmd == "cone" {
            last_v_start = verts.len;
            last_i_start = indices.len;
            let bx = read_f(line, pos, 0.0); let by = read_f(line, pos, 0.0); let bz = read_f(line, pos, 0.0);
            let r = read_f(line, pos, 0.5); let h = read_f(line, pos, 1.0);
            let segs = read_i(line, pos, 10);
            let rx = read_f(line, pos, 0.0); let ry = read_f(line, pos, 0.0); let rz = read_f(line, pos, 0.0);
            mesh::add_cylinder(verts, indices, float3_0, r, 0.0, h, segs, cur_col);
            mesh::transform_range(verts, last_v_start, float3 { bx, by, bz }, float3 { rx, ry, rz }, float3_1);
            cmd_count++;
        } else if cmd == "sphere" {
            last_v_start = verts.len;
            last_i_start = indices.len;
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let r = read_f(line, pos, 0.5);
            let st = read_i(line, pos, 10); let sl = read_i(line, pos, 14);
            mesh::add_sphere(verts, indices, float3 { cx, cy, cz }, r, st, sl, cur_col);
            cmd_count++;
        } else if cmd == "torus" {
            last_v_start = verts.len;
            last_i_start = indices.len;
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let mr = read_f(line, pos, 0.5); let tr = read_f(line, pos, 0.12);
            let s1 = read_i(line, pos, 16); let s2 = read_i(line, pos, 10);
            let rx = read_f(line, pos, 0.0); let ry = read_f(line, pos, 0.0); let rz = read_f(line, pos, 0.0);
            mesh::add_torus(verts, indices, float3_0, mr, tr, s1, s2, cur_col);
            mesh::transform_range(verts, last_v_start, float3 { cx, cy, cz }, float3 { rx, ry, rz }, float3_1);
            cmd_count++;
        } else if cmd == "blade" {
            last_v_start = verts.len;
            last_i_start = indices.len;
            let bx = read_f(line, pos, 0.0); let by = read_f(line, pos, 0.0); let bz = read_f(line, pos, 0.0);
            let w = read_f(line, pos, 0.22); let h = read_f(line, pos, 1.1); let d = read_f(line, pos, 0.07);
            let th = read_f(line, pos, 0.26);
            let rx = read_f(line, pos, 0.0); let ry = read_f(line, pos, 0.0); let rz = read_f(line, pos, 0.0);
            mesh::add_blade(verts, indices, float3_0, w, h, d, th, cur_col);
            mesh::transform_range(verts, last_v_start, float3 { bx, by, bz }, float3 { rx, ry, rz }, float3_1);
            cmd_count++;
        } else if cmd == "mirror_last_x" {
            mesh::mirror_x_range(verts, indices, last_v_start, last_i_start);
            cmd_count++;
        } else if cmd == "radial_last" {
            let cnt = read_i(line, pos, 4);
            mesh::radial_array_range(verts, indices, last_v_start, last_i_start, cnt);
            cmd_count++;
        } else if cmd == "sdf_res" {
            sdf_res = clamp(read_i(line, pos, 24), 12, 44);
            cmd_count++;
        } else if cmd == "sdf_sphere" {
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let r = read_f(line, pos, 0.4);
            let op = read_sdf_op(line, pos);
            let k = read_f(line, pos, 0.12);
            sdf_nodes.push(sdf::SdfNode { prim: sdf::PRIM_SPHERE, op: op, pos: float3 { cx, cy, cz }, size: float3 { r, r, r }, smooth_k: k, color: cur_col });
            cmd_count++;
        } else if cmd == "sdf_box" {
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let sx = read_f(line, pos, 0.6); let sy = read_f(line, pos, 0.6); let sz = read_f(line, pos, 0.6);
            let op = read_sdf_op(line, pos);
            let k = read_f(line, pos, 0.10);
            sdf_nodes.push(sdf::SdfNode { prim: sdf::PRIM_BOX, op: op, pos: float3 { cx, cy, cz }, size: float3 { sx, sy, sz }, smooth_k: k, color: cur_col });
            cmd_count++;
        } else if cmd == "sdf_capsule" {
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let r = read_f(line, pos, 0.25); let h = read_f(line, pos, 0.6);
            let op = read_sdf_op(line, pos);
            let k = read_f(line, pos, 0.12);
            sdf_nodes.push(sdf::SdfNode { prim: sdf::PRIM_CAPSULE, op: op, pos: float3 { cx, cy, cz }, size: float3 { r, h, r }, smooth_k: k, color: cur_col });
            cmd_count++;
        } else if cmd == "sdf_torus" {
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let mr = read_f(line, pos, 0.4); let tr = read_f(line, pos, 0.12);
            let op = read_sdf_op(line, pos);
            let k = read_f(line, pos, 0.10);
            sdf_nodes.push(sdf::SdfNode { prim: sdf::PRIM_TORUS, op: op, pos: float3 { cx, cy, cz }, size: float3 { mr, tr, mr }, smooth_k: k, color: cur_col });
            cmd_count++;
        }
    }

    if sdf_nodes.len > 0 {
        sdf::extract_surface_nets(sdf_nodes[..], sdf_res, verts, indices);
    }

    mesh::remove_degenerate_tris(verts[..], indices);
    mesh::recompute_normals(verts, indices[..]);
    mesh::compute_box_uvs(verts);
    return cmd_count;
}

// --- Neuro-Symbolic AI Prompt-to-.g3d Script Synthesizer ---
// Generates clean, human-editable .g3d scripts parameterized by Brain's AssetPlan & StyleGenome!

fn emit_color(out: u8[>..]&, c: u8[3]) {
    format(out, "color ", c[0], " ", c[1], " ", c[2], "\n");
}

fn generate_script_from_plan(p: brain::AssetPlan) -> u8[>..] {
    var out: u8[>..] = [];
    let sy = clamp(p.scale_y, 0.7, 1.5);
    let bv = clamp(p.bevel * 0.18, 0.015, 0.09);

    format(out, "# GooseForge AI Generated .g3d Script (archetype: ", brain::archetype_name(p.archetype), ")\n");

    if p.archetype == brain::ARCH_SWORD {
        // Broadsword with diamond blade, fuller crystal, beveled crossguard, wrapped grip, pommel
        emit_color(out, p.primary);
        format(out, "blade 0 0.44 0  0.22 ", 1.25 * sy, " 0.075 0.30\n");
        emit_color(out, p.accent);
        format(out, "blade 0 0.46 0.015  0.07 ", 0.85 * sy, " 0.045 0.18\n");
        emit_color(out, p.secondary);
        format(out, "bevel_box 0 0.42 0  0.62 0.09 0.15 ", bv, "\n");
        format(out, "sphere -0.31 0.42 0  0.065 8 10\n");
        format(out, "mirror_last_x\n");
        format(out, "cylinder 0 0.08 0  0.042 0.048 0.34 10\n");
        format(out, "sphere 0 0.05 0  0.078 10 12\n");
        emit_color(out, p.accent);
        format(out, "sphere 0 0.42 0.075  0.052 8 10\n");
    } else if p.archetype == brain::ARCH_AXE {
        emit_color(out, p.secondary);
        format(out, "cylinder 0 0.04 0  0.045 0.052 ", 1.35 * sy, " 10\n");
        format(out, "sphere 0 0.04 0  0.072 8 10\n");
        format(out, "bevel_box 0 ", 1.12 * sy, " 0  0.18 0.24 0.16 ", bv, "\n");
        emit_color(out, p.primary);
        format(out, "blade 0.14 ", 0.96 * sy, " 0  0.34 0.42 0.08 0.12  0 0 -90\n");
        format(out, "mirror_last_x\n");
        emit_color(out, p.accent);
        format(out, "cone 0 ", 1.36 * sy, " 0  0.07 0.22 6\n");
    } else if p.archetype == brain::ARCH_SHIELD {
        emit_color(out, p.secondary);
        format(out, "bevel_box 0 0.65 0  0.88 1.05 0.11 ", bv, "\n");
        emit_color(out, p.primary);
        format(out, "bevel_box 0 0.65 0.025  0.74 0.90 0.09 ", bv * 0.7, "\n");
        emit_color(out, p.accent);
        format(out, "sphere 0 0.68 0.08  0.14 10 12\n");
        format(out, "blade 0 0.46 0.075  0.16 0.46 0.05 0.16\n");
    } else if p.archetype == brain::ARCH_POTION {
        // Organic SDF glass bottle + wooden cork + gold collar
        format(out, "sdf_res 24\n");
        emit_color(out, p.primary);
        format(out, "sdf_sphere 0 0.36 0  0.36 union 0.12\n");
        format(out, "sdf_capsule 0 0.74 0  0.12 0.32 union 0.12\n");
        emit_color(out, p.secondary);
        format(out, "torus 0 0.86 0  0.14 0.035 16 8\n");
        format(out, "cylinder 0 0.88 0  0.095 0.115 0.18 10\n");
        emit_color(out, p.accent);
        format(out, "torus 0 0.36 0  0.37 0.028 18 8\n");
    } else if p.archetype == brain::ARCH_CRYSTAL {
        emit_color(out, p.primary);
        format(out, "blade 0 0.0 0  0.36 ", 1.45 * sy, " 0.36 0.42\n");
        emit_color(out, p.accent);
        format(out, "blade 0.26 0.0 0.12  0.22 ", 0.92 * sy, " 0.22 0.28  10 25 -22\n");
        format(out, "radial_last 4\n");
        emit_color(out, p.secondary);
        format(out, "cylinder 0 0.0 0  0.52 0.44 0.14 7\n");
    } else if p.archetype == brain::ARCH_TREE {
        // Stylized low-poly pine/oak tree with multi-tier foliage
        emit_color(out, p.secondary);
        format(out, "cylinder 0 0.0 0  0.20 0.11 ", 0.78 * sy, " 8\n");
        emit_color(out, p.primary);
        format(out, "cone 0 ", 0.56 * sy, " 0  0.76 ", 0.72 * sy, " 8\n");
        format(out, "cone 0 ", 1.02 * sy, " 0  0.58 ", 0.66 * sy, " 8\n");
        emit_color(out, p.accent);
        format(out, "cone 0 ", 1.44 * sy, " 0  0.40 ", 0.58 * sy, " 7\n");
    } else if p.archetype == brain::ARCH_TOWER {
        // Medieval stone watchtower with base plinth, shaft, battlements, conical roof, glowing window
        emit_color(out, p.secondary);
        format(out, "cylinder 0 0.0 0  0.72 0.62 0.32 10\n");
        emit_color(out, p.primary);
        format(out, "cylinder 0 0.30 0  0.58 0.52 ", 1.55 * sy, " 10\n");
        format(out, "cylinder 0 ", 1.80 * sy, " 0  0.64 0.66 0.24 10\n");
        // Battlement merlons arrayed radially
        format(out, "box 0.58 ", 2.12 * sy, " 0  0.18 0.22 0.22\n");
        format(out, "radial_last 6\n");
        // Pointed turret roof
        emit_color(out, p.secondary);
        format(out, "cone 0 ", 2.02 * sy, " 0  0.66 ", 0.78 * sy, " 10\n");
        // Glowing arched window + wooden door
        emit_color(out, p.accent);
        format(out, "box 0 ", 1.28 * sy, " 0.54  0.18 0.32 0.08\n");
        format(out, "box 0 0.32 0.62  0.26 0.44 0.10\n");
    } else if p.archetype == brain::ARCH_HOUSE {
        // Village cottage with foundation, walls, pitched roof, chimney, door & windows
        emit_color(out, p.secondary);
        format(out, "bevel_box 0 0.10 0  1.48 0.20 1.24 0.03\n");
        emit_color(out, p.primary);
        format(out, "box 0 0.62 0  1.36 0.88 1.12\n");
        // Timber corner beams
        emit_color(out, p.secondary);
        format(out, "box 0.68 0.62 0.56  0.10 0.90 0.10\n");
        format(out, "mirror_last_x\n");
        // Pitched roof (4-sided pyramid/gable)
        format(out, "cone 0 1.04 0  1.06 0.78 4  0 45 0\n");
        format(out, "box 0.42 1.38 -0.22  0.20 0.58 0.20\n");
        // Door & glowing windows
        emit_color(out, p.accent);
        format(out, "box 0 0.44 0.58  0.28 0.48 0.06\n");
        format(out, "box 0.40 0.68 0.58  0.22 0.22 0.06\n");
        format(out, "mirror_last_x\n");
    } else if p.archetype == brain::ARCH_CHEST {
        emit_color(out, p.primary);
        format(out, "bevel_box 0 0.32 0  1.05 0.58 0.66 ", bv, "\n");
        format(out, "cylinder 0 0.60 -0.52  0.33 0.33 1.04 12  0 0 90\n");
        emit_color(out, p.secondary);
        format(out, "box 0 0.58 0  1.09 0.08 0.70\n");
        format(out, "box 0.34 0.46 0  0.10 0.84 0.71\n");
        format(out, "mirror_last_x\n");
        emit_color(out, p.accent);
        format(out, "bevel_box 0 0.56 0.36  0.18 0.20 0.08 0.02\n");
    } else if p.archetype == brain::ARCH_LANTERN {
        emit_color(out, p.primary);
        format(out, "cylinder 0 0.0 0  0.30 0.24 0.10 8\n");
        format(out, "cylinder 0 0.72 0  0.28 0.34 0.12 8\n");
        format(out, "cone 0 0.84 0  0.34 0.24 8\n");
        format(out, "torus 0 1.14 0  0.11 0.025 14 6  90 0 0\n");
        format(out, "box 0.22 0.41 0.22  0.045 0.64 0.045\n");
        format(out, "radial_last 4\n");
        emit_color(out, p.accent);
        format(out, "cylinder 0 0.12 0  0.17 0.20 0.60 8\n");
    } else if p.archetype == brain::ARCH_SLIME || p.want_organic_sdf {
        // Pure Smooth-Boolean Organic SDF Creature!
        format(out, "sdf_res 26\n");
        emit_color(out, p.primary);
        format(out, "sdf_sphere 0 0.38 0  0.46 union 0.16\n");
        format(out, "sdf_box 0 0.16 0  0.86 0.30 0.86 union 0.18\n");
        format(out, "sdf_sphere -0.24 0.54 0.18  0.18 union 0.14\n");
        format(out, "sdf_sphere 0.24 0.54 0.18  0.18 union 0.14\n");
        emit_color(out, p.accent);
        format(out, "sdf_sphere 0 0.78 -0.05  0.16 union 0.12\n");
        // Cute eyes (analytic)
        format(out, "color 22 24 34\n");
        format(out, "sphere -0.16 0.44 0.41  0.07 8 10\n");
        format(out, "mirror_last_x\n");
    } else if p.archetype == brain::ARCH_KNIGHT {
        // Stylized low-poly armored character in neutral A-pose
        emit_color(out, p.primary);
        format(out, "bevel_box 0 1.08 0  0.48 0.58 0.30 ", bv, "\n");
        format(out, "sphere 0 1.56 0  0.22 10 12\n");
        format(out, "bevel_box 0.38 1.24 0  0.20 0.18 0.24 0.03\n");
        format(out, "mirror_last_x\n");
        format(out, "cylinder 0.42 0.72 0  0.08 0.09 0.48 8  0 0 -14\n");
        format(out, "mirror_last_x\n");
        emit_color(out, p.secondary);
        format(out, "cylinder 0.15 0.0 0  0.10 0.11 0.78 8\n");
        format(out, "mirror_last_x\n");
        format(out, "box 0 0.82 0  0.50 0.10 0.32\n");
        emit_color(out, p.accent);
        format(out, "box 0 1.58 0.19  0.24 0.07 0.06\n");
        format(out, "blade 0 1.74 -0.04  0.08 0.28 0.24 0.12\n");
    } else {
        // Isometric 3D UI Object / Modern Claymorphism Podium + Floating Core
        emit_color(out, p.secondary);
        format(out, "bevel_box 0 0.22 0  1.15 0.36 1.15 0.08\n");
        emit_color(out, p.primary);
        format(out, "bevel_box 0 0.74 0  0.76 0.68 0.76 0.09\n");
        emit_color(out, p.accent);
        format(out, "torus 0 0.74 0  0.54 0.055 20 10  22 0 18\n");
        format(out, "sphere 0 1.32 0  0.20 12 14\n");
        format(out, "box 0.24 0.74 0.40  0.12 0.12 0.05\n");
        format(out, "mirror_last_x\n");
    }

    return out;
}

// --- Editable Blender Python (.py) Exporter ---
// Translates any .g3d script into a clean bpy script so the user can edit every primitive in Blender!
fn export_blender_py(script: const u8[:], asset_name: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    format(out, "# Generated by GooseForge (.g3d -> Blender Python editable scene)\n");
    format(out, "# Run in Blender: Scripting -> Open -> Run Script, or: blender --background --python ", asset_name, ".py\n");
    out.append("import bpy, math\n\n");
    out.append("def make_mat(name, r, g, b):\n");
    out.append("    m = bpy.data.materials.new(name)\n");
    out.append("    m.use_nodes = True\n");
    out.append("    bsdf = m.node_tree.nodes.get('Principled BSDF')\n");
    out.append("    if bsdf:\n");
    out.append("        bsdf.inputs['Base Color'].default_value = (r/255.0, g/255.0, b/255.0, 1.0)\n");
    out.append("    return m\n\n");
    format(out, "col = bpy.data.collections.new('", asset_name, "')\n");
    out.append("bpy.context.scene.collection.children.link(col)\n");
    out.append("cur_mat = make_mat('GF_Default', 190, 200, 215)\n");
    out.append("created = []\n\n");

    var line_start: i64 = 0;
    let total = script.len;
    var mat_id: i32 = 0;
    while line_start < total {
        var line_end = line_start;
        while line_end < total && script[line_end] != '\n' { line_end++; }
        let line = script[line_start..line_end];
        line_start = line_end + 1;

        var pos: i64 = 0;
        let cmd, ok = next_tok(line, pos);
        if !ok { continue; }

        if cmd == "color" {
            let r = read_i(line, pos, 200);
            let g = read_i(line, pos, 200);
            let b = read_i(line, pos, 200);
            mat_id++;
            format(out, "cur_mat = make_mat('GF_Mat_", mat_id, "', ", r, ", ", g, ", ", b, ")\n");
        } else if cmd == "box" || cmd == "bevel_box" {
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let sx = read_f(line, pos, 1.0); let sy = read_f(line, pos, 1.0); let sz = read_f(line, pos, 1.0);
            let bev = if cmd == "bevel_box" { read_f(line, pos, 0.05) } else { 0.0 };
            // Convert Goose Y-up to Blender Z-up: (x, -z, y)
            format(out, "bpy.ops.mesh.primitive_cube_add(size=1.0, location=(", cx, ", ", -cz, ", ", cy, "))\n");
            format(out, "obj = bpy.context.active_object; obj.scale = (", sx, ", ", sz, ", ", sy, "); obj.data.materials.append(cur_mat)\n");
            if bev > 0.001 {
                format(out, "mod = obj.modifiers.new('Bevel', 'BEVEL'); mod.width = ", bev, "; mod.segments = 2\n");
            }
            out.append("created.append(obj)\n");
        } else if cmd == "cylinder" || cmd == "cone" {
            let bx = read_f(line, pos, 0.0); let by = read_f(line, pos, 0.0); let bz = read_f(line, pos, 0.0);
            let rb = read_f(line, pos, 0.3);
            let rt = if cmd == "cone" { 0.0 } else { read_f(line, pos, 0.3) };
            let h = read_f(line, pos, 1.0);
            let segs = read_i(line, pos, 12);
            format(out, "bpy.ops.mesh.primitive_cone_add(vertices=", segs, ", radius1=", rb, ", radius2=", rt, ", depth=", h, ", location=(", bx, ", ", -bz, ", ", by + h * 0.5, "))\n");
            out.append("obj = bpy.context.active_object; obj.data.materials.append(cur_mat); created.append(obj)\n");
        } else if cmd == "sphere" || cmd == "sdf_sphere" {
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let r = read_f(line, pos, 0.4);
            format(out, "bpy.ops.mesh.primitive_uv_sphere_add(radius=", r, ", location=(", cx, ", ", -cz, ", ", cy, "))\n");
            out.append("obj = bpy.context.active_object; obj.data.materials.append(cur_mat); created.append(obj)\n");
        } else if cmd == "blade" {
            let bx = read_f(line, pos, 0.0); let by = read_f(line, pos, 0.0); let bz = read_f(line, pos, 0.0);
            let w = read_f(line, pos, 0.22); let h = read_f(line, pos, 1.1); let d = read_f(line, pos, 0.07);
            format(out, "bpy.ops.mesh.primitive_cone_add(vertices=4, radius1=", w * 0.6, ", radius2=0.0, depth=", h, ", location=(", bx, ", ", -bz, ", ", by + h * 0.5, "))\n");
            format(out, "obj = bpy.context.active_object; obj.scale = (1.0, ", d / max(0.01, w), ", 1.0); obj.data.materials.append(cur_mat); created.append(obj)\n");
        } else if cmd == "torus" || cmd == "sdf_torus" {
            let cx = read_f(line, pos, 0.0); let cy = read_f(line, pos, 0.0); let cz = read_f(line, pos, 0.0);
            let mr = read_f(line, pos, 0.4); let tr = read_f(line, pos, 0.1);
            format(out, "bpy.ops.mesh.primitive_torus_add(major_radius=", mr, ", minor_radius=", tr, ", location=(", cx, ", ", -cz, ", ", cy, "))\n");
            out.append("obj = bpy.context.active_object; obj.data.materials.append(cur_mat); created.append(obj)\n");
        }
    }
    out.append("\nprint(f'GooseForge built {len(created)} editable Blender parts!')\n");
    return out;
}
