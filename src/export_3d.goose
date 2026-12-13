// Pure-Goose 3D Exporters & Game Engine Profiles (Unity, Unreal Engine, Blender):
// - glTF 2.0 Binary (.glb) with Positions, Normals, UVs, Vertex Colors, AND Embedded PBR PNG Textures!
// - Wavefront .obj + .mtl (with PBR texture links)
// - Autodesk ASCII FBX 7.4 (.fbx) directly readable by Unity, Unreal Engine, and Blender
// - Engine Profiles:
//     * Unity   : Y-up, meters, pivot Y=0, Unity MaskMap (R=Metallic, G=AO, A=Smoothness), Auto-LOD
//     * Unreal  : Z-up, centimeters (100x), SM_/T_* naming, Unreal ORM (R=AO, G=Roughness, B=Metallic), Auto-LOD
//     * Blender : Z-up, meters, GLB/OBJ + editable Blender .py script + PBR maps
namespace export_3d;

import std;
import math;
import vec;
import os;
import binary;
import src.img_io;
import src.noise_2d;
import src.mesh;
import src.g3d;
import src.brain;

let ENGINE_GENERIC: i32 = 0;
let ENGINE_UNITY: i32 = 1;
let ENGINE_UNREAL: i32 = 2;
let ENGINE_BLENDER: i32 = 3;

fn parse_engine(name: const u8[:]) -> i32 {
    var low: u8[>..] = [];
    low.append(name);
    to_lower(low[..]);
    if low[..] == "unity" { return ENGINE_UNITY; }
    if low[..] == "unreal" || low[..] == "ue" || low[..] == "ue5" { return ENGINE_UNREAL; }
    if low[..] == "blender" { return ENGINE_BLENDER; }
    return ENGINE_GENERIC;
}

fn engine_name(eng: i32) -> const u8[:] {
    if eng == ENGINE_UNITY { return "unity"; }
    if eng == ENGINE_UNREAL { return "unreal"; }
    if eng == ENGINE_BLENDER { return "blender"; }
    return "generic";
}

// Convert a mesh copy into target engine coordinate space & units
fn convert_for_engine(
    src_verts: const mesh::Vert[:],
    eng: i32,
    out_verts: mesh::Vert[>..]&
) {
    out_verts.resize(0);
    for v in src_verts {
        var nv = v;
        if eng == ENGINE_UNREAL {
            // Y-up meters -> Z-up centimeters (100x)
            nv.pos = float3 { v.pos.x * 100.0, -v.pos.z * 100.0, v.pos.y * 100.0 };
            nv.normal = float3 { v.normal.x, -v.normal.z, v.normal.y };
        } else if eng == ENGINE_BLENDER {
            // Y-up meters -> Z-up meters
            nv.pos = float3 { v.pos.x, -v.pos.z, v.pos.y };
            nv.normal = float3 { v.normal.x, -v.normal.z, v.normal.y };
        }
        out_verts.push(nv);
    }
}

fn pad4_zeros(buf: u8[>..]&) {
    while (buf.len % 4) != 0 { buf.push(0); }
}

fn pad4_spaces(buf: u8[>..]&) {
    while (buf.len % 4) != 0 { buf.push(' '); }
}

