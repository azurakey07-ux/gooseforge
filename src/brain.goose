// Neuro-Symbolic GooseForge AI Brain (.gbrain) — 100% Pure Goose, Zero External AI!
// Combines:
//   1. Custom Neural Intent & Archetype Classifier MLP (ID + EN prompts -> 16 archetypes)
//   2. Custom Self-Supervised Depth Estimation MLP (8 pixel features -> 3D surface depth)
//   3. Evolutionary Style Genome (learns user visual preferences via `evolve`)
//   4. Interactive Teaching (`teach`) & Self-Supervised Training (`train-depth`)
//   5. Binary `.gbrain` save/load with integrity magic & version checks
namespace brain;

import std;
import math;
import os;
import binary;
import src.neural;
import src.noise_2d;
import src.gen_2d;

// Unified 16 semantic archetypes across 2D, 3D, and UI
let ARCH_SWORD: i32 = 0;
let ARCH_SHIELD: i32 = 1;
let ARCH_POTION: i32 = 2;
let ARCH_CRYSTAL: i32 = 3;
let ARCH_TREE: i32 = 4;
let ARCH_TOWER: i32 = 5;
let ARCH_HOUSE: i32 = 6;
let ARCH_CHEST: i32 = 7;
let ARCH_LANTERN: i32 = 8;
let ARCH_AXE: i32 = 9;
let ARCH_SLIME: i32 = 10;
let ARCH_KNIGHT: i32 = 11;
let ARCH_UI_ICON: i32 = 12;
let ARCH_ISOMETRIC: i32 = 13;
let ARCH_STONE_TEX: i32 = 14;
let ARCH_WOOD_TEX: i32 = 15;
let NUM_ARCHETYPES: i32 = 16;

let INTENT_IN: i32 = 64;
let INTENT_HID: i32 = 48;
let DEPTH_IN: i32 = 8;
let DEPTH_HID: i32 = 24;

// Evolutionary style genome persisted inside .gbrain
struct StyleGenome {
    vibrancy: f32 = 1.0,
    bevel: f32 = 0.25,
    metallic_bias: f32 = 0.15,
    roughness_bias: f32 = 0.55,
    detail: f32 = 0.65,
    scale_y: f32 = 1.0,
    pref_r: u8 = 72,
    pref_g: u8 = 162,
    pref_b: u8 = 235,
    generation: i32 = 1,
}

// Structured design plan produced by the Neuro-Symbolic Brain from any ID/EN prompt
struct AssetPlan {
    archetype: i32,
    confidence: f32,
    is_3d: bool,
    preset_2d: i32,
    mat_kind: i32,
    primary: u8[3],
    secondary: u8[3],
    accent: u8[3],
    metallic: f32,
    roughness: f32,
    bevel: f32,
    detail: f32,
    scale_y: f32,
    pixel_grid: i32,
    want_svg: bool,
    want_organic_sdf: bool,
    seed: u32,
}

fn archetype_name(id: i32) -> const u8[:] {
    if id == ARCH_SWORD { return "sword"; }
    if id == ARCH_SHIELD { return "shield"; }
    if id == ARCH_POTION { return "potion"; }
    if id == ARCH_CRYSTAL { return "crystal"; }
    if id == ARCH_TREE { return "tree"; }
    if id == ARCH_TOWER { return "tower"; }
    if id == ARCH_HOUSE { return "house"; }
    if id == ARCH_CHEST { return "chest"; }
    if id == ARCH_LANTERN { return "lantern"; }
    if id == ARCH_AXE { return "axe"; }
    if id == ARCH_SLIME { return "slime"; }
    if id == ARCH_KNIGHT { return "knight"; }
    if id == ARCH_UI_ICON { return "ui_icon"; }
    if id == ARCH_ISOMETRIC { return "isometric"; }
    if id == ARCH_STONE_TEX { return "stone_tex"; }
    return "wood_tex";
}

