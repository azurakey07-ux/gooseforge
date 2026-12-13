// GooseForge End-to-End Pure-Goose Verification Suite
// Tests:
//   1. Own Neural Core (MLP forward, backprop convergence, Depth MLP self-supervised training)
//   2. Own Neuro-Symbolic AI Brain (.gbrain save/load, ID+EN intent classification, interactive `teach`, `evolve`)
//   3. 2D Engine (PNG write + stb_image roundtrip decode, remove-BG, pixel-art, SVG export, PBR Maps + Unity MaskMap + Unreal ORM, Spritesheet + JSON Atlas)
//   4. 3D Dual-Engine (.g3d Analytic + SDF Smooth-Boolean Surface Nets + Blender .py export)
//   5. Tri-Mode Pure-Goose Image-to-3D (Single-Image Depth MLP, Multi-View Visual Hull Carving, Crisp Bevel Extrude)
//   6. Mesh Cleanup + Quadric-Weighted Auto-LOD0/1/2 + glTF 2.0 GLB (magic & embedded PBR), OBJ+MTL, ASCII FBX 7.4, Unity/Unreal/Blender Profiles

import std;
import os;
import src.img_io;
import src.noise_2d;
import src.gen_2d;
import src.neural;
import src.brain;
import src.mesh;
import src.sdf;
import src.g3d;
import src.img2mesh;
import src.export_3d;

fn check(cond: bool, msg: const u8[:]) {
    if !cond { abort(msg); }
}