// --- Pure-Goose glTF 2.0 Binary (.glb) with Embedded PBR PNG Textures ---
fn write_glb(
    path: const u8[:],
    verts: const mesh::Vert[:],
    indices: const u32[:],
    metallic: f32,
    roughness: f32,
    embed_pbr: bool,
    albedo_png: const u8[:],
    normal_png: const u8[:],
    orm_png: const u8[:]
) -> bool {
    if verts.len == 0 || indices.len == 0 { return false; }

    let lo, hi = mesh::bounds(verts);

    // Build BIN chunk: POS (12B*V) | NORM (12B*V) | UV (8B*V) | COL (4B*V) | IDX (4B*I) | optional PNGs
    var bin: u8[>..] = [];

    let pos_off = bin.len;
    for v in verts {
        binary::write_f32le(bin, v.pos.x);
        binary::write_f32le(bin, v.pos.y);
        binary::write_f32le(bin, v.pos.z);
    }
    let pos_len = bin.len - pos_off;

    let norm_off = bin.len;
    for v in verts {
        binary::write_f32le(bin, v.normal.x);
        binary::write_f32le(bin, v.normal.y);
        binary::write_f32le(bin, v.normal.z);
    }
    let norm_len = bin.len - norm_off;

    let uv_off = bin.len;
    for v in verts {
        binary::write_f32le(bin, v.uv.x);
        binary::write_f32le(bin, v.uv.y);
    }
    let uv_len = bin.len - uv_off;

    let col_off = bin.len;
    for v in verts {
        bin.push(v.color[0]);
        bin.push(v.color[1]);
        bin.push(v.color[2]);
        bin.push(v.color[3]);
    }
    let col_len = bin.len - col_off;

    let idx_off = bin.len;
    for idx in indices {
        binary::write_u32le(bin, idx);
    }
    let idx_len = bin.len - idx_off;

    let has_tex = embed_pbr && albedo_png.len > 0 && normal_png.len > 0 && orm_png.len > 0;
    var alb_off: i64 = 0; var alb_len: i64 = 0;
    var nrm_off: i64 = 0; var nrm_len: i64 = 0;
    var orm_off: i64 = 0; var orm_len: i64 = 0;

    if has_tex {
        pad4_zeros(bin);
        alb_off = bin.len; bin.append(albedo_png); alb_len = albedo_png.len;
        pad4_zeros(bin);
        nrm_off = bin.len; bin.append(normal_png); nrm_len = normal_png.len;
        pad4_zeros(bin);
        orm_off = bin.len; bin.append(orm_png); orm_len = orm_png.len;
    }
    pad4_zeros(bin);

    // Build glTF 2.0 JSON chunk
    var js: u8[>..] = [];
    js.append("{\"asset\":{\"version\":\"2.0\",\"generator\":\"GooseForge Pure-Goose Engine\"},");
    js.append("\"scene\":0,\"scenes\":[{\"nodes\":[0]}],\"nodes\":[{\"mesh\":0}],");

    // Material
    if has_tex {
        format(js, "\"materials\":[{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0},\"metallicRoughnessTexture\":{\"index\":2},\"metallicFactor\":",
               metallic, ",\"roughnessFactor\":", roughness,
               "},\"normalTexture\":{\"index\":1},\"occlusionTexture\":{\"index\":2}}],");
        js.append("\"textures\":[{\"source\":0},{\"source\":1},{\"source\":2}],");
        js.append("\"images\":[{\"bufferView\":5,\"mimeType\":\"image/png\"},{\"bufferView\":6,\"mimeType\":\"image/png\"},{\"bufferView\":7,\"mimeType\":\"image/png\"}],");
    } else {
        format(js, "\"materials\":[{\"pbrMetallicRoughness\":{\"baseColorFactor\":[1,1,1,1],\"metallicFactor\":",
               metallic, ",\"roughnessFactor\":", roughness, "}}],");
    }

    js.append("\"meshes\":[{\"primitives\":[{\"attributes\":{\"POSITION\":0,\"NORMAL\":1,\"TEXCOORD_0\":2,\"COLOR_0\":3},\"indices\":4,\"material\":0}]}],");
    format(js, "\"buffers\":[{\"byteLength\":", bin.len, "}],");

    // BufferViews
    format(js, "\"bufferViews\":[",
        "{\"buffer\":0,\"byteOffset\":", pos_off, ",\"byteLength\":", pos_len, ",\"target\":34962},",
        "{\"buffer\":0,\"byteOffset\":", norm_off, ",\"byteLength\":", norm_len, ",\"target\":34962},",
        "{\"buffer\":0,\"byteOffset\":", uv_off, ",\"byteLength\":", uv_len, ",\"target\":34962},",
        "{\"buffer\":0,\"byteOffset\":", col_off, ",\"byteLength\":", col_len, ",\"target\":34962},",
        "{\"buffer\":0,\"byteOffset\":", idx_off, ",\"byteLength\":", idx_len, ",\"target\":34963}");
    if has_tex {
        format(js,
            ",{\"buffer\":0,\"byteOffset\":", alb_off, ",\"byteLength\":", alb_len, "}",
            ",{\"buffer\":0,\"byteOffset\":", nrm_off, ",\"byteLength\":", nrm_len, "}",
            ",{\"buffer\":0,\"byteOffset\":", orm_off, ",\"byteLength\":", orm_len, "}");
    }
    js.append("],");

    // Accessors
    format(js, "\"accessors\":[",
        "{\"bufferView\":0,\"componentType\":5126,\"count\":", verts.len, ",\"type\":\"VEC3\",\"min\":[",
        lo.x, ",", lo.y, ",", lo.z, "],\"max\":[", hi.x, ",", hi.y, ",", hi.z, "]},",
        "{\"bufferView\":1,\"componentType\":5126,\"count\":", verts.len, ",\"type\":\"VEC3\"},",
        "{\"bufferView\":2,\"componentType\":5126,\"count\":", verts.len, ",\"type\":\"VEC2\"},",
        "{\"bufferView\":3,\"componentType\":5121,\"normalized\":true,\"count\":", verts.len, ",\"type\":\"VEC4\"},",
        "{\"bufferView\":4,\"componentType\":5125,\"count\":", indices.len, ",\"type\":\"SCALAR\"}]}");
    pad4_spaces(js);

    let total_len = (12 + 8 + js.len + 8 + bin.len) as! u32;
    var glb: u8[>..] = [];
    binary::write_u32le(glb, 0x46546C67); // "glTF"
    binary::write_u32le(glb, 2);          // version 2
    binary::write_u32le(glb, total_len);
    binary::write_u32le(glb, js.len as! u32);
    binary::write_u32le(glb, 0x4E4F534A); // "JSON"
    glb.append(js[..]);
    binary::write_u32le(glb, bin.len as! u32);
    binary::write_u32le(glb, 0x004E4942); // "BIN\0"
    glb.append(bin[..]);

    return write_file(path, glb);
}