fn parse_archetype(name: const u8[:]) -> i32, bool {
    var low: u8[>..] = [];
    low.append(name);
    to_lower(low[..]);
    for i: i32 in NUM_ARCHETYPES {
        if low[..] == archetype_name(i) { return i, true; }
    }
    if low[..] == "pedang" || low[..] == "weapon" || low[..] == "blade" { return ARCH_SWORD, true; }
    if low[..] == "perisai" || low[..] == "badge" { return ARCH_SHIELD, true; }
    if low[..] == "ramuan" || low[..] == "bottle" { return ARCH_POTION, true; }
    if low[..] == "kristal" || low[..] == "gem" { return ARCH_CRYSTAL, true; }
    if low[..] == "pohon" || low[..] == "pine" { return ARCH_TREE, true; }
    if low[..] == "menara" || low[..] == "castle" { return ARCH_TOWER, true; }
    if low[..] == "rumah" || low[..] == "building" { return ARCH_HOUSE, true; }
    if low[..] == "peti" || low[..] == "crate" { return ARCH_CHEST, true; }
    if low[..] == "lentera" || low[..] == "lamp" { return ARCH_LANTERN, true; }
    if low[..] == "kapak" || low[..] == "hammer" { return ARCH_AXE, true; }
    if low[..] == "monster" || low[..] == "creature" { return ARCH_SLIME, true; }
    if low[..] == "ksatria" || low[..] == "hero" || low[..] == "character" { return ARCH_KNIGHT, true; }
    if low[..] == "icon" || low[..] == "ikon" || low[..] == "gear" { return ARCH_UI_ICON, true; }
    if low[..] == "ui_3d" || low[..] == "isometrik" { return ARCH_ISOMETRIC, true; }
    return 0, false;
}

// Bilingual curriculum sample
struct TrainSample {
    text: u8[..64],
    cls: i32,
}

fn push_sample(list: TrainSample[>..]&, txt: const u8[:], cls: i32) {
    var s = TrainSample { text: [], cls: cls };
    s.text.append(txt);
    list.push(s);
}

fn build_starter_curriculum(samples: TrainSample[>..]&) {
    // 0: Sword / Weapon
    push_sample(samples, "fantasy broadsword steel blade weapon", ARCH_SWORD);
    push_sample(samples, "pedang kristal api senjata ksatria", ARCH_SWORD);
    push_sample(samples, "katana dagger glowing runic sword", ARCH_SWORD);
    push_sample(samples, "pedang emas tajam low poly", ARCH_SWORD);
    // 1: Shield / Badge
    push_sample(samples, "medieval knight shield crest emblem badge", ARCH_SHIELD);
    push_sample(samples, "perisai naga emas lencana rank badge", ARCH_SHIELD);
    push_sample(samples, "iron tower shield heraldic medal", ARCH_SHIELD);
    // 2: Potion / Bottle
    push_sample(samples, "ruby red health potion bottle flask", ARCH_POTION);
    push_sample(samples, "ramuan darah mana biru botol kaca", ARCH_POTION);
    push_sample(samples, "alchemy elixir glowing magic bottle", ARCH_POTION);
    // 3: Crystal / Gem
    push_sample(samples, "glowing magic crystal cluster gem shard", ARCH_CRYSTAL);
    push_sample(samples, "kristal biru permata berlian energi", ARCH_CRYSTAL);
    push_sample(samples, "amethyst quartz mineral ore crystal", ARCH_CRYSTAL);
    // 4: Tree / Nature
    push_sample(samples, "stylized pine tree oak forest foliage", ARCH_TREE);
    push_sample(samples, "pohon pinus cemara hijau alam lowpoly", ARCH_TREE);
    push_sample(samples, "autumn maple tree wooden trunk leaves", ARCH_TREE);
    // 5: Tower / Castle
    push_sample(samples, "medieval stone watchtower castle turret", ARCH_TOWER);
    push_sample(samples, "menara batu kastil benteng abad pertengahan", ARCH_TOWER);
    push_sample(samples, "wizard spire lighthouse brick tower", ARCH_TOWER);
    // 6: House / Building
    push_sample(samples, "cozy medieval village cottage house cabin", ARCH_HOUSE);
    push_sample(samples, "rumah kayu pondok bangunan desa atap", ARCH_HOUSE);
    push_sample(samples, "fantasy tavern shop building architecture", ARCH_HOUSE);
    // 7: Chest / Crate
    push_sample(samples, "wooden treasure chest gold lock crate", ARCH_CHEST);
    push_sample(samples, "peti harta karun kayu kotak barang", ARCH_CHEST);
    push_sample(samples, "dungeon loot box storage trunk", ARCH_CHEST);
    // 8: Lantern / Lamp
    push_sample(samples, "hanging iron lantern glowing street lamp", ARCH_LANTERN);
    push_sample(samples, "lentera api lampu gantung obor cahaya", ARCH_LANTERN);
    push_sample(samples, "medieval torch magic light lantern", ARCH_LANTERN);
    // 9: Axe / Hammer
    push_sample(samples, "viking battle axe warhammer heavy weapon", ARCH_AXE);
    push_sample(samples, "kapak perang palu besi senjata berat", ARCH_AXE);
    push_sample(samples, "double blade dwarven axe pickaxe", ARCH_AXE);
    // 10: Slime / Creature
    push_sample(samples, "cute jelly slime monster pet creature", ARCH_SLIME);
    push_sample(samples, "monster slime lendir lucu musuh rpg", ARCH_SLIME);
    push_sample(samples, "bouncy blob goo enemy character", ARCH_SLIME);
    // 11: Knight / Character
    push_sample(samples, "armored knight hero warrior character", ARCH_KNIGHT);
    push_sample(samples, "karakter ksatria pahlawan baju zirah", ARCH_KNIGHT);
    push_sample(samples, "chibi paladin soldier rpg hero", ARCH_KNIGHT);
    // 12: UI Icon
    push_sample(samples, "minimalist gear settings cogwheel ui icon svg", ARCH_UI_ICON);
    push_sample(samples, "ikon pengaturan bintang hati petir vektor ui", ARCH_UI_ICON);
    push_sample(samples, "flat app icon star heart lightning bolt", ARCH_UI_ICON);
    // 13: Isometric 3D UI Object
    push_sample(samples, "isometric 3d cloud server cube pastel ui", ARCH_ISOMETRIC);
    push_sample(samples, "objek 3d isometrik abstrak kubus futuristik ui", ARCH_ISOMETRIC);
    push_sample(samples, "claymorphism floating block podium ui design", ARCH_ISOMETRIC);
    // 14: Stone / Brick Texture
    push_sample(samples, "seamless mossy cobblestone dungeon stone texture", ARCH_STONE_TEX);
    push_sample(samples, "tekstur lantai batu bata dinding pbr seamless", ARCH_STONE_TEX);
    push_sample(samples, "rock brick wall ground tileset pattern", ARCH_STONE_TEX);
    // 15: Wood / Metal Texture
    push_sample(samples, "seamless oak wood planks brushed metal scifi texture", ARCH_WOOD_TEX);
    push_sample(samples, "tekstur papan kayu logam besi panel pbr", ARCH_WOOD_TEX);
    push_sample(samples, "steel plate timber grain floor texture", ARCH_WOOD_TEX);
}

