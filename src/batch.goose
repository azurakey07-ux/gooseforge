// Pure-Goose Batch Manifest Parser & Runner (YAML-subset for 2D, 3D, Script-to-3D, Image-to-3D).
namespace batch;

import std;
import os;
import src.img_io;
import src.noise_2d;
import src.gen_2d;
import src.neural;
import src.brain;
import src.mesh;
import src.g3d;
import src.img2mesh;
import src.export_3d;

struct BatchJob {
    name: u8[..64],
    kind: u8[..16],    // "2d" | "3d" | "script" | "image3d"
    prompt: u8[..192],
    preset: u8[..32],
    engine: u8[..16],  // "unity" | "unreal" | "blender" | "generic"
    input_path: u8[..128],
    size: i32,
    lods: bool,
    pbr: bool,
    svg: bool,
    spritesheet: bool,
}

fn new_job() -> BatchJob {
    return BatchJob {
        name: [], kind: [], prompt: [], preset: [], engine: [], input_path: [],
        size: 256, lods: true, pbr: true, svg: false, spritesheet: false,
    };
}

fn strip_quotes(s: const u8[:]) -> const u8[:] {
    let t = trim(s);
    if t.len >= 2 && ((t[0] == '"' && t[t.len - 1] == '"') || (t[0] == '\'' && t[t.len - 1] == '\'')) {
        return t[1..t.len - 1];
    }
    return t;
}

fn parse_manifest(text: const u8[:], out_dir_out: u8[>..]&, jobs: BatchJob[>..]&) {
    jobs.resize(0);
    var cur = new_job();
    var has_cur = false;

    var pos: i64 = 0;
    let n = text.len;
    while pos < n {
        var end = pos;
        while end < n && text[end] != '\n' { end++; }
        let raw_line = trim(text[pos..end]);
        pos = end + 1;

        if raw_line.len == 0 || raw_line[0] == '#' { continue; }

        var line = raw_line;
        if starts_with(line, "- ") {
            if has_cur && cur.name.len > 0 { jobs.push(cur); }
            cur = new_job();
            has_cur = true;
            line = trim(line[2..]);
        }

        let key_raw, val_raw, ok = split_once(line, ':');
        if !ok { continue; }
        let key = trim(key_raw);
        let val = strip_quotes(val_raw);

        if key == "output_dir" && !has_cur {
            out_dir_out.resize(0);
            out_dir_out.append(val);
            continue;
        }
        if key == "jobs" { continue; }
        if !has_cur { continue; }

        if key == "name" { cur.name.resize(0); cur.name.append(val); }
        else if key == "type" || key == "kind" { cur.kind.resize(0); cur.kind.append(val); }
        else if key == "prompt" { cur.prompt.resize(0); cur.prompt.append(val); }
        else if key == "preset" { cur.preset.resize(0); cur.preset.append(val); }
        else if key == "engine" { cur.engine.resize(0); cur.engine.append(val); }
        else if key == "input" || key == "script" || key == "image" { cur.input_path.resize(0); cur.input_path.append(val); }
        else if key == "size" { let iv, iok = parse_int(val); if iok { cur.size = iv as! i32; } }
        else if key == "lods" { cur.lods = (val == "true" || val == "1"); }
        else if key == "pbr" { cur.pbr = (val == "true" || val == "1"); }
        else if key == "svg" { cur.svg = (val == "true" || val == "1"); }
        else if key == "spritesheet" { cur.spritesheet = (val == "true" || val == "1"); }
    }
    if has_cur && cur.name.len > 0 { jobs.push(cur); }
}