// --- Wavefront .OBJ + .MTL Exporter ---
fn write_obj_and_mtl(
    obj_path: const u8[:],
    mtl_path: const u8[:],
    mtl_filename: const u8[:],
    asset_name: const u8[:],
    albedo_file: const u8[:],
    normal_file: const u8[:],
    verts: const mesh::Vert[:],
    indices: const u32[:]
) -> bool {
    var obj: u8[>..] = [];
    format(obj, "# Exported by GooseForge (100% Pure Goose)\n");
    if mtl_filename.len > 0 {
        format(obj, "mtllib ", mtl_filename, "\n");
    }
    format(obj, "o ", asset_name, "\n");
    for v in verts {
        format(obj, "v ", v.pos.x, " ", v.pos.y, " ", v.pos.z, " ",
               (v.color[0] as f32) / 255.0, " ", (v.color[1] as f32) / 255.0, " ", (v.color[2] as f32) / 255.0, "\n");
    }
    for v in verts {
        format(obj, "vt ", v.uv.x, " ", v.uv.y, "\n");
    }
    for v in verts {
        format(obj, "vn ", v.normal.x, " ", v.normal.y, " ", v.normal.z, "\n");
    }
    if mtl_filename.len > 0 {
        obj.append("usemtl GF_Material\n");
    }
    var i: i64 = 0;
    while i + 2 < indices.len {
        let a = indices[i] + 1;
        let b = indices[i + 1] + 1;
        let c = indices[i + 2] + 1;
        format(obj, "f ", a, "/", a, "/", a, " ", b, "/", b, "/", b, " ", c, "/", c, "/", c, "\n");
        i += 3;
    }

    var ok = write_file(obj_path, obj);
    if mtl_path.len > 0 {
        var mtl: u8[>..] = [];
        mtl.append("# GooseForge PBR Material\nnewmtl GF_Material\nKa 0.15 0.15 0.15\nKd 1.0 1.0 1.0\nKs 0.25 0.25 0.25\nNs 64.0\nd 1.0\n");
        if albedo_file.len > 0 { format(mtl, "map_Kd ", albedo_file, "\n"); }
        if normal_file.len > 0 { format(mtl, "map_Bump ", normal_file, "\n"); }
        ok = ok && write_file(mtl_path, mtl);
    }
    return ok;
}