// Train Intent Classifier MLP on built-in curriculum (fast: ~50ms in native Goose!)
fn train_intent_starter(net: neural::Mlp&, epochs: i32 = 38) -> f32 {
    var samples: TrainSample[>..] = [];
    build_starter_curriculum(samples);
    var feat: f32[>..] = [];
    var avg_loss: f32 = 0.0;
    for ep in epochs {
        var total_loss: f32 = 0.0;
        let lr: f32 = 0.18 / (1.0 + (ep as f32) * 0.025);
        for s in samples {
            neural::featurize_text(s.text[..], INTENT_IN, feat);
            total_loss += neural::mlp_train_ce(net, feat[..], s.cls, lr, 0.00015);
        }
        avg_loss = total_loss / max(1.0 as f32, samples.len as f32);
    }
    return avg_loss;
}

// Interactive teaching: reinforce a new prompt phrase -> archetype mapping!
fn teach_intent(net: neural::Mlp&, phrase: const u8[:], target_cls: i32, steps: i32 = 45) -> f32 {
    var feat: f32[>..] = [];
    neural::featurize_text(phrase, INTENT_IN, feat);
    // Also interleave starter samples lightly to prevent catastrophic forgetting
    var starter: TrainSample[>..] = [];
    build_starter_curriculum(starter);
    var sfeat: f32[>..] = [];
    var last_loss: f32 = 0.0;
    for step in steps {
        last_loss = neural::mlp_train_ce(net, feat[..], target_cls, 0.14, 0.0001);
        let ridx = (step as i64 * 7) % starter.len;
        neural::featurize_text(starter[ridx].text[..], INTENT_IN, sfeat);
        neural::mlp_train_ce(net, sfeat[..], starter[ridx].cls, 0.04, 0.0001);
    }
    return last_loss;
}

