// GooseForge Native Desktop Studio GUI — 100% Pure Goose (SDL3 GPU via `gfx` + Nuklear via `ui`).
// Ultra-lightweight (~30-60 MB RAM, instant startup on 8GB RAM laptops):
//   - Real-time 3D Orbit/Zoom Viewport (Solid 3-point studio lit, Wireframe, Clay mode)
//   - Prompt-to-3D & Prompt-to-2D powered by Own Neuro-Symbolic Goose AI (.gbrain)
//   - Live Script-to-3D (.g3d) loader & reload
//   - Tri-Mode Image-to-3D (Depth MLP / Bevel Extrude)
//   - Live 2D Preview Panel (Sprites, Pixel Art, Tilesets, PBR Albedo/Normal, Icons)
//   - Interactive AI Brain Panel (Teach new prompt -> archetype, Evolve StyleGenome, Train Depth MLP)
//   - 1-Click Engine Export (Unity / Unreal Engine / Blender + Auto-LOD + PBR + Blender .py)
namespace gui;

import std;
import math;
import vec;
import os;
import gfx;
import ui;
import src.img_io;
import src.noise_2d;
import src.gen_2d;
import src.neural;
import src.brain;
import src.mesh;
import src.g3d;
import src.img2mesh;
import src.export_3d;

let STUDIO_FONT: const u8[:] = embed_file("../assets/Roboto-Regular.ttf");

// GPU vertex struct matching mesh::Vert layout (pos, normal, uv, color)
struct GpuTransform {
    model: gfx::mat4,
    view_proj: gfx::mat4,
    params: float4, // x = clay_mode (0/1), y = metallic, z = roughness, w = time
}

fn upload_gpu_mesh(
    verts: const mesh::Vert[:],
    indices: const u32[:],
    vb: gfx::Buffer&,
    ib: gfx::Buffer&,
    idx_count: i64&
) {
    if vb.id != 0 { gfx::release(vb); vb = gfx::Buffer { 0 }; }
    if ib.id != 0 { gfx::release(ib); ib = gfx::Buffer { 0 }; }
    idx_count = 0;
    if verts.len == 0 || indices.len == 0 { return; }
    vb = gfx::vertex_buffer(bytes_of(verts));
    ib = gfx::index_buffer(bytes_of(indices));
    idx_count = indices.len;
}

fn upload_preview_2d(img: const img_io::Image&, tex: gfx::Texture&) {
    let preview = img_io::resize_nearest(img, 256, 256);
    if tex.id == 0 {
        tex = gfx::texture2d(256, 256);
    }
    gfx::update_texture(tex, preview.pixels[..]);
}