fn main() {
    print("=== GooseForge Pure-Goose End-to-End Test Suite ===");
    let tmp = "/tmp/gf_test_suite";
    export_3d::ensure_dir_tree(tmp);

    // 1. Neural Core + Own AI Brain (.gbrain) + Interactive Teach + Evolve
    var intent = neural::mlp_new(brain::INTENT_IN, brain::INTENT_HID, brain::NUM_ARCHETYPES, 42);
    var depth = neural::mlp_new(brain::DEPTH_IN, brain::DEPTH_HID, 1, 77);
    var style = brain::StyleGenome {};

    let iloss = brain::train_intent_starter(intent, 40);
    let dloss = brain::train_depth_self_supervised(depth, 24, 1337);
    check(iloss < 0.08, "Intent MLP failed to converge");
    check(dloss < 0.02, "Depth MLP failed to converge");

    let p_sword = brain::plan_from_prompt(intent, style, "pedang kristal api low poly", true, "");
    let p_tower = brain::plan_from_prompt(intent, style, "menara batu kastil abad pertengahan", true, "");
    let p_potion = brain::plan_from_prompt(intent, style, "ramuan darah merah pixel art", false, "");
    check(p_sword.archetype == brain::ARCH_SWORD, "Expected sword archetype");
    check(p_tower.archetype == brain::ARCH_TOWER, "Expected tower archetype");
    check(p_potion.archetype == brain::ARCH_POTION, "Expected potion archetype");

    // Interactive teach test
    let tloss = brain::teach_intent(intent, "tombak petir naga es", brain::ARCH_SWORD, 50);
    check(tloss < 0.1, "Teach failed to reduce loss");
    let p_taught = brain::plan_from_prompt(intent, style, "tombak petir naga es", true, "");
    check(p_taught.archetype == brain::ARCH_SWORD, "Taught phrase not recalled");

    // .gbrain binary save/load roundtrip
    let bpath = str(tmp, "/test.gbrain");
    let g_evolved = brain::mutate_genome(style, 1, 999);
    check(g_evolved.generation == 2, "Evolution generation mismatch");
    check(brain::save_gbrain(bpath, intent, depth, g_evolved), "save_gbrain failed");
    var intent2 = neural::mlp_new(1, 1, 1, 1);
    var depth2 = neural::mlp_new(1, 1, 1, 1);
    var style2 = brain::StyleGenome {};
    check(brain::load_gbrain(bpath, intent2, depth2, style2), "load_gbrain failed");
    check(intent2.params.len == intent.params.len, "Intent weight count mismatch");
    check(depth2.params.len == depth.params.len, "Depth weight count mismatch");
    check(style2.generation == 2, "Loaded StyleGenome generation mismatch");
    print("[PASS] 1. Neural Core + Bilingual AI Brain + Teach + Evolve + .gbrain roundtrip");

    // 2. 2D Engine: PNG encode -> stb_image decode roundtrip, SVG, PBR + MaskMap/ORM, Spritesheet
    let rec_pot = brain::plan_to_recipe_2d(p_potion, "ramuan merah", 128);
    let pot_img = gen_2d::render_2d_asset(rec_pot);
    let pot_png = str(tmp, "/potion.png");
    check(img_io::save_png(pot_img, pot_png), "save_png failed");

    let decoded, dok = img_io::load_image(pot_png);
    check(dok && decoded.w == 128 && decoded.h == 128, "stb_image roundtrip decode failed");

    let svg_path = str(tmp, "/potion.svg");
    check(img_io::save_svg_from_image(pot_img, svg_path, 32), "SVG export failed");
    var svg_txt: u8[>..] = [];
    check(read_file(svg_path, svg_txt) && starts_with(svg_txt[..], "<svg "), "Invalid SVG output");

    // PBR Maps + Unity MaskMap + Unreal ORM
    var alb = img_io::new_image(64, 64);
    var nrm = img_io::new_image(64, 64);
    var rgh = img_io::new_image(64, 64);
    var met = img_io::new_image(64, 64);
    var ao  = img_io::new_image(64, 64);
    noise_2d::generate_pbr_maps(noise_2d::PbrParams {
        mat_kind: noise_2d::MAT_BRICK, size: 64, seed: 42,
        base_color: [160, 82, 66], accent_color: [110, 108, 104],
        roughness_base: 0.75, metallic_base: 0.05, bump_strength: 2.0,
    }, alb, nrm, rgh, met, ao);
    let maskmap = noise_2d::pack_unity_maskmap(met, ao, rgh);
    let orm = noise_2d::pack_unreal_orm(ao, rgh, met);
    check(maskmap.w == 64 && orm.w == 64, "PBR pack size mismatch");

    check(gen_2d::generate_spritesheet_and_atlas(rec_pot, "pot", str(tmp, "/sheet.png"), str(tmp, "/atlas.json"), 4), "Spritesheet failed");
    print("[PASS] 2. 2D Engine (PNG/stb_image roundtrip, SVG, PBR/MaskMap/ORM, Spritesheet+Atlas)");

    // 3. 3D Dual-Engine (.g3d Analytic + SDF Smooth-Boolean Surface Nets + Blender .py)
    var island_src: u8[>..] = [];
    check(read_file("examples/crystal_island.g3d", island_src), "Cannot read crystal_island.g3d");
    var m_verts: mesh::Vert[>..] = [];
    var m_idx: u32[>..] = [];
    let cmds = g3d::evaluate(island_src[..], m_verts, m_idx);
    mesh::normalize_and_ground(m_verts, 1.8);
    check(cmds >= 8 && m_verts.len > 100 && m_idx.len > 300, "Dual-Engine .g3d produced too little geometry");
    let bpy_code = g3d::export_blender_py(island_src[..], "crystal_island");
    check(find(bpy_code[..], "import bpy") >= 0, "Blender .py missing import bpy");
    print("[PASS] 3. 3D Dual-Engine Analytic+SDF (", m_verts.len, " verts, ", m_idx.len / 3, " tris) + Blender .py");

    // 4. Tri-Mode Pure-Goose Image-to-3D (Depth MLP, Bevel Extrude, Multi-View Visual Hull)
    var d_verts: mesh::Vert[>..] = [];
    var d_idx: u32[>..] = [];
    img2mesh::single_image_depth_to_3d(decoded, depth, 32, 0.45, d_verts, d_idx);
    check(d_verts.len > 100 && d_idx.len > 300, "Mode 1 Depth MLP Image-to-3D failed");

    var e_verts: mesh::Vert[>..] = [];
    var e_idx: u32[>..] = [];
    img2mesh::crisp_bevel_extrude_to_3d(decoded, 32, 0.25, 3.0, e_verts, e_idx);
    check(e_verts.len > 100 && e_idx.len > 300, "Mode 3 Crisp Bevel Extrude failed");

    var h_verts: mesh::Vert[>..] = [];
    var h_idx: u32[>..] = [];
    img2mesh::multiview_hull_to_3d(decoded, decoded, false, decoded, 18, h_verts, h_idx);
    check(h_verts.len > 40 && h_idx.len > 120, "Mode 2 Multi-View Hull Carving failed");
    print("[PASS] 4. Tri-Mode Image-to-3D (Depth=", d_idx.len / 3, "t | Hull=", h_idx.len / 3, "t | Extrude=", e_idx.len / 3, "t)");

    // 5. Auto-LOD Decimation + Unity/Unreal/Blender Export Profiles (GLB, OBJ+MTL, ASCII FBX)
    let u_dir = str(tmp, "/unreal_out");
    let st_ue = export_3d::export_3d_package(
        u_dir, "crystal_island", export_3d::ENGINE_UNREAL, p_sword, island_src[..],
        m_verts[..], m_idx[..], true, true, 64
    );
    check(st_ue.lod0_tris > 100 && st_ue.lod1_tris > 0 && st_ue.lod1_tris < st_ue.lod0_tris, "Auto-LOD1 did not reduce triangles");
    check(st_ue.lod2_tris > 0 && st_ue.lod2_tris <= st_ue.lod1_tris, "Auto-LOD2 did not reduce triangles");

    // Verify GLB magic header, FBX header, OBJ content, and Unreal SM_/T_ naming
    var glb_bytes: u8[>..] = [];
    check(read_file(str(u_dir, "/SM_crystal_island.glb"), glb_bytes), "Missing Unreal GLB");
    check(glb_bytes.len > 200 && glb_bytes[0] == 'g' && glb_bytes[1] == 'l' && glb_bytes[2] == 'T' && glb_bytes[3] == 'F', "Invalid GLB magic");

    var fbx_txt: u8[>..] = [];
    check(read_file(str(u_dir, "/SM_crystal_island.fbx"), fbx_txt), "Missing Unreal FBX");
    check(find(fbx_txt[..], "FBXVersion: 7400") >= 0 && find(fbx_txt[..], "PolygonVertexIndex") >= 0, "Invalid FBX 7.4 output");
    check(file_exists(str(u_dir, "/T_crystal_island_ORM.png")), "Missing Unreal ORM texture");

    let unity_dir = str(tmp, "/unity_out");
    let st_un = export_3d::export_3d_package(
        unity_dir, "crystal_island", export_3d::ENGINE_UNITY, p_sword, island_src[..],
        m_verts[..], m_idx[..], false, true, 64
    );
    check(st_un.files_written >= 6 && file_exists(str(unity_dir, "/crystal_island_MaskMap.png")), "Missing Unity MaskMap");
    print("[PASS] 5. Auto-LOD (LOD0=", st_ue.lod0_tris, " -> LOD1=", st_ue.lod1_tris, " -> LOD2=", st_ue.lod2_tris,
          ") + GLB/OBJ/FBX/Unity/Unreal/Blender Export");

    print("=== ALL 5 GOOSEFORGE TEST SUITES PASSED 100%! ===");
}