// Self-supervised Depth MLP training on synthetic 3D shapes (spheres, domes, beveled blades, cylinders)
// Features: [nx, ny, dist_edge, luma, gx, gy, sat, radial] -> target normalized 3D surface thickness z in [0,1].
fn train_depth_self_supervised(depth_net: neural::Mlp&, epochs: i32 = 28, seed: u64 = 1337) -> f32 {
    var rng = noise_2d::rng_new(seed);
    var x: f32[8] = [0.0; 8];
    var avg_loss: f32 = 0.0;

    for ep in epochs {
        var total_loss: f32 = 0.0;
        let samples_per_ep = 320;
        let lr: f32 = 0.14 / (1.0 + (ep as f32) * 0.04);

        for k in samples_per_ep {
            let shape_kind = k % 4;
            let nx = noise_2d::rng_range(rng, -0.95, 0.95);
            let ny = noise_2d::rng_range(rng, -0.95, 0.95);
            let r = sqrt(nx * nx + ny * ny);
            var target_z: f32 = 0.0;
            var dist_edge: f32 = 0.0;
            var gx: f32 = 0.0;
            var gy: f32 = 0.0;

            if shape_kind == 0 {
                // Smooth sphere/ellipsoid
                if r < 1.0 {
                    target_z = sqrt(max(0.0 as f32, 1.0 - r * r));
                    dist_edge = 1.0 - r;
                    gx = -nx;
                    gy = -ny;
                }
            } else if shape_kind == 1 {
                // Beveled box / hard-surface plate
                let mx = max(abs(nx), abs(ny));
                if mx < 0.95 {
                    dist_edge = clamp((0.95 - mx) / 0.95, 0.0 as f32, 1.0 as f32);
                    target_z = clamp(dist_edge * 2.8, 0.0 as f32, 0.85 as f32);
                    gx = if abs(nx) > abs(ny) { (if nx > 0.0 { -0.5 } else { 0.5 }) } else { 0.0 };
                    gy = if abs(ny) >= abs(nx) { (if ny > 0.0 { -0.5 } else { 0.5 }) } else { 0.0 };
                }
            } else if shape_kind == 2 {
                // Cylinder / sword blade ridge along Y axis
                let ax = abs(nx);
                if ax < 0.8 && abs(ny) < 0.95 {
                    dist_edge = clamp((0.8 - ax) / 0.8, 0.0 as f32, 1.0 as f32);
                    target_z = sqrt(max(0.0 as f32, 1.0 - (ax / 0.8) * (ax / 0.8))) * 0.9;
                    gx = -nx * 1.1;
                    gy = 0.0;
                }
            } else {
                // Cone / crystal pyramid
                if r < 1.0 {
                    dist_edge = 1.0 - r;
                    target_z = clamp(1.0 - r, 0.0 as f32, 1.0 as f32);
                    gx = -nx * 0.7;
                    gy = -ny * 0.7;
                }
            }

            // Synthetic Lambertian shading from upper-left key light (-0.4, -0.5, 0.76)
            let luma = clamp(0.28 + 0.68 * max(0.0 as f32, 0.76 * target_z - 0.35 * gx - 0.45 * gy), 0.0 as f32, 1.0 as f32);
            let sat = noise_2d::rng_range(rng, 0.15, 0.85);

            x[0] = nx;
            x[1] = ny;
            x[2] = dist_edge;
            x[3] = luma;
            x[4] = clamp(gx, -1.0 as f32, 1.0 as f32);
            x[5] = clamp(gy, -1.0 as f32, 1.0 as f32);
            x[6] = sat;
            x[7] = min(1.0 as f32, r);

            total_loss += neural::mlp_train_mse_scalar(depth_net, x[..], target_z, lr, 0.00005);
        }
        avg_loss = total_loss / (samples_per_ep as f32);
    }
    return avg_loss;
}

// --- Binary .gbrain Persistence (Magic "GFBR" + version + StyleGenome + Neural Weights) ---

fn save_gbrain(
    path: const u8[:],
    intent_net: const neural::Mlp&,
    depth_net: const neural::Mlp&,
    style: StyleGenome
) -> bool {
    var out: u8[>..] = [];
    out.append("GFBR");
    binary::write_u32le(out, 1); // format version 1

    // StyleGenome
    binary::write_f32le(out, style.vibrancy);
    binary::write_f32le(out, style.bevel);
    binary::write_f32le(out, style.metallic_bias);
    binary::write_f32le(out, style.roughness_bias);
    binary::write_f32le(out, style.detail);
    binary::write_f32le(out, style.scale_y);
    binary::write_u8(out, style.pref_r);
    binary::write_u8(out, style.pref_g);
    binary::write_u8(out, style.pref_b);
    binary::write_i32le(out, style.generation);

    // Intent MLP
    binary::write_i32le(out, intent_net.in_dim);
    binary::write_i32le(out, intent_net.hid_dim);
    binary::write_i32le(out, intent_net.out_dim);
    binary::write_u32le(out, intent_net.params.len as! u32);
    for w in intent_net.params {
        binary::write_f32le(out, w);
    }

    // Depth MLP
    binary::write_i32le(out, depth_net.in_dim);
    binary::write_i32le(out, depth_net.hid_dim);
    binary::write_i32le(out, depth_net.out_dim);
    binary::write_u32le(out, depth_net.params.len as! u32);
    for w in depth_net.params {
        binary::write_f32le(out, w);
    }

    return write_file(path, out);
}

