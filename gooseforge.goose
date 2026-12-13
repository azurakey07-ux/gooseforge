// GooseForge — 100% Pure-Goose Own-AI 2D & 3D Asset Generator (CLI + Native Desktop Studio)
// Zero external AI, zero API keys, zero Python runtime, <60MB RAM!
//
// Build native binary:
//   goose build gooseforge.goose
// Run directly:
//   ./gooseforge --help
//   ./gooseforge gui

import std;
import math;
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
import src.batch;
import src.gui;

let VERSION = "0.1.0";
let DEFAULT_BRAIN_PATH = "gooseforge.gbrain";

fn print_help() {
    print("GooseForge v", VERSION, " — 100% Pure-Goose Own-AI 2D & 3D Asset Engine (CLI + Native GUI)");
    print("Zero external AI | Zero API keys | Unity, Unreal Engine & Blender Ready\n");
    print("Usage: gooseforge <command> [options]\n");
    print("Commands:");
    print("  gen2d <prompt>       Generate 2D asset (sprite, pixel_art, tileset, texture PBR, ui_icon SVG, badge, pattern, spritesheet)");
    print("  gen3d <prompt>       Generate 3D asset via Own Neuro-Symbolic AI -> .g3d Dual-Engine + PBR + Auto-LOD");
    print("  script <file.g3d>    Build 3D model from a parametric/SDF .g3d script (+ export Blender .py)");
    print("  img3d <image>        Tri-Mode Pure-Goose Image-to-3D (depth AI MLP | multiview hull | bevel extrude)");
    print("  batch <pack.yaml>    Generate a full batch of 2D/3D/UI assets + batch_report.json");
    print("  teach <phrase> <cls> Teach the Own Goose AI Brain a new ID/EN prompt mapping and update .gbrain");
    print("  train-depth [epochs] Self-supervised re-training of the Own Depth MLP for Image-to-3D");
    print("  evolve <prompt> [n]  Generate N evolutionary style variants (2D+3D) and update StyleGenome");
    print("  presets              List all 2D/3D/UI presets, archetypes, and Engine Export Profiles");
    print("  gui                  Launch Native Desktop Studio GUI (SDL3 GPU 3D Viewport + Nuklear)");
    print("\nCommon Options:");
    print("  --name <name>        Output asset base name");
    print("  --preset <preset>    2D/3D preset override (sprite, pixel_art, tileset, texture, ui_icon, badge, pattern, spritesheet, low_poly, weapon_3d, building_3d, isometric_3d)");
    print("  --engine <profile>   Target engine profile: generic | unity | unreal | blender");
    print("  --out <dir>          Output directory (default: ./output)");
    print("  --size <px>          2D / PBR texture resolution (default: 256)");
    print("  --svg                Also vectorize 2D output to clean .svg");
    print("  --no-lods            Skip LOD1/LOD2 generation");
    print("  --no-pbr             Skip PBR texture baking");
    print("  --mode <mode>        For img3d: depth | extrude | hull");
    print("  --side <img2>        Side-view image for img3d --mode hull");
    print("  --top <img3>         Optional top-view image for img3d --mode hull");
    print("  --brain <path>       Custom .gbrain weights file (default: gooseforge.gbrain)");
}

fn print_presets() {
    print("=== GooseForge Presets & Archetypes (100% Pure Goose) ===");
    print("2D Game Presets : sprite, pixel_art, tileset, texture (PBR pack), spritesheet (+ JSON atlas)");
    print("UI/Design       : ui_icon (PNG+SVG), badge, pattern, isometric_3d");
    print("3D Game Presets : low_poly, prop_3d, weapon_3d, building_3d, character_3d");
    print("Image-to-3D     : depth (SfS + Own Depth MLP), hull (Multi-View Carving), extrude (Crisp Bevel)");
    print("Engine Profiles : generic | unity (MaskMap, Y-up m) | unreal (SM_/T_, ORM, Z-up cm, LOD) | blender (Z-up, .py)");
    print("\nOwn AI Archetypes (for `teach`):");
    var line: u8[>..] = [];
    for i: i32 in brain::NUM_ARCHETYPES {
        if i > 0 { line.append(", "); }
        line.append(brain::archetype_name(i));
    }
    print("  ", line);
}

fn slugify(s: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    for b in s {
        if out.len >= 32 { break; }
        if (b >= 'a' && b <= 'z') || (b >= '0' && b <= '9') {
            out.push(b);
        } else if b >= 'A' && b <= 'Z' {
            out.push(b + 32);
        } else if out.len > 0 && out[out.len - 1] != '_' {
            out.push('_');
        }
    }
    if out.len == 0 { out.append("asset"); }
    return out;
}