// --- Pure-Goose Autodesk ASCII FBX 7.4 Exporter (Unity, Unreal Engine & Blender native import!) ---
fn write_ascii_fbx(
    path: const u8[:],
    asset_name: const u8[:],
    eng: i32,
    verts: const mesh::Vert[:],
    indices: const u32[:]
) -> bool {
    if verts.len == 0 || indices.len == 0 { return false; }
    var out: u8[>..] = [];
    let up_axis = if eng == ENGINE_UNREAL || eng == ENGINE_BLENDER { 2 } else { 1 };
    let unit_scale = if eng == ENGINE_UNREAL { 1.0 } else { 100.0 };

    out.append("; FBX 7.4.0 project file — Generated by GooseForge (Pure Goose)\n");
    out.append("FBXHeaderExtension:  {\n");
    out.append("    FBXHeaderVersion: 1003\n");
    out.append("    FBXVersion: 7400\n");
    out.append("    Creator: \"GooseForge Pure-Goose 3D Engine\"\n");
    out.append("}\n\n");
    out.append("GlobalSettings:  {\n");
    out.append("    Version: 1000\n");
    out.append("    Properties70:  {\n");
    format(out, "        P: \"UpAxis\", \"int\", \"Integer\", \"\",", up_axis, "\n");
    out.append("        P: \"UpAxisSign\", \"int\", \"Integer\", \"\",1\n");
    format(out, "        P: \"UnitScaleFactor\", \"double\", \"Number\", \"\",", unit_scale, "\n");
    out.append("    }\n}\n\n");

    out.append("Objects:  {\n");
    format(out, "    Geometry: 100001, \"Geometry::", asset_name, "_Mesh\", \"Mesh\" {\n");
    format(out, "        Vertices: *", verts.len * 3, " {\n            a: ");
    for i in verts.len {
        if i > 0 { out.append(","); }
        format(out, verts[i].pos.x, ",", verts[i].pos.y, ",", verts[i].pos.z);
    }
    out.append("\n        }\n");

    // PolygonVertexIndex: last vertex of each triangle is bitwise-negated (-(idx+1))
    format(out, "        PolygonVertexIndex: *", indices.len, " {\n            a: ");
    var k: i64 = 0;
    while k + 2 < indices.len {
        if k > 0 { out.append(","); }
        let a = indices[k] as i64;
        let b = indices[k + 1] as i64;
        let c = -((indices[k + 2] as i64) + 1);
        format(out, a, ",", b, ",", c);
        k += 3;
    }
    out.append("\n        }\n");

    // Per-vertex Normals
    out.append("        LayerElementNormal: 0 {\n");
    out.append("            Version: 101\n");
    out.append("            Name: \"\"\n");
    out.append("            MappingInformationType: \"ByVertice\"\n");
    out.append("            ReferenceInformationType: \"Direct\"\n");
    format(out, "            Normals: *", verts.len * 3, " {\n                a: ");
    for i in verts.len {
        if i > 0 { out.append(","); }
        format(out, verts[i].normal.x, ",", verts[i].normal.y, ",", verts[i].normal.z);
    }
    out.append("\n            }\n        }\n");

    // Per-vertex UVs
    out.append("        LayerElementUV: 0 {\n");
    out.append("            Version: 101\n");
    out.append("            Name: \"UVMap\"\n");
    out.append("            MappingInformationType: \"ByVertice\"\n");
    out.append("            ReferenceInformationType: \"Direct\"\n");
    format(out, "            UV: *", verts.len * 2, " {\n                a: ");
    for i in verts.len {
        if i > 0 { out.append(","); }
        format(out, verts[i].uv.x, ",", verts[i].uv.y);
    }
    out.append("\n            }\n        }\n");

    // Layer definition
    out.append("        Layer: 0 {\n");
    out.append("            Version: 100\n");
    out.append("            LayerElement:  {\n                Type: \"LayerElementNormal\"\n                TypedIndex: 0\n            }\n");
    out.append("            LayerElement:  {\n                Type: \"LayerElementUV\"\n                TypedIndex: 0\n            }\n");
    out.append("        }\n");
    out.append("    }\n");

    format(out, "    Model: 200001, \"Model::", asset_name, "\", \"Mesh\" {\n");
    out.append("        Version: 232\n");
    out.append("        Properties70:  {\n");
    out.append("            P: \"Lcl Translation\", \"Lcl Translation\", \"\", \"A\",0,0,0\n");
    out.append("            P: \"Lcl Rotation\", \"Lcl Rotation\", \"\", \"A\",0,0,0\n");
    out.append("            P: \"Lcl Scaling\", \"Lcl Scaling\", \"\", \"A\",1,1,1\n");
    out.append("        }\n");
    out.append("        Shading: T\n");
    out.append("        Culling: \"CullingOff\"\n");
    out.append("    }\n");
    out.append("}\n\n");

    out.append("Connections:  {\n");
    out.append("    C: \"OO\",200001,0\n");
    out.append("    C: \"OO\",100001,200001\n");
    out.append("}\n");

    return write_file(path, out);
}