fn load_gbrain(
    path: const u8[:],
    intent_net: neural::Mlp&,
    depth_net: neural::Mlp&,
    style: StyleGenome&
) -> bool {
    var data: u8[>..] = [];
    if !read_file(path, data) { return false; }
    var r = binary::reader(data[..]);
    let magic, mok = binary::read_bytes(r, 4);
    if !mok || magic != "GFBR" { return false; }
    let ver, vok = binary::read_u32le(r);
    if !vok || ver != 1 { return false; }

    let vib, ok1 = binary::read_f32le(r); if !ok1 { return false; }
    let bev, ok2 = binary::read_f32le(r); if !ok2 { return false; }
    let met, ok3 = binary::read_f32le(r); if !ok3 { return false; }
    let rgh, ok4 = binary::read_f32le(r); if !ok4 { return false; }
    let det, ok5 = binary::read_f32le(r); if !ok5 { return false; }
    let sy,  ok6 = binary::read_f32le(r); if !ok6 { return false; }
    let pr,  ok7 = binary::read_u8(r);    if !ok7 { return false; }
    let pg,  ok8 = binary::read_u8(r);    if !ok8 { return false; }
    let pb,  ok9 = binary::read_u8(r);    if !ok9 { return false; }
    let gen, ok10 = binary::read_i32le(r); if !ok10 { return false; }

    style = StyleGenome {
        vibrancy: vib, bevel: bev, metallic_bias: met, roughness_bias: rgh,
        detail: det, scale_y: sy, pref_r: pr, pref_g: pg, pref_b: pb, generation: gen,
    };

    // Read Intent MLP
    let i_in, a1 = binary::read_i32le(r); if !a1 { return false; }
    let i_hi, a2 = binary::read_i32le(r); if !a2 { return false; }
    let i_ou, a3 = binary::read_i32le(r); if !a3 { return false; }
    let i_ln, a4 = binary::read_u32le(r); if !a4 { return false; }
    intent_net.in_dim = i_in;
    intent_net.hid_dim = i_hi;
    intent_net.out_dim = i_ou;
    intent_net.params.resize(0);
    for k in i_ln {
        let v, ok = binary::read_f32le(r);
        if !ok { return false; }
        intent_net.params.push(v);
    }

    // Read Depth MLP
    let d_in, b1 = binary::read_i32le(r); if !b1 { return false; }
    let d_hi, b2 = binary::read_i32le(r); if !b2 { return false; }
    let d_ou, b3 = binary::read_i32le(r); if !b3 { return false; }
    let d_ln, b4 = binary::read_u32le(r); if !b4 { return false; }
    depth_net.in_dim = d_in;
    depth_net.hid_dim = d_hi;
    depth_net.out_dim = d_ou;
    depth_net.params.resize(0);
    for k in d_ln {
        let v, ok = binary::read_f32le(r);
        if !ok { return false; }
        depth_net.params.push(v);
    }
    return true;
}

// Initialize or load default brain from disk
fn init_or_load_brain(
    brain_path: const u8[:],
    intent_net: neural::Mlp&,
    depth_net: neural::Mlp&,
    style: StyleGenome&
) -> bool {
    if file_exists(brain_path) {
        if load_gbrain(brain_path, intent_net, depth_net, style) {
            return true;
        }
    }
    intent_net = neural::mlp_new(INTENT_IN, INTENT_HID, NUM_ARCHETYPES, 424242);
    depth_net = neural::mlp_new(DEPTH_IN, DEPTH_HID, 1, 777777);
    style = StyleGenome {};
    train_intent_starter(intent_net, 38);
    train_depth_self_supervised(depth_net, 24, 1337);
    save_gbrain(brain_path, intent_net, depth_net, style);
    return false;
}