fn run_batch_file(
    manifest_path: const u8[:],
    out_override: const u8[:],
    intent_net: const neural::Mlp&,
    depth_net: const neural::Mlp&,
    style: brain::StyleGenome
) -> i32, i32 {
    var text: u8[>..] = [];
    if !read_file(manifest_path, text) {
        print("Error: cannot read batch file: ", manifest_path);
        return 0, 1;
    }

    var out_dir: u8[>..] = [];
    out_dir.append("output/batch");
    var jobs: BatchJob[>..] = [];
    parse_manifest(text[..], out_dir, jobs);
    if out_override.len > 0 {
        out_dir.resize(0);
        out_dir.append(out_override);
    }
    export_3d::ensure_dir_tree(out_dir[..]);

    var ok_cnt: i32 = 0;
    var fail_cnt: i32 = 0;
    var report: u8[>..] = [];
    format(report, "{\n  \"manifest\": \"", manifest_path, "\",\n  \"total\": ", jobs.len, ",\n  \"items\": [\n");

    for ji in jobs.len {
        let j = jobs[ji];
        let name = j.name[..];
        let kind = if j.kind.len > 0 { j.kind[..] } else { "3d" };
        let eng = export_3d::parse_engine(j.engine[..]);
        let job_dir = str(out_dir, "/", name);
        export_3d::ensure_dir_tree(job_dir);
        var ok = false;

        if kind == "2d" {
            let plan = brain::plan_from_prompt(intent_net, style, j.prompt[..], false, j.preset[..]);
            let rec = brain::plan_to_recipe_2d(plan, j.prompt[..], j.size);
            if rec.preset == gen_2d::PRESET_TEXTURE {
                let sz = clamp(j.size, 64, 512);
                var alb = img_io::new_image(sz, sz);
                var nrm = img_io::new_image(sz, sz);
                var rgh = img_io::new_image(sz, sz);
                var met = img_io::new_image(sz, sz);
                var ao  = img_io::new_image(sz, sz);
                noise_2d::generate_pbr_maps(noise_2d::PbrParams {
                    mat_kind: rec.mat_kind, size: sz, seed: rec.seed,
                    base_color: rec.primary, accent_color: rec.secondary,
                    roughness_base: rec.roughness, metallic_base: rec.metallic, bump_strength: 2.2,
                }, alb, nrm, rgh, met, ao);
                let orm = noise_2d::pack_unreal_orm(ao, rgh, met);
                let maskmap = noise_2d::pack_unity_maskmap(met, ao, rgh);
                ok = img_io::save_png(alb, str(job_dir, "/", name, "_albedo.png"))
                  && img_io::save_png(nrm, str(job_dir, "/", name, "_normal.png"))
                  && img_io::save_png(orm, str(job_dir, "/", name, "_ORM.png"))
                  && img_io::save_png(maskmap, str(job_dir, "/", name, "_MaskMap.png"));
            } else if j.spritesheet || rec.preset == gen_2d::PRESET_SPRITESHEET {
                ok = gen_2d::generate_spritesheet_and_atlas(
                    rec, name,
                    str(job_dir, "/", name, "_sheet.png"),
                    str(job_dir, "/", name, "_atlas.json"),
                    4
                );
            } else {
                let im = gen_2d::render_2d_asset(rec);
                ok = img_io::save_png(im, str(job_dir, "/", name, ".png"));
                if j.svg || plan.want_svg {
                    img_io::save_svg_from_image(im, str(job_dir, "/", name, ".svg"), 48);
                }
            }
        } else if kind == "script" {
            var script_txt: u8[>..] = [];
            if read_file(j.input_path[..], script_txt) {
                var verts: mesh::Vert[>..] = [];
                var indices: u32[>..] = [];
                g3d::evaluate(script_txt[..], verts, indices);
                mesh::normalize_and_ground(verts, 1.8);
                let plan = brain::plan_from_prompt(intent_net, style, j.prompt[..], true, j.preset[..]);
                let st = export_3d::export_3d_package(job_dir, name, eng, plan, script_txt[..], verts[..], indices[..], j.lods, j.pbr, 128);
                ok = st.files_written > 0;
            }
        } else if kind == "image3d" {
            let im, iok = img_io::load_image(j.input_path[..]);
            if iok {
                var verts: mesh::Vert[>..] = [];
                var indices: u32[>..] = [];
                if j.preset[..] == "extrude" {
                    img2mesh::crisp_bevel_extrude_to_3d(im, 48, 0.25, 3.0, verts, indices);
                } else {
                    img2mesh::single_image_depth_to_3d(im, depth_net, 48, 0.45, verts, indices);
                }
                let plan = brain::plan_from_prompt(intent_net, style, j.prompt[..], true, "");
                let st = export_3d::export_3d_package(job_dir, name, eng, plan, "", verts[..], indices[..], j.lods, j.pbr, 128);
                ok = st.files_written > 0;
            }
        } else {
            // Prompt-to-3D via Own Neuro-Symbolic Brain -> .g3d Dual-Engine
            let plan = brain::plan_from_prompt(intent_net, style, j.prompt[..], true, j.preset[..]);
            let script_txt = g3d::generate_script_from_plan(plan);
            var verts: mesh::Vert[>..] = [];
            var indices: u32[>..] = [];
            g3d::evaluate(script_txt[..], verts, indices);
            mesh::normalize_and_ground(verts, 1.8);
            let st = export_3d::export_3d_package(job_dir, name, eng, plan, script_txt[..], verts[..], indices[..], j.lods, j.pbr, 128);
            ok = st.files_written > 0;
        }

        if ok {
            ok_cnt++;
            print("  [OK]   ", name, " (", kind, " -> ", export_3d::engine_name(eng), ")");
        } else {
            fail_cnt++;
            print("  [FAIL] ", name, " (", kind, ")");
        }
        format(report, "    { \"name\": \"", name, "\", \"kind\": \"", kind, "\", \"engine\": \"",
               export_3d::engine_name(eng), "\", \"ok\": ", ok, " }");
        if ji + 1 < jobs.len { report.append(","); }
        report.append("\n");
    }

    format(report, "  ],\n  \"succeeded\": ", ok_cnt, ",\n  \"failed\": ", fail_cnt, "\n}\n");
    write_file(str(out_dir, "/batch_report.json"), report);
    return ok_cnt, fail_cnt;
}