// --- Full Engine-Aware Export Orchestrator (PBR Bake + Auto-LOD0/1/2 + GLB/OBJ/FBX/Blender.py) ---

struct ExportStats {
    lod0_verts: i64,
    lod0_tris: i64,
    lod1_tris: i64,
    lod2_tris: i64,
    files_written: i32,
}

fn ensure_dir_tree(path: const u8[:]) {
    var acc: u8[>..] = [];
    for i in path.len {
        let ch = path[i];
        if ch == '/' && acc.len > 0 {
            make_dir(acc[..]);
        }
        acc.push(ch);
    }
    if acc.len > 0 { make_dir(acc[..]); }
}

fn export_3d_package(
    out_dir: const u8[:],
    raw_name: const u8[:],
    eng: i32,
    plan: brain::AssetPlan,
    g3d_script: const u8[:],
    verts: const mesh::Vert[:],
    indices: const u32[:],
    with_lods: bool,
    with_pbr: bool,
    pbr_size: i32 = 128
) -> ExportStats {
    ensure_dir_tree(out_dir);

    // Unreal naming prefix SM_ / T_
    var mesh_name: u8[>..] = [];
    if eng == ENGINE_UNREAL { mesh_name.append("SM_"); }
    mesh_name.append(raw_name);

    var tex_prefix: u8[>..] = [];
    if eng == ENGINE_UNREAL { tex_prefix.append("T_"); }
    tex_prefix.append(raw_name);

    var stats = ExportStats {
        lod0_verts: verts.len,
        lod0_tris: indices.len / 3,
        lod1_tris: 0,
        lod2_tris: 0,
        files_written: 0,
    };

    // 1. Bake PBR Texture Pack
    var alb_png: u8[>..] = [];
    var nrm_png: u8[>..] = [];
    var orm_png: u8[>..] = [];
    var alb_name: u8[>..] = [];
    var nrm_name: u8[>..] = [];

    if with_pbr {
        let sz = clamp(pbr_size, 64, 512);
        var albedo = img_io::new_image(sz, sz);
        var normal = img_io::new_image(sz, sz);
        var rough = img_io::new_image(sz, sz);
        var metal = img_io::new_image(sz, sz);
        var ao = img_io::new_image(sz, sz);

        let pp = noise_2d::PbrParams {
            mat_kind: plan.mat_kind,
            size: sz,
            seed: plan.seed,
            base_color: plan.primary,
            accent_color: plan.secondary,
            roughness_base: plan.roughness,
            metallic_base: plan.metallic,
            bump_strength: 2.2,
        };
        noise_2d::generate_pbr_maps(pp, albedo, normal, rough, metal, ao);

        let orm = noise_2d::pack_unreal_orm(ao, rough, metal);
        img_io::encode_png(albedo, alb_png);
        img_io::encode_png(normal, nrm_png);
        img_io::encode_png(orm, orm_png);

        let suf_d = if eng == ENGINE_UNREAL { "_D.png" } else { "_albedo.png" };
        let suf_n = if eng == ENGINE_UNREAL { "_N.png" } else { "_normal.png" };
        format(alb_name, tex_prefix, suf_d);
        format(nrm_name, tex_prefix, suf_n);

        if write_file(str(out_dir, "/", alb_name), alb_png) { stats.files_written++; }
        if write_file(str(out_dir, "/", nrm_name), nrm_png) { stats.files_written++; }
        if write_file(str(out_dir, "/", tex_prefix, "_ORM.png"), orm_png) { stats.files_written++; }

        if eng == ENGINE_UNITY {
            let maskmap = noise_2d::pack_unity_maskmap(metal, ao, rough);
            if img_io::save_png(maskmap, str(out_dir, "/", tex_prefix, "_MaskMap.png")) { stats.files_written++; }
        }
    }

    // 2. Export LOD0 (GLB always Y-up per glTF spec, OBJ & FBX converted to Engine Space!)
    let glb_path = str(out_dir, "/", mesh_name, ".glb");
    if write_glb(glb_path, verts, indices, plan.metallic, plan.roughness, with_pbr, alb_png[..], nrm_png[..], orm_png[..]) {
        stats.files_written++;
    }

    var eng_verts: mesh::Vert[>..] = [];
    convert_for_engine(verts, eng, eng_verts);

    let obj_path = str(out_dir, "/", mesh_name, ".obj");
    let mtl_fname = str(mesh_name, ".mtl");
    let mtl_path = str(out_dir, "/", mtl_fname);
    if write_obj_and_mtl(obj_path, mtl_path, mtl_fname, mesh_name[..], alb_name[..], nrm_name[..], eng_verts[..], indices) {
        stats.files_written += 2;
    }

    let fbx_path = str(out_dir, "/", mesh_name, ".fbx");
    if write_ascii_fbx(fbx_path, mesh_name[..], eng, eng_verts[..], indices) {
        stats.files_written++;
    }

    // 3. Export editable .g3d & Blender .py if script exists
    if g3d_script.len > 0 {
        if write_file(str(out_dir, "/", raw_name, ".g3d"), g3d_script) { stats.files_written++; }
        let bpy_src = g3d::export_blender_py(g3d_script, raw_name);
        if write_file(str(out_dir, "/", raw_name, "_blender.py"), bpy_src) { stats.files_written++; }
    }

    // 4. Auto-LOD1 (50%) and LOD2 (25%)
    if with_lods && indices.len > 90 {
        var l1v: mesh::Vert[>..] = [];
        var l1i: u32[>..] = [];
        mesh::decimate_lod(verts, indices, 0.50, l1v, l1i);
        stats.lod1_tris = l1i.len / 3;
        if l1i.len > 0 {
            if write_glb(str(out_dir, "/", mesh_name, "_LOD1.glb"), l1v[..], l1i[..], plan.metallic, plan.roughness, false, alb_png[..0], nrm_png[..0], orm_png[..0]) {
                stats.files_written++;
            }
            var l1_eng: mesh::Vert[>..] = [];
            convert_for_engine(l1v[..], eng, l1_eng);
            if write_ascii_fbx(str(out_dir, "/", mesh_name, "_LOD1.fbx"), str(mesh_name, "_LOD1"), eng, l1_eng[..], l1i[..]) {
                stats.files_written++;
            }
        }

        var l2v: mesh::Vert[>..] = [];
        var l2i: u32[>..] = [];
        mesh::decimate_lod(verts, indices, 0.25, l2v, l2i);
        stats.lod2_tris = l2i.len / 3;
        if l2i.len > 0 {
            if write_glb(str(out_dir, "/", mesh_name, "_LOD2.glb"), l2v[..], l2i[..], plan.metallic, plan.roughness, false, alb_png[..0], nrm_png[..0], orm_png[..0]) {
                stats.files_written++;
            }
            var l2_eng: mesh::Vert[>..] = [];
            convert_for_engine(l2v[..], eng, l2_eng);
            if write_ascii_fbx(str(out_dir, "/", mesh_name, "_LOD2.fbx"), str(mesh_name, "_LOD2"), eng, l2_eng[..], l2i[..]) {
                stats.files_written++;
            }
        }
    }

    // 5. Write JSON metadata sidecar
    var meta: u8[>..] = [];
    format(meta, "{\n",
        "  \"name\": \"", raw_name, "\",\n",
        "  \"mesh_name\": \"", mesh_name, "\",\n",
        "  \"engine_profile\": \"", engine_name(eng), "\",\n",
        "  \"archetype\": \"", brain::archetype_name(plan.archetype), "\",\n",
        "  \"ai_confidence\": ", plan.confidence, ",\n",
        "  \"lod0_vertices\": ", stats.lod0_verts, ",\n",
        "  \"lod0_triangles\": ", stats.lod0_tris, ",\n",
        "  \"lod1_triangles\": ", stats.lod1_tris, ",\n",
        "  \"lod2_triangles\": ", stats.lod2_tris, ",\n",
        "  \"pbr_embedded\": ", with_pbr, ",\n",
        "  \"files_written\": ", stats.files_written, "\n",
        "}\n");
    write_file(str(out_dir, "/", raw_name, ".meta.json"), meta);
    return stats;
}