// Evolutionary mutation for `gooseforge evolve`
fn mutate_genome(base: StyleGenome, variant_idx: i32, seed: u64) -> StyleGenome {
    var rng = noise_2d::rng_new(seed + (variant_idx as! u64) * 7919);
    var g = base;
    g.vibrancy = clamp(base.vibrancy + noise_2d::rng_range(rng, -0.22, 0.22), 0.6 as f32, 1.45 as f32);
    g.bevel = clamp(base.bevel + noise_2d::rng_range(rng, -0.12, 0.15), 0.05 as f32, 0.65 as f32);
    g.metallic_bias = clamp(base.metallic_bias + noise_2d::rng_range(rng, -0.2, 0.25), 0.0 as f32, 0.95 as f32);
    g.roughness_bias = clamp(base.roughness_bias + noise_2d::rng_range(rng, -0.2, 0.2), 0.08 as f32, 0.95 as f32);
    g.detail = clamp(base.detail + noise_2d::rng_range(rng, -0.2, 0.2), 0.25 as f32, 1.0 as f32);
    g.scale_y = clamp(base.scale_y + noise_2d::rng_range(rng, -0.18, 0.22), 0.7 as f32, 1.45 as f32);
    g.pref_r = clamp((base.pref_r as i32) + (noise_2d::rng_range(rng, -45.0, 45.0) as! i32), 25, 245) as! u8;
    g.pref_g = clamp((base.pref_g as i32) + (noise_2d::rng_range(rng, -45.0, 45.0) as! i32), 25, 245) as! u8;
    g.pref_b = clamp((base.pref_b as i32) + (noise_2d::rng_range(rng, -45.0, 45.0) as! i32), 25, 245) as! u8;
    g.generation = base.generation + 1;
    return g;
}

// --- Bilingual Prompt Analyzer (Neural Classifier + Symbolic Attribute Extractor) ---

fn has_kw(low: const u8[:], kw: const u8[:]) -> bool {
    return find(low, kw) >= 0;
}