fn run_studio(
    brain_path: const u8[:],
    intent_net: neural::Mlp&,
    depth_net: neural::Mlp&,
    style: brain::StyleGenome&
) {
    guard gfx::open("GooseForge Studio — 100% Pure-Goose 2D & 3D AI Asset Engine", 1280, 780, gfx::WINDOW_RESIZABLE) else {
        write_stderr(str("GooseForge GUI error: ", gfx::error(), "\n"));
        write_stderr("Tip: On headless machines without a GPU display, use CLI commands (`gooseforge --help`).\n");
        return;
    }
    defer gfx::close();

    var ctx = ui::create_from_memory(STUDIO_FONT, 15.0);
    guard ctx.id != 0 else {
        write_stderr(str("GooseForge UI error: ", ui::error(), "\n"));
        return;
    }
    defer ui::destroy(ctx);

    // Clean modern dark studio palette
    var colors = ui::default_color_table();
    colors[ui::COLOR_WINDOW] = ui::rgba(24, 27, 35, 238);
    colors[ui::COLOR_HEADER] = ui::rgba(34, 40, 54, 255);
    colors[ui::COLOR_BORDER] = ui::rgba(58, 68, 88, 255);
    colors[ui::COLOR_BUTTON] = ui::rgba(52, 98, 178, 255);
    colors[ui::COLOR_BUTTON_HOVER] = ui::rgba(68, 122, 214, 255);
    colors[ui::COLOR_BUTTON_ACTIVE] = ui::rgba(42, 82, 156, 255);
    colors[ui::COLOR_TOGGLE_CURSOR] = ui::rgb(96, 220, 172);
    ui::style_from_table(ctx, colors);

    // 3-point studio lit vertex & fragment shaders (compiled by Goose to SPIR-V/MSL/HLSL!)
    let vs = embed_shader("vert", """
        layout(location = 0) in vec3 a_pos;
        layout(location = 1) in vec3 a_normal;
        layout(location = 2) in vec2 a_uv;
        layout(location = 3) in vec4 a_color;
        layout(set = 1, binding = 0) uniform GpuTransform {
            mat4 model;
            mat4 view_proj;
            vec4 params;
        };
        layout(location = 0) out vec3 v_normal;
        layout(location = 1) out vec4 v_color;
        layout(location = 2) out vec4 v_params;
        void main() {
            v_normal = normalize((model * vec4(a_normal, 0.0)).xyz);
            v_color = a_color;
            v_params = params;
            gl_Position = view_proj * model * vec4(a_pos, 1.0);
        }
    """);
    let fs = embed_shader("frag", """
        layout(location = 0) in vec3 v_normal;
        layout(location = 1) in vec4 v_color;
        layout(location = 2) in vec4 v_params;
        layout(location = 0) out vec4 result;
        void main() {
            vec3 n = normalize(v_normal);
            vec3 key_dir = normalize(vec3(0.55, 0.85, 0.65));
            vec3 fill_dir = normalize(vec3(-0.7, 0.2, 0.4));
            vec3 rim_dir = normalize(vec3(0.0, 0.4, -0.9));
            float key_l = max(dot(n, key_dir), 0.0);
            float fill_l = max(dot(n, fill_dir), 0.0) * 0.32;
            float rim_l = pow(max(dot(n, rim_dir), 0.0), 2.0) * 0.35;
            vec3 base = mix(v_color.rgb, vec3(0.78, 0.80, 0.84), v_params.x);
            vec3 lit = base * (0.22 + 0.78 * key_l + fill_l) + vec3(0.75, 0.88, 1.0) * rim_l;
            result = vec4(clamp(lit, 0.0, 1.0), 1.0);
        }
    """);

    var pdesc = gfx::PipelineDesc { cull: gfx::CULL_NONE, depth_test: true, depth_write: true };
    pdesc.formats[3] = gfx::VERTEX_UBYTE4_NORM;
    let solid_pipe = gfx::pipeline(vs, fs, pdesc);
    defer gfx::release(solid_pipe);

    var wdesc = pdesc;
    wdesc.wireframe = true;
    let wire_pipe = gfx::pipeline(vs, fs, wdesc);
    defer gfx::release(wire_pipe);

    // State buffers
    var prompt_buf: u8[..160] = [];
    prompt_buf.append("pedang kristal api low poly");
    var name_buf: u8[..48] = [];
    name_buf.append("studio_asset");
    var file_buf: u8[..128] = [];
    file_buf.append("examples/sword.g3d");
    var teach_buf: u8[..96] = [];
    teach_buf.append("tombak naga es");
    var teach_cls_buf: u8[..24] = [];
    teach_cls_buf.append("sword");
    var status_msg: u8[..160] = [];
    status_msg.append("Ready! Drag viewport to orbit, scroll to zoom.");

    var tab: i32 = 0;       // 0=Prompt, 1=Script/Img3D, 2=AI Brain
    var eng: i32 = export_3d::ENGINE_UNITY;
    var wireframe = false;
    var clay_mode = false;
    var auto_spin = true;
    var export_lods = true;
    var export_pbr = true;

    // Active 3D mesh + 2D preview image
    var cur_verts: mesh::Vert[>..] = [];
    var cur_indices: u32[>..] = [];
    var cur_script: u8[>..] = [];
    var cur_plan = brain::plan_from_prompt(intent_net, style, prompt_buf[..], true, "");
    cur_script = g3d::generate_script_from_plan(cur_plan);
    g3d::evaluate(cur_script[..], cur_verts, cur_indices);
    mesh::normalize_and_ground(cur_verts, 1.8);

    var vb = gfx::Buffer { 0 };
    var ib = gfx::Buffer { 0 };
    var idx_count: i64 = 0;
    upload_gpu_mesh(cur_verts[..], cur_indices[..], vb, ib, idx_count);
    defer { if vb.id != 0 { gfx::release(vb); } if ib.id != 0 { gfx::release(ib); } }

    var cur_2d = gen_2d::render_2d_asset(brain::plan_to_recipe_2d(cur_plan, prompt_buf[..], 256));
    var preview_tex = gfx::Texture { 0 };
    upload_preview_2d(cur_2d, preview_tex);
    defer { if preview_tex.id != 0 { gfx::release(preview_tex); } }

    // Camera orbit state
    var yaw: f32 = 0.55;
    var pitch: f32 = 0.30;
    var cam_dist: f32 = 3.2;

    let win_flags = ui::WINDOW_BORDER | ui::WINDOW_MOVABLE | ui::WINDOW_SCALABLE | ui::WINDOW_TITLE | ui::WINDOW_MINIMIZABLE;

    while gfx::frame() {
        if gfx::key_pressed("Escape") { break; }
        ui::input_from_gfx(ctx);

        // Orbit viewport when dragging outside Nuklear windows
        if !ui::window_is_any_hovered(ctx) {
            if gfx::mouse_down(gfx::MOUSE_LEFT) {
                let d = gfx::mouse_delta();
                yaw += d.x * 0.01;
                pitch = clamp(pitch + d.y * 0.01, -1.25, 1.25);
                auto_spin = false;
            }
            let wheel = gfx::mouse_wheel();
            if wheel != 0.0 {
                cam_dist = clamp(cam_dist - wheel * 0.25, 1.2, 8.0);
            }
        }
        if gfx::key_down("Left") { yaw -= 0.03; auto_spin = false; }
        if gfx::key_down("Right") { yaw += 0.03; auto_spin = false; }
        if gfx::key_down("Up") { pitch = clamp(pitch - 0.03, -1.25, 1.25); }
        if gfx::key_down("Down") { pitch = clamp(pitch + 0.03, -1.25, 1.25); }
        if auto_spin { yaw += 0.008; }

        // --- Left Control Panel ---
        if ui::begin(ctx, "GooseForge AI Studio", ui::rect(14, 14, 355, 745), win_flags) {
            ui::layout_row_dynamic(ctx, 26.0, 3);
            if ui::option_label(ctx, "Prompt AI", tab == 0) { tab = 0; }
            if ui::option_label(ctx, "Script/Img", tab == 1) { tab = 1; }
            if ui::option_label(ctx, "AI Brain", tab == 2) { tab = 2; }

            ui::layout_row_dynamic(ctx, 22.0, 1);
            ui::label(ctx, "Asset Name:", ui::TEXT_LEFT);
            ui::layout_row_dynamic(ctx, 26.0, 1);
            ui::edit_string(ctx, ui::EDIT_FIELD, name_buf, ui::FILTER_DEFAULT);

            if tab == 0 {
                ui::layout_row_dynamic(ctx, 22.0, 1);
                ui::label(ctx, "Prompt (ID / EN - 100% Own Goose AI):", ui::TEXT_LEFT);
                ui::layout_row_dynamic(ctx, 28.0, 1);
                ui::edit_string(ctx, ui::EDIT_FIELD, prompt_buf, ui::FILTER_DEFAULT);

                ui::layout_row_dynamic(ctx, 30.0, 2);
                if ui::button_label(ctx, "Generate 3D") {
                    cur_plan = brain::plan_from_prompt(intent_net, style, prompt_buf[..], true, "");
                    cur_script = g3d::generate_script_from_plan(cur_plan);
                    g3d::evaluate(cur_script[..], cur_verts, cur_indices);
                    mesh::normalize_and_ground(cur_verts, 1.8);
                    upload_gpu_mesh(cur_verts[..], cur_indices[..], vb, ib, idx_count);
                    status_msg.resize(0);
                    format(status_msg, "3D: ", brain::archetype_name(cur_plan.archetype), " (", cur_indices.len / 3, " tris)");
                }
                if ui::button_label(ctx, "Generate 2D") {
                    cur_plan = brain::plan_from_prompt(intent_net, style, prompt_buf[..], false, "");
                    cur_2d = gen_2d::render_2d_asset(brain::plan_to_recipe_2d(cur_plan, prompt_buf[..], 256));
                    upload_preview_2d(cur_2d, preview_tex);
                    status_msg.resize(0);
                    format(status_msg, "2D: ", brain::archetype_name(cur_plan.archetype), " ready!");
                }

                ui::layout_row_dynamic(ctx, 28.0, 2);
                if ui::button_label(ctx, "Evolve Style") {
                    style = brain::mutate_genome(style, style.generation + 1, random_seed());
                    cur_plan = brain::plan_from_prompt(intent_net, style, prompt_buf[..], true, "");
                    cur_script = g3d::generate_script_from_plan(cur_plan);
                    g3d::evaluate(cur_script[..], cur_verts, cur_indices);
                    mesh::normalize_and_ground(cur_verts, 1.8);
                    upload_gpu_mesh(cur_verts[..], cur_indices[..], vb, ib, idx_count);
                    cur_2d = gen_2d::render_2d_asset(brain::plan_to_recipe_2d(cur_plan, prompt_buf[..], 256));
                    upload_preview_2d(cur_2d, preview_tex);
                    status_msg.resize(0);
                    format(status_msg, "Evolved Style Gen #", style.generation);
                }
                if ui::button_label(ctx, "2D -> 3D Extrude") {
                    img2mesh::crisp_bevel_extrude_to_3d(cur_2d, 48, 0.25, 3.0, cur_verts, cur_indices);
                    cur_script.resize(0);
                    upload_gpu_mesh(cur_verts[..], cur_indices[..], vb, ib, idx_count);
                    status_msg.resize(0);
                    format(status_msg, "Extruded 2D->3D (", cur_indices.len / 3, " tris)");
                }
            } else if tab == 1 {
                ui::layout_row_dynamic(ctx, 22.0, 1);
                ui::label(ctx, "Path (.g3d script or .png/.jpg image):", ui::TEXT_LEFT);
                ui::layout_row_dynamic(ctx, 28.0, 1);
                ui::edit_string(ctx, ui::EDIT_FIELD, file_buf, ui::FILTER_DEFAULT);

                ui::layout_row_dynamic(ctx, 30.0, 1);
                if ui::button_label(ctx, "Load & Build .g3d Script") {
                    var txt: u8[>..] = [];
                    if read_file(file_buf[..], txt) {
                        cur_script.resize(0);
                        cur_script.append(txt[..]);
                        g3d::evaluate(cur_script[..], cur_verts, cur_indices);
                        mesh::normalize_and_ground(cur_verts, 1.8);
                        upload_gpu_mesh(cur_verts[..], cur_indices[..], vb, ib, idx_count);
                        status_msg.resize(0);
                        format(status_msg, "Loaded .g3d (", cur_indices.len / 3, " tris)");
                    } else {
                        status_msg.resize(0);
                        status_msg.append("File not found!");
                    }
                }
                ui::layout_row_dynamic(ctx, 30.0, 2);
                if ui::button_label(ctx, "Img->3D (Depth AI)") {
                    let im, ok = img_io::load_image(file_buf[..]);
                    if ok {
                        cur_2d = img_io::clone_image(im);
                        upload_preview_2d(cur_2d, preview_tex);
                        img2mesh::single_image_depth_to_3d(cur_2d, depth_net, 48, 0.45, cur_verts, cur_indices);
                        cur_script.resize(0);
                        upload_gpu_mesh(cur_verts[..], cur_indices[..], vb, ib, idx_count);
                        status_msg.resize(0);
                        format(status_msg, "Depth AI 3D: ", cur_indices.len / 3, " tris");
                    } else {
                        status_msg.resize(0);
                        status_msg.append("Cannot decode image!");
                    }
                }
                if ui::button_label(ctx, "Img->3D (Extrude)") {
                    let im, ok = img_io::load_image(file_buf[..]);
                    if ok {
                        cur_2d = img_io::clone_image(im);
                        upload_preview_2d(cur_2d, preview_tex);
                        img2mesh::crisp_bevel_extrude_to_3d(cur_2d, 48, 0.25, 3.0, cur_verts, cur_indices);
                        cur_script.resize(0);
                        upload_gpu_mesh(cur_verts[..], cur_indices[..], vb, ib, idx_count);
                        status_msg.resize(0);
                        format(status_msg, "Extrude 3D: ", cur_indices.len / 3, " tris");
                    } else {
                        status_msg.resize(0);
                        status_msg.append("Cannot decode image!");
                    }
                }
            } else {
                // AI Brain tab
                ui::layout_row_dynamic(ctx, 22.0, 1);
                ui::label(ctx, str("Intent MLP: ", intent_net.params.len, " weights | Depth MLP: ", depth_net.params.len), ui::TEXT_LEFT);
                ui::label(ctx, str("Style Gen #", style.generation, " | Last AI: ", brain::archetype_name(cur_plan.archetype)), ui::TEXT_LEFT);
                ui::label(ctx, "Teach New Phrase:", ui::TEXT_LEFT);
                ui::layout_row_dynamic(ctx, 26.0, 1);
                ui::edit_string(ctx, ui::EDIT_FIELD, teach_buf, ui::FILTER_DEFAULT);
                ui::label(ctx, "Target Archetype (sword/tower/tree/...):", ui::TEXT_LEFT);
                ui::edit_string(ctx, ui::EDIT_FIELD, teach_cls_buf, ui::FILTER_DEFAULT);

                ui::layout_row_dynamic(ctx, 28.0, 2);
                if ui::button_label(ctx, "Teach Brain") {
                    let cls, ok = brain::parse_archetype(teach_cls_buf[..]);
                    if ok {
                        let loss = brain::teach_intent(intent_net, teach_buf[..], cls, 45);
                        brain::save_gbrain(brain_path, intent_net, depth_net, style);
                        status_msg.resize(0);
                        format(status_msg, "Learned! loss=", loss);
                    } else {
                        status_msg.resize(0);
                        status_msg.append("Unknown archetype name!");
                    }
                }
                if ui::button_label(ctx, "Train Depth MLP") {
                    let loss = brain::train_depth_self_supervised(depth_net, 25, random_seed());
                    brain::save_gbrain(brain_path, intent_net, depth_net, style);
                    status_msg.resize(0);
                    format(status_msg, "Depth MLP trained! loss=", loss);
                }
            }

            // Viewport Controls
            ui::layout_row_dynamic(ctx, 22.0, 1);
            ui::label(ctx, "--- Viewport & Display ---", ui::TEXT_LEFT);
            ui::layout_row_dynamic(ctx, 24.0, 3);
            ui::checkbox_label(ctx, "Wireframe", wireframe);
            ui::checkbox_label(ctx, "Clay", clay_mode);
            ui::checkbox_label(ctx, "Spin", auto_spin);

            // Engine Export Section
            ui::layout_row_dynamic(ctx, 22.0, 1);
            ui::label(ctx, "--- Engine Export Profile ---", ui::TEXT_LEFT);
            ui::layout_row_dynamic(ctx, 24.0, 4);
            if ui::option_label(ctx, "Gen", eng == export_3d::ENGINE_GENERIC) { eng = export_3d::ENGINE_GENERIC; }
            if ui::option_label(ctx, "Unity", eng == export_3d::ENGINE_UNITY) { eng = export_3d::ENGINE_UNITY; }
            if ui::option_label(ctx, "Unreal", eng == export_3d::ENGINE_UNREAL) { eng = export_3d::ENGINE_UNREAL; }
            if ui::option_label(ctx, "Blndr", eng == export_3d::ENGINE_BLENDER) { eng = export_3d::ENGINE_BLENDER; }

            ui::layout_row_dynamic(ctx, 24.0, 2);
            ui::checkbox_label(ctx, "Auto-LOD0/1/2", export_lods);
            ui::checkbox_label(ctx, "Bake PBR Maps", export_pbr);

            ui::layout_row_dynamic(ctx, 32.0, 2);
            if ui::button_label(ctx, "Export 3D Pack") {
                let out_d = str("output/studio/", name_buf);
                let st = export_3d::export_3d_package(
                    out_d, name_buf[..], eng, cur_plan, cur_script[..],
                    cur_verts[..], cur_indices[..], export_lods, export_pbr, 128
                );
                status_msg.resize(0);
                format(status_msg, "Exported ", st.files_written, " files -> ", out_d);
            }
            if ui::button_label(ctx, "Export 2D + SVG") {
                let out_d = str("output/studio/", name_buf);
                export_3d::ensure_dir_tree(out_d);
                img_io::save_png(cur_2d, str(out_d, "/", name_buf, ".png"));
                img_io::save_svg_from_image(cur_2d, str(out_d, "/", name_buf, ".svg"), 48);
                status_msg.resize(0);
                format(status_msg, "Saved 2D PNG+SVG -> ", out_d);
            }

            // Stats & Status
            ui::layout_row_dynamic(ctx, 20.0, 1);
            ui::label(ctx, str("Mesh: ", cur_verts.len, " verts | ", cur_indices.len / 3, " tris"), ui::TEXT_LEFT);
            ui::label_wrap(ctx, status_msg[..]);
        }
        ui::end(ctx);

        // --- Right 2D Preview Window ---
        let sz = gfx::screen_size();
        let sw: f32 = sz.x;
        let sh: f32 = sz.y;
        let px_x: f32 = max(400.0 as f32, sw - 290.0);
        if ui::begin(ctx, "2D Asset Preview", ui::rect(px_x, 14.0, 276.0, 305.0), win_flags) {
            ui::layout_row_dynamic(ctx, 252.0, 1);
            ui::image(ctx, ui::texture_image(preview_tex));
        }
        ui::end(ctx);

        // --- Render 3D Viewport ---
        let aspect: f32 = max(0.1 as f32, sw / max(1.0 as f32, sh));
        let model = gfx::mul(
            gfx::rotate(float3 { 1.0, 0.0, 0.0 }, pitch),
            gfx::rotate(float3 { 0.0, 1.0, 0.0 }, yaw)
        );
        // Center model around Y = 0.85 for comfortable framing
        let view = gfx::look_at(float3 { 0.0, 1.05, cam_dist }, float3 { 0.0, 0.85, 0.0 }, float3 { 0.0, 1.0, 0.0 });
        let vp = gfx::mul(gfx::perspective(0.78, aspect, 0.05, 50.0), view);
        let u = GpuTransform {
            model: model,
            view_proj: vp,
            params: float4 { if clay_mode { 1.0 } else { 0.0 }, cur_plan.metallic, cur_plan.roughness, 0.0 },
        };

        gfx::begin_screen(float4 { 0.09, 0.10, 0.14, 1.0 });
        if idx_count > 0 && vb.id != 0 && ib.id != 0 {
            gfx::bind(if wireframe { wire_pipe } else { solid_pipe });
            gfx::bind_vertex_buffer(vb);
            gfx::bind_index_buffer(ib, 4);
            gfx::uniforms(gfx::VERTEX, 0, u);
            gfx::draw_indexed(idx_count);
        }
        gfx::end_pass();

        ui::render(ctx);
    }
}