fn find_flag(argv: u8[:][:], flag: const u8[:]) -> bool {
    for a in argv { if a == flag { return true; } }
    return false;
}

fn find_opt(argv: u8[:][:], flag: const u8[:], def: const u8[:]) -> const u8[:] {
    for i in 0..argv.len - 1 {
        if argv[i] == flag { return argv[i + 1]; }
    }
    return def;
}

fn find_opt_int(argv: u8[:][:], flag: const u8[:], def: i32) -> i32 {
    let raw = find_opt(argv, flag, "");
    if raw.len == 0 { return def; }
    let v, ok = parse_int(raw);
    if !ok { return def; }
    return v as! i32;
}

fn main() {
    let argv = args();
    if argv.len < 2 || argv[1] == "--help" || argv[1] == "-h" || argv[1] == "help" {
        print_help();
        return;
    }

    let cmd = argv[1];
    if cmd == "presets" {
        print_presets();
        return;
    }

    let brain_path = find_opt(argv[..], "--brain", DEFAULT_BRAIN_PATH);
    var intent_net = neural::mlp_new(1, 1, 1, 1);
    var depth_net = neural::mlp_new(1, 1, 1, 1);
    var style = brain::StyleGenome {};
    let loaded = brain::init_or_load_brain(brain_path, intent_net, depth_net, style);
    if !loaded {
        print("[GooseForge AI] Trained & initialized starter brain -> ", brain_path);
    }

    let out_root = find_opt(argv[..], "--out", "output");
    let eng_str = find_opt(argv[..], "--engine", "generic");
    let eng = export_3d::parse_engine(eng_str);
    let preset_ovr = find_opt(argv[..], "--preset", "");
    let size = find_opt_int(argv[..], "--size", 256);
    let with_lods = !find_flag(argv[..], "--no-lods");
    let with_pbr = !find_flag(argv[..], "--no-pbr");
    let want_svg = find_flag(argv[..], "--svg");

    if cmd == "gui" {
        gui::run_studio(brain_path, intent_net, depth_net, style);
        return;
    }

    if cmd == "teach" {
        if argv.len < 4 {
            print("Usage: gooseforge teach \"<phrase>\" <archetype>");
            return;
        }
        let phrase = argv[2];
        let cls, ok = brain::parse_archetype(argv[3]);
        if !ok {
            print("Unknown archetype: ", argv[3], ". Run `gooseforge presets` to see valid archetypes.");
            return;
        }
        let loss = brain::teach_intent(intent_net, phrase, cls, 50);
        let saved = brain::save_gbrain(brain_path, intent_net, depth_net, style);
        print("[GooseForge AI] Taught '", phrase, "' -> ", brain::archetype_name(cls),
              " (loss=", loss, ", saved=", saved, ")");
        return;
    }

    if cmd == "train-depth" {
        var epochs: i32 = 30;
        if argv.len >= 3 {
            let v, ok = parse_int(argv[2]);
            if ok { epochs = clamp(v as! i32, 5, 200); }
        }
        let loss = brain::train_depth_self_supervised(depth_net, epochs, random_seed());
        let saved = brain::save_gbrain(brain_path, intent_net, depth_net, style);
        print("[GooseForge AI] Self-supervised Depth MLP trained (", epochs, " epochs, MSE loss=", loss, ", saved=", saved, ")");
        return;
    }

    if cmd == "gen2d" {
        if argv.len < 3 { print("Usage: gooseforge gen2d \"<prompt>\" [options]"); return; }
        let prompt = argv[2];
        let name_opt = find_opt(argv[..], "--name", "");
        let name_buf = if name_opt.len > 0 { str(name_opt) } else { slugify(prompt) };
        let name = name_buf[..];

        let plan = brain::plan_from_prompt(intent_net, style, prompt, false, preset_ovr);
        let rec = brain::plan_to_recipe_2d(plan, prompt, size);
        let out_dir = str(out_root, "/2d/", name);
        export_3d::ensure_dir_tree(out_dir);

        print("[GooseForge AI 2D] Prompt -> archetype=", brain::archetype_name(plan.archetype),
              " (conf=", plan.confidence, ")");

        if rec.preset == gen_2d::PRESET_TEXTURE {
            let sz = clamp(size, 64, 512);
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
            img_io::save_png(alb, str(out_dir, "/", name, "_albedo.png"));
            img_io::save_png(nrm, str(out_dir, "/", name, "_normal.png"));
            img_io::save_png(rgh, str(out_dir, "/", name, "_roughness.png"));
            img_io::save_png(met, str(out_dir, "/", name, "_metallic.png"));
            img_io::save_png(ao,  str(out_dir, "/", name, "_ao.png"));
            img_io::save_png(orm, str(out_dir, "/", name, "_ORM.png"));
            img_io::save_png(maskmap, str(out_dir, "/", name, "_MaskMap.png"));
            print("Saved full PBR texture pack (Albedo/Normal/Roughness/Metallic/AO/ORM/MaskMap) -> ", out_dir);
        } else if rec.preset == gen_2d::PRESET_SPRITESHEET {
            gen_2d::generate_spritesheet_and_atlas(
                rec, name,
                str(out_dir, "/", name, "_sheet.png"),
                str(out_dir, "/", name, "_atlas.json"),
                4
            );
            print("Saved 4-frame spritesheet + JSON atlas -> ", out_dir);
        } else {
            let img = gen_2d::render_2d_asset(rec);
            let png_path = str(out_dir, "/", name, ".png");
            img_io::save_png(img, png_path);
            print("Saved 2D PNG -> ", png_path);
            if want_svg || plan.want_svg {
                let svg_path = str(out_dir, "/", name, ".svg");
                img_io::save_svg_from_image(img, svg_path, 48);
                print("Saved 2D SVG -> ", svg_path);
            }
        }
        return;
    }

    if cmd == "gen3d" {
        if argv.len < 3 { print("Usage: gooseforge gen3d \"<prompt>\" [options]"); return; }
        let prompt = argv[2];
        let name_opt = find_opt(argv[..], "--name", "");
        let name_buf = if name_opt.len > 0 { str(name_opt) } else { slugify(prompt) };
        let name = name_buf[..];

        let plan = brain::plan_from_prompt(intent_net, style, prompt, true, preset_ovr);
        let script = g3d::generate_script_from_plan(plan);
        var verts: mesh::Vert[>..] = [];
        var indices: u32[>..] = [];
        g3d::evaluate(script[..], verts, indices);
        mesh::normalize_and_ground(verts, 1.8);

        let out_dir = str(out_root, "/3d/", name);
        let st = export_3d::export_3d_package(
            out_dir, name, eng, plan, script[..], verts[..], indices[..],
            with_lods, with_pbr, min(size, 256)
        );
        print("[GooseForge AI 3D] archetype=", brain::archetype_name(plan.archetype),
              " (conf=", plan.confidence, ") | engine=", export_3d::engine_name(eng));
        print("  LOD0: ", st.lod0_verts, " verts, ", st.lod0_tris, " tris | LOD1: ", st.lod1_tris,
              " tris | LOD2: ", st.lod2_tris, " tris");
        print("  Exported ", st.files_written, " files (GLB/OBJ/MTL/FBX/PBR/.g3d/Blender .py) -> ", out_dir);
        return;
    }

    if cmd == "script" {
        if argv.len < 3 { print("Usage: gooseforge script <file.g3d> [options]"); return; }
        let path = argv[2];
        var script: u8[>..] = [];
        if !read_file(path, script) {
            print("Error: cannot read .g3d script: ", path);
            return;
        }
        let name_opt = find_opt(argv[..], "--name", "");
        let name_buf = if name_opt.len > 0 { str(name_opt) } else { slugify(path) };
        let name = name_buf[..];

        var verts: mesh::Vert[>..] = [];
        var indices: u32[>..] = [];
        let cmds = g3d::evaluate(script[..], verts, indices);
        mesh::normalize_and_ground(verts, 1.8);
        let plan = brain::plan_from_prompt(intent_net, style, name, true, preset_ovr);
        let out_dir = str(out_root, "/script/", name);
        let st = export_3d::export_3d_package(
            out_dir, name, eng, plan, script[..], verts[..], indices[..],
            with_lods, with_pbr, min(size, 256)
        );
        print("[GooseForge Script-to-3D] Executed ", cmds, " .g3d commands -> ", st.lod0_verts, " verts, ", st.lod0_tris, " tris");
        print("  Exported ", st.files_written, " files -> ", out_dir);
        return;
    }

    if cmd == "img3d" {
        if argv.len < 3 { print("Usage: gooseforge img3d <front.png> [--mode depth|extrude|hull] [--side side.png] [options]"); return; }
        let front_path = argv[2];
        let front_img, ok = img_io::load_image(front_path);
        if !ok {
            print("Error: cannot decode image: ", front_path);
            return;
        }
        let mode = find_opt(argv[..], "--mode", "depth");
        let name_opt = find_opt(argv[..], "--name", "");
        let name_buf = if name_opt.len > 0 { str(name_opt) } else { slugify(front_path) };
        let name = name_buf[..];

        var verts: mesh::Vert[>..] = [];
        var indices: u32[>..] = [];

        if mode == "extrude" || mode == "bevel" {
            img2mesh::crisp_bevel_extrude_to_3d(front_img, 48, 0.25, 3.0, verts, indices);
        } else if mode == "hull" || mode == "multiview" {
            let side_path = find_opt(argv[..], "--side", "");
            var side_img = img_io::clone_image(front_img);
            if side_path.len > 0 {
                let s_im, sok = img_io::load_image(side_path);
                if sok { side_img = img_io::clone_image(s_im); }
            }
            let top_path = find_opt(argv[..], "--top", "");
            var has_top = false;
            var top_img = img_io::new_image(4, 4);
            if top_path.len > 0 {
                let t_im, tok = img_io::load_image(top_path);
                if tok { top_img = img_io::clone_image(t_im); has_top = true; }
            }
            img2mesh::multiview_hull_to_3d(front_img, side_img, has_top, top_img, 24, verts, indices);
        } else {
            img2mesh::single_image_depth_to_3d(front_img, depth_net, 48, 0.48, verts, indices);
        }

        let plan = brain::plan_from_prompt(intent_net, style, name, true, "");
        let out_dir = str(out_root, "/img3d/", name);
        let st = export_3d::export_3d_package(
            out_dir, name, eng, plan, "", verts[..], indices[..],
            with_lods, with_pbr, 128
        );
        print("[GooseForge Image-to-3D] mode=", mode, " -> ", st.lod0_verts, " verts, ", st.lod0_tris, " tris");
        print("  Exported ", st.files_written, " files -> ", out_dir);
        return;
    }

    if cmd == "evolve" {
        if argv.len < 3 { print("Usage: gooseforge evolve \"<prompt>\" [variants]"); return; }
        let prompt = argv[2];
        var count: i32 = 4;
        if argv.len >= 4 {
            let v, ok = parse_int(argv[3]);
            if ok { count = clamp(v as! i32, 2, 8); }
        }
        let base_name = slugify(prompt);
        let out_dir = str(out_root, "/evolve/", base_name);
        export_3d::ensure_dir_tree(out_dir);

        let seed_base = random_seed();
        var chosen = style;
        for i: i32 in count {
            let g = brain::mutate_genome(style, i + 1, seed_base);
            if i == 0 { chosen = g; }
            let plan = brain::plan_from_prompt(intent_net, g, prompt, true, preset_ovr);
            let script = g3d::generate_script_from_plan(plan);
            var verts: mesh::Vert[>..] = [];
            var indices: u32[>..] = [];
            g3d::evaluate(script[..], verts, indices);
            mesh::normalize_and_ground(verts, 1.8);
            let vname = str(base_name, "_v", i + 1);
            let vdir = str(out_dir, "/", vname);
            export_3d::export_3d_package(vdir, vname, eng, plan, script[..], verts[..], indices[..], false, false, 128);
            let im2d = gen_2d::render_2d_asset(brain::plan_to_recipe_2d(plan, prompt, 128));
            img_io::save_png(im2d, str(vdir, "/", vname, "_2d.png"));
            print("  Variant #", i + 1, " (gen ", g.generation, ", bevel=", g.bevel, ", scale_y=", g.scale_y, ") -> ", vdir);
        }
        style = chosen;
        brain::save_gbrain(brain_path, intent_net, depth_net, style);
        print("[GooseForge AI Evolve] Generated ", count, " variants & updated StyleGenome in ", brain_path);
        return;
    }

    if cmd == "batch" {
        if argv.len < 3 { print("Usage: gooseforge batch <pack.yaml> [--out dir]"); return; }
        let out_ovr = find_opt(argv[..], "--out", "");
        let ok_cnt, fail_cnt = batch::run_batch_file(argv[2], out_ovr, intent_net, depth_net, style);
        print("[GooseForge Batch] Complete: ", ok_cnt, " succeeded, ", fail_cnt, " failed.");
        return;
    }

    print("Unknown command: ", cmd, "\nRun `gooseforge --help` for usage.");
}