fn plan_from_prompt(
    intent_net: const neural::Mlp&,
    style: StyleGenome,
    prompt: const u8[:],
    force_3d: bool,
    preset_override: const u8[:]
) -> AssetPlan {
    var low: u8[>..] = [];
    low.append(prompt);
    to_lower(low[..]);
    let l = low[..];

    var feat: f32[>..] = [];
    var probs: f32[>..] = [];
    neural::featurize_text(l, INTENT_IN, feat);
    let pred_arch, conf = neural::mlp_predict_probs(intent_net, feat[..], probs);

    var p = AssetPlan {
        archetype: pred_arch,
        confidence: conf,
        is_3d: force_3d,
        preset_2d: gen_2d::PRESET_SPRITE,
        mat_kind: noise_2d::MAT_STONE,
        primary: [style.pref_r, style.pref_g, style.pref_b],
        secondary: [205, 168, 78],
        accent: [120, 230, 255],
        metallic: style.metallic_bias,
        roughness: style.roughness_bias,
        bevel: style.bevel,
        detail: style.detail,
        scale_y: style.scale_y,
        pixel_grid: 0,
        want_svg: false,
        want_organic_sdf: false,
        seed: neural::fnv1a_hash(l),
    };

    // Archetype default palette & material
    if pred_arch == ARCH_SWORD || pred_arch == ARCH_AXE {
        p.primary = [185, 200, 220]; p.secondary = [212, 168, 66]; p.accent = [90, 210, 255];
        p.mat_kind = noise_2d::MAT_METAL; p.metallic = 0.85; p.roughness = 0.25;
    } else if pred_arch == ARCH_POTION {
        p.primary = [220, 48, 72]; p.secondary = [175, 128, 74]; p.accent = [255, 195, 110];
        p.metallic = 0.15; p.roughness = 0.12;
    } else if pred_arch == ARCH_CRYSTAL {
        p.primary = [72, 196, 255]; p.secondary = [42, 92, 185]; p.accent = [210, 248, 255];
        p.mat_kind = noise_2d::MAT_CRYSTAL; p.metallic = 0.35; p.roughness = 0.10;
    } else if pred_arch == ARCH_TREE {
        p.primary = [64, 168, 78]; p.secondary = [122, 82, 52]; p.accent = [118, 208, 92];
        p.mat_kind = noise_2d::MAT_GRASS; p.metallic = 0.0; p.roughness = 0.82;
    } else if pred_arch == ARCH_TOWER || pred_arch == ARCH_STONE_TEX {
        p.primary = [138, 142, 152]; p.secondary = [92, 98, 110]; p.accent = [245, 188, 78];
        p.mat_kind = noise_2d::MAT_STONE; p.metallic = 0.05; p.roughness = 0.84;
    } else if pred_arch == ARCH_HOUSE || pred_arch == ARCH_CHEST || pred_arch == ARCH_WOOD_TEX {
        p.primary = [156, 102, 62]; p.secondary = [208, 168, 68]; p.accent = [248, 205, 110];
        p.mat_kind = noise_2d::MAT_WOOD; p.metallic = 0.1; p.roughness = 0.72;
    } else if pred_arch == ARCH_LANTERN {
        p.primary = [56, 62, 74]; p.secondary = [255, 190, 72]; p.accent = [255, 240, 160];
        p.mat_kind = noise_2d::MAT_METAL; p.metallic = 0.8; p.roughness = 0.35;
    } else if pred_arch == ARCH_SLIME {
        p.primary = [74, 214, 134]; p.secondary = [45, 152, 92]; p.accent = [190, 255, 210];
        p.want_organic_sdf = true; p.roughness = 0.15; p.metallic = 0.0;
    } else if pred_arch == ARCH_ISOMETRIC {
        p.primary = [112, 152, 245]; p.secondary = [232, 236, 248]; p.accent = [96, 235, 212];
        p.mat_kind = noise_2d::MAT_SCIFI; p.metallic = 0.2; p.roughness = 0.35;
    } else if pred_arch == ARCH_UI_ICON {
        p.preset_2d = gen_2d::PRESET_UI_ICON; p.want_svg = true;
    }

    // Color overrides (Indonesian + English)
    if has_kw(l, "red") || has_kw(l, "merah") || has_kw(l, "ruby") || has_kw(l, "fire") || has_kw(l, "api") || has_kw(l, "darah") {
        p.primary = [226, 56, 64]; p.accent = [255, 185, 72];
    } else if has_kw(l, "blue") || has_kw(l, "biru") || has_kw(l, "ice") || has_kw(l, "es") || has_kw(l, "mana") || has_kw(l, "cyan") {
        p.primary = [62, 168, 248]; p.accent = [175, 242, 255];
    } else if has_kw(l, "green") || has_kw(l, "hijau") || has_kw(l, "emerald") || has_kw(l, "moss") || has_kw(l, "hutan") {
        p.primary = [62, 186, 94]; p.accent = [175, 248, 128];
    } else if has_kw(l, "gold") || has_kw(l, "emas") || has_kw(l, "yellow") || has_kw(l, "kuning") || has_kw(l, "autumn") {
        p.primary = [238, 184, 58]; p.secondary = [175, 112, 32]; p.accent = [255, 242, 160];
    } else if has_kw(l, "purple") || has_kw(l, "ungu") || has_kw(l, "amethyst") || has_kw(l, "void") || has_kw(l, "magic") {
        p.primary = [164, 86, 236]; p.accent = [234, 178, 255];
    } else if has_kw(l, "dark") || has_kw(l, "gelap") || has_kw(l, "obsidian") || has_kw(l, "hitam") || has_kw(l, "shadow") {
        p.primary = [48, 52, 66]; p.accent = [185, 78, 255];
    }

    // Material keyword overrides
    if has_kw(l, "brick") || has_kw(l, "bata") { p.mat_kind = noise_2d::MAT_BRICK; }
    else if has_kw(l, "stone") || has_kw(l, "batu") || has_kw(l, "cobble") { p.mat_kind = noise_2d::MAT_STONE; }
    else if has_kw(l, "wood") || has_kw(l, "kayu") || has_kw(l, "plank") { p.mat_kind = noise_2d::MAT_WOOD; }
    else if has_kw(l, "metal") || has_kw(l, "steel") || has_kw(l, "besi") || has_kw(l, "iron") {
        p.mat_kind = noise_2d::MAT_METAL; p.metallic = 0.9; p.roughness = 0.25;
    } else if has_kw(l, "scifi") || has_kw(l, "cyber") || has_kw(l, "futur") {
        p.mat_kind = noise_2d::MAT_SCIFI; p.metallic = 0.75; p.roughness = 0.3;
    } else if has_kw(l, "sand") || has_kw(l, "pasir") {
        p.mat_kind = noise_2d::MAT_SAND;
    }

    // Organic SDF flag
    if has_kw(l, "organic") || has_kw(l, "organik") || has_kw(l, "smooth") || has_kw(l, "sdf") || has_kw(l, "slime") || has_kw(l, "blob") {
        p.want_organic_sdf = true;
    }

    // 2D Preset detection & explicit override
    if has_kw(l, "pixel") || has_kw(l, "8bit") || has_kw(l, "16bit") || has_kw(l, "retro") {
        p.preset_2d = gen_2d::PRESET_PIXEL_ART; p.pixel_grid = 32;
    } else if has_kw(l, "tileset") || has_kw(l, "tile") {
        p.preset_2d = gen_2d::PRESET_TILESET;
    } else if has_kw(l, "texture") || has_kw(l, "tekstur") || has_kw(l, "pbr") {
        p.preset_2d = gen_2d::PRESET_TEXTURE;
    } else if has_kw(l, "badge") || has_kw(l, "emblem") || has_kw(l, "lencana") {
        p.preset_2d = gen_2d::PRESET_BADGE;
    } else if has_kw(l, "pattern") || has_kw(l, "pola") {
        p.preset_2d = gen_2d::PRESET_PATTERN;
    } else if has_kw(l, "icon") || has_kw(l, "ikon") || has_kw(l, "svg") {
        p.preset_2d = gen_2d::PRESET_UI_ICON; p.want_svg = true;
    } else if has_kw(l, "sheet") || has_kw(l, "anim") {
        p.preset_2d = gen_2d::PRESET_SPRITESHEET;
    }

    if preset_override.len > 0 {
        if preset_override == "sprite" { p.preset_2d = gen_2d::PRESET_SPRITE; }
        else if preset_override == "pixel_art" { p.preset_2d = gen_2d::PRESET_PIXEL_ART; if p.pixel_grid == 0 { p.pixel_grid = 32; } }
        else if preset_override == "tileset" { p.preset_2d = gen_2d::PRESET_TILESET; }
        else if preset_override == "texture" { p.preset_2d = gen_2d::PRESET_TEXTURE; }
        else if preset_override == "ui_icon" { p.preset_2d = gen_2d::PRESET_UI_ICON; p.want_svg = true; }
        else if preset_override == "badge" { p.preset_2d = gen_2d::PRESET_BADGE; }
        else if preset_override == "pattern" { p.preset_2d = gen_2d::PRESET_PATTERN; }
        else if preset_override == "spritesheet" { p.preset_2d = gen_2d::PRESET_SPRITESHEET; }
        else if preset_override == "isometric_3d" { p.archetype = ARCH_ISOMETRIC; p.is_3d = true; }
        else if preset_override == "weapon_3d" { if p.archetype != ARCH_AXE { p.archetype = ARCH_SWORD; } p.is_3d = true; }
        else if preset_override == "building_3d" { if p.archetype != ARCH_HOUSE { p.archetype = ARCH_TOWER; } p.is_3d = true; }
        else if preset_override == "prop_3d" || preset_override == "low_poly" { p.is_3d = true; }
        else if preset_override == "character_3d" { p.archetype = ARCH_KNIGHT; p.is_3d = true; }
    }

    return p;
}

// Convert AssetPlan into a 2D Recipe ready for gen_2d
fn plan_to_recipe_2d(p: AssetPlan, prompt: const u8[:], size: i32) -> gen_2d::Recipe2D {
    var low: u8[>..] = [];
    low.append(prompt);
    to_lower(low[..]);
    let l = low[..];

    var subj = gen_2d::SUBJ_CRYSTAL;
    if p.archetype == ARCH_POTION { subj = gen_2d::SUBJ_POTION; }
    else if p.archetype == ARCH_SWORD || p.archetype == ARCH_AXE { subj = gen_2d::SUBJ_SWORD; }
    else if p.archetype == ARCH_SHIELD { subj = gen_2d::SUBJ_SHIELD; }
    else if p.archetype == ARCH_CRYSTAL { subj = gen_2d::SUBJ_CRYSTAL; }
    else if p.archetype == ARCH_SLIME { subj = gen_2d::SUBJ_SLIME; }
    else if p.archetype == ARCH_KNIGHT { subj = gen_2d::SUBJ_KNIGHT; }
    else if p.archetype == ARCH_TREE { subj = gen_2d::SUBJ_TREE; }
    else if p.archetype == ARCH_CHEST { subj = gen_2d::SUBJ_CHEST; }
    else if p.archetype == ARCH_UI_ICON {
        if has_kw(l, "heart") || has_kw(l, "hati") { subj = gen_2d::SUBJ_HEART; }
        else if has_kw(l, "bolt") || has_kw(l, "petir") || has_kw(l, "lightn") { subj = gen_2d::SUBJ_BOLT; }
        else if has_kw(l, "star") || has_kw(l, "bintang") { subj = gen_2d::SUBJ_STAR; }
        else { subj = gen_2d::SUBJ_GEAR; }
    }

    return gen_2d::Recipe2D {
        preset: p.preset_2d,
        subject: subj,
        mat_kind: p.mat_kind,
        size: size,
        pixel_grid: p.pixel_grid,
        seed: p.seed,
        primary: p.primary,
        secondary: p.secondary,
        accent: p.accent,
        metallic: p.metallic,
        roughness: p.roughness,
        glow: 0.4,
        frame_idx: 0,
    };
}
