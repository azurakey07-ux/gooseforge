// Pure-Goose Compositional 2D Game & UI Asset Generators:
// - Game Sprites (potion, sword, shield, crystal, coin, chest, slime/creature, tree, star)
// - Pixel Art (with quantization + crisp outline)
// - Modular 4x4 Tileset Sheet (grass/stone/water/border variants)
// - Sprite Sheet Packer (with JSON atlas compatible with Unity/Godot/Unreal)
// - UI Vector Icons (gear, heart, shield, lightning, star, gem, home, play -> PNG + SVG)
// - UI Badges / Emblems & Seamless Graphic Patterns
namespace gen_2d;

import std;
import math;
import os;
import src.img_io;
import src.noise_2d;

// 2D asset preset kinds
let PRESET_SPRITE: i32 = 0;
let PRESET_PIXEL_ART: i32 = 1;
let PRESET_TILESET: i32 = 2;
let PRESET_TEXTURE: i32 = 3;
let PRESET_UI_ICON: i32 = 4;
let PRESET_BADGE: i32 = 5;
let PRESET_PATTERN: i32 = 6;
let PRESET_SPRITESHEET: i32 = 7;

// 2D subject archetypes recognized by GooseForge AI Brain
let SUBJ_POTION: i32 = 0;
let SUBJ_SWORD: i32 = 1;
let SUBJ_SHIELD: i32 = 2;
let SUBJ_CRYSTAL: i32 = 3;
let SUBJ_SLIME: i32 = 4;
let SUBJ_KNIGHT: i32 = 5;
let SUBJ_TREE: i32 = 6;
let SUBJ_CHEST: i32 = 7;
let SUBJ_GEAR: i32 = 8;
let SUBJ_HEART: i32 = 9;
let SUBJ_BOLT: i32 = 10;
let SUBJ_STAR: i32 = 11;

struct Recipe2D {
    preset: i32,
    subject: i32,
    mat_kind: i32,
    size: i32,
    pixel_grid: i32,
    seed: u32,
    primary: u8[3],
    secondary: u8[3],
    accent: u8[3],
    metallic: f32,
    roughness: f32,
    glow: f32,
    frame_idx: i32, // animation phase for spritesheets
}

fn darken(c: u8[3], factor: f32) -> u8[3] {
    return [
        img_io::clamp_u8((c[0] as f32) * factor),
        img_io::clamp_u8((c[1] as f32) * factor),
        img_io::clamp_u8((c[2] as f32) * factor),
    ];
}

fn lighten(c: u8[3], amt: f32) -> u8[3] {
    return [
        img_io::clamp_u8((c[0] as f32) + (255.0 - (c[0] as f32)) * amt),
        img_io::clamp_u8((c[1] as f32) + (255.0 - (c[1] as f32)) * amt),
        img_io::clamp_u8((c[2] as f32) + (255.0 - (c[2] as f32)) * amt),
    ];
}

fn draw_potion(img: img_io::Image&, r: Recipe2D, bob: f32) {
    let s = img.w as f32;
    let cx = s * 0.5;
    let cy = s * (0.58 + bob * 0.04);
    let glass = lighten(r.primary, 0.55);
    let rim = darken(r.primary, 0.45);
    let cork = r.secondary;

    // Outer glass rim
    img_io::fill_ellipse_shaded(img, cx, cy, s * 0.27, s * 0.26, rim[0], rim[1], rim[2], 255, 0.3);
    // Glowing liquid body
    img_io::fill_ellipse_shaded(img, cx, cy + s * 0.01, s * 0.23, s * 0.22, r.primary[0], r.primary[1], r.primary[2], 255, 0.85);
    // Neck
    let nw = (s * 0.14) as! i32;
    let nh = (s * 0.16) as! i32;
    img_io::fill_rect(img, (cx - s * 0.07) as! i32, (cy - s * 0.34) as! i32, nw, nh, glass[0], glass[1], glass[2], 235);
    // Rim collar
    img_io::fill_ellipse_shaded(img, cx, cy - s * 0.34, s * 0.11, s * 0.04, r.accent[0], r.accent[1], r.accent[2], 255, 0.7);
    // Cork stopper
    img_io::fill_rect(img, (cx - s * 0.055) as! i32, (cy - s * 0.43) as! i32, (s * 0.11) as! i32, (s * 0.09) as! i32, cork[0], cork[1], cork[2], 255);
    // Specular highlight & bubbles
    img_io::fill_circle(img, cx - s * 0.09, cy - s * 0.06, s * 0.045, 255, 255, 255, 200);
    img_io::fill_circle(img, cx + s * 0.07, cy + s * 0.05, s * 0.025, r.accent[0], r.accent[1], r.accent[2], 210);
}

fn draw_sword(img: img_io::Image&, r: Recipe2D, bob: f32) {
    let s = img.w as f32;
    let off = bob * s * 0.03;
    let blade_hi = lighten(r.primary, 0.45);
    let blade_lo = darken(r.primary, 0.55);
    let guard_c = r.secondary;
    let gem = r.accent;

    // Diagonal broadsword from bottom-left (hilt) to top-right (tip)
    let tip_x = s * 0.84;
    let tip_y = s * 0.16 + off;
    let base_x = s * 0.34;
    let base_y = s * 0.66 + off;
    let w = s * 0.065;

    // Blade left/right facets
    img_io::fill_triangle(img, tip_x, tip_y, base_x - w, base_y - w, base_x, base_y, blade_hi[0], blade_hi[1], blade_hi[2], 255);
    img_io::fill_triangle(img, tip_x, tip_y, base_x, base_y, base_x + w, base_y + w, blade_lo[0], blade_lo[1], blade_lo[2], 255);
    // Fuller line
    img_io::draw_line(img, (s * 0.40) as! i32, (s * 0.60 + off) as! i32, (s * 0.74) as! i32, (s * 0.26 + off) as! i32, max(2, (s * 0.018) as! i32), gem[0], gem[1], gem[2], 220);

    // Crossguard
    img_io::draw_line(img, (s * 0.22) as! i32, (s * 0.52 + off) as! i32, (s * 0.48) as! i32, (s * 0.78 + off) as! i32, max(4, (s * 0.055) as! i32), guard_c[0], guard_c[1], guard_c[2], 255);
    // Grip
    let grip = darken(guard_c, 0.45);
    img_io::draw_line(img, (s * 0.34) as! i32, (s * 0.66 + off) as! i32, (s * 0.18) as! i32, (s * 0.82 + off) as! i32, max(4, (s * 0.045) as! i32), grip[0], grip[1], grip[2], 255);
    // Pommel & Center Gem
    img_io::fill_ellipse_shaded(img, s * 0.16, s * 0.84 + off, s * 0.055, s * 0.055, guard_c[0], guard_c[1], guard_c[2], 255, 0.8);
    img_io::fill_ellipse_shaded(img, s * 0.35, s * 0.65 + off, s * 0.04, s * 0.04, gem[0], gem[1], gem[2], 255, 1.0);
}

fn draw_shield_or_badge(img: img_io::Image&, r: Recipe2D, is_badge: bool) {
    let s = img.w as f32;
    let cx = s * 0.5;
    let border = r.secondary;
    let body = r.primary;
    let dark_body = darken(r.primary, 0.68);
    let accent = r.accent;

    // Outer metallic shield silhouette (top box + tapered point)
    let y_start = (s * 0.12) as! i32;
    let y_end = (s * 0.88) as! i32;
    for y in y_start..y_end {
        let fy = ((y as f32) / s - 0.12) / 0.76;
        let half_w = if fy < 0.48 {
            s * 0.34
        } else {
            let t = (fy - 0.48) / 0.52;
            s * 0.34 * (1.0 - t * t)
        };
        let x0 = (cx - half_w) as! i32;
        let x1 = (cx + half_w) as! i32;
        let rim_w = (s * 0.055) as! i32;
        for x in x0..x1 + 1 {
            let edge = x < x0 + rim_w || x > x1 - rim_w || y < (s * 0.175) as! i32 || fy > 0.90;
            if edge {
                let shade = 0.75 + 0.25 * (1.0 - fy);
                img_io::set_px(img, x, y,
                    img_io::clamp_u8((border[0] as f32) * shade),
                    img_io::clamp_u8((border[1] as f32) * shade),
                    img_io::clamp_u8((border[2] as f32) * shade), 255);
            } else {
                let col = if (x as f32) < cx { body } else { dark_body };
                img_io::set_px(img, x, y, col[0], col[1], col[2], 255);
            }
        }
    }
    // Center emblem star/diamond
    let cy = s * 0.46;
    let rad = s * (if is_badge { 0.17 } else { 0.13 });
    img_io::fill_triangle(img, cx, cy - rad, cx + rad * 0.7, cy, cx, cy + rad, accent[0], accent[1], accent[2], 255);
    img_io::fill_triangle(img, cx, cy - rad, cx - rad * 0.7, cy, cx, cy + rad, lighten(accent, 0.3)[0], lighten(accent, 0.3)[1], lighten(accent, 0.3)[2], 255);
    if is_badge {
        // Crown gems on top
        img_io::fill_ellipse_shaded(img, cx, s * 0.17, s * 0.045, s * 0.045, accent[0], accent[1], accent[2], 255, 0.9);
        img_io::fill_ellipse_shaded(img, cx - s * 0.16, s * 0.19, s * 0.032, s * 0.032, accent[0], accent[1], accent[2], 255, 0.8);
        img_io::fill_ellipse_shaded(img, cx + s * 0.16, s * 0.19, s * 0.032, s * 0.032, accent[0], accent[1], accent[2], 255, 0.8);
    }
}

fn draw_crystal(img: img_io::Image&, r: Recipe2D, bob: f32) {
    let s = img.w as f32;
    let cx = s * 0.5;
    let cy = s * (0.50 + bob * 0.03);
    let c_hi = lighten(r.primary, 0.45);
    let c_mid = r.primary;
    let c_lo = darken(r.primary, 0.55);
    let c_ac = r.accent;

    // Main central shard
    img_io::fill_triangle(img, cx, cy - s * 0.38, cx - s * 0.15, cy + s * 0.08, cx, cy + s * 0.34, c_hi[0], c_hi[1], c_hi[2], 255);
    img_io::fill_triangle(img, cx, cy - s * 0.38, cx, cy + s * 0.34, cx + s * 0.15, cy + s * 0.08, c_mid[0], c_mid[1], c_mid[2], 255);
    // Side crystals
    img_io::fill_triangle(img, cx - s * 0.26, cy - s * 0.12, cx - s * 0.28, cy + s * 0.24, cx - s * 0.08, cy + s * 0.32, c_lo[0], c_lo[1], c_lo[2], 255);
    img_io::fill_triangle(img, cx + s * 0.26, cy - s * 0.16, cx + s * 0.08, cy + s * 0.32, cx + s * 0.28, cy + s * 0.22, c_mid[0], c_mid[1], c_mid[2], 255);
    // Inner core glow
    img_io::fill_triangle(img, cx, cy - s * 0.22, cx - s * 0.06, cy + s * 0.04, cx + s * 0.06, cy + s * 0.04, c_ac[0], c_ac[1], c_ac[2], 235);
}

fn draw_slime_or_knight(img: img_io::Image&, r: Recipe2D, is_knight: bool, bob: f32) {
    let s = img.w as f32;
    let cx = s * 0.5;
    let squash = 1.0 + bob * 0.08;
    let stretch = 1.0 - bob * 0.08;

    if !is_knight {
        let cy = s * 0.60;
        img_io::fill_ellipse_shaded(img, cx, cy, s * 0.33 * squash, s * 0.24 * stretch, r.primary[0], r.primary[1], r.primary[2], 245, 0.9);
        // Cute eyes
        img_io::fill_circle(img, cx - s * 0.10, cy - s * 0.02, s * 0.042, 20, 22, 30, 255);
        img_io::fill_circle(img, cx + s * 0.10, cy - s * 0.02, s * 0.042, 20, 22, 30, 255);
        img_io::fill_circle(img, cx - s * 0.115, cy - s * 0.035, s * 0.016, 255, 255, 255, 255);
        img_io::fill_circle(img, cx + s * 0.085, cy - s * 0.035, s * 0.016, 255, 255, 255, 255);
        // Specular shine
        img_io::fill_ellipse_shaded(img, cx - s * 0.14, cy - s * 0.12, s * 0.06, s * 0.035, 255, 255, 255, 190, 0.0);
    } else {
        // Stylized chibi RPG knight
        let cy = s * (0.50 + bob * 0.03);
        let armor = r.primary;
        let trim = r.secondary;
        let plume = r.accent;
        // Plume
        img_io::fill_ellipse_shaded(img, cx, cy - s * 0.30, s * 0.09, s * 0.10, plume[0], plume[1], plume[2], 255, 0.3);
        // Helmet
        img_io::fill_ellipse_shaded(img, cx, cy - s * 0.15, s * 0.19, s * 0.18, armor[0], armor[1], armor[2], 255, 0.75);
        // Visor slit
        img_io::fill_rect(img, (cx - s * 0.12) as! i32, (cy - s * 0.18) as! i32, (s * 0.24) as! i32, (s * 0.06) as! i32, 22, 24, 34, 255);
        img_io::fill_circle(img, cx - s * 0.05, cy - s * 0.15, s * 0.02, plume[0], plume[1], plume[2], 255);
        img_io::fill_circle(img, cx + s * 0.05, cy - s * 0.15, s * 0.02, plume[0], plume[1], plume[2], 255);
        // Torso
        img_io::fill_rect(img, (cx - s * 0.15) as! i32, (cy + s * 0.02) as! i32, (s * 0.30) as! i32, (s * 0.24) as! i32, armor[0], armor[1], armor[2], 255);
        img_io::fill_rect(img, (cx - s * 0.15) as! i32, (cy + s * 0.12) as! i32, (s * 0.30) as! i32, (s * 0.04) as! i32, trim[0], trim[1], trim[2], 255);
        // Boots
        let dark = darken(armor, 0.55);
        img_io::fill_rect(img, (cx - s * 0.13) as! i32, (cy + s * 0.26) as! i32, (s * 0.10) as! i32, (s * 0.12) as! i32, dark[0], dark[1], dark[2], 255);
        img_io::fill_rect(img, (cx + s * 0.03) as! i32, (cy + s * 0.26) as! i32, (s * 0.10) as! i32, (s * 0.12) as! i32, dark[0], dark[1], dark[2], 255);
        // Side shield
        img_io::fill_ellipse_shaded(img, cx + s * 0.22, cy + s * 0.14, s * 0.10, s * 0.14, trim[0], trim[1], trim[2], 255, 0.6);
    }
}

fn draw_tree_2d(img: img_io::Image&, r: Recipe2D) {
    let s = img.w as f32;
    let cx = s * 0.5;
    let trunk = r.secondary;
    let leaf = r.primary;
    let leaf_hi = lighten(leaf, 0.25);
    let leaf_lo = darken(leaf, 0.65);

    img_io::fill_rect(img, (cx - s * 0.07) as! i32, (s * 0.56) as! i32, (s * 0.14) as! i32, (s * 0.32) as! i32, trunk[0], trunk[1], trunk[2], 255);
    // Layered stylized foliage
    img_io::fill_ellipse_shaded(img, cx - s * 0.14, s * 0.46, s * 0.20, s * 0.18, leaf_lo[0], leaf_lo[1], leaf_lo[2], 255, 0.15);
    img_io::fill_ellipse_shaded(img, cx + s * 0.14, s * 0.46, s * 0.20, s * 0.18, leaf[0], leaf[1], leaf[2], 255, 0.2);
    img_io::fill_ellipse_shaded(img, cx, s * 0.32, s * 0.24, s * 0.22, leaf_hi[0], leaf_hi[1], leaf_hi[2], 255, 0.25);
}

fn draw_chest_2d(img: img_io::Image&, r: Recipe2D) {
    let s = img.w as f32;
    let wood = r.primary;
    let wood_dark = darken(wood, 0.65);
    let gold = r.secondary;
    let gem = r.accent;

    // Lid
    img_io::fill_rect(img, (s * 0.16) as! i32, (s * 0.28) as! i32, (s * 0.68) as! i32, (s * 0.20) as! i32, wood[0], wood[1], wood[2], 255);
    // Base
    img_io::fill_rect(img, (s * 0.18) as! i32, (s * 0.48) as! i32, (s * 0.64) as! i32, (s * 0.32) as! i32, wood_dark[0], wood_dark[1], wood_dark[2], 255);
    // Metal straps
    img_io::fill_rect(img, (s * 0.16) as! i32, (s * 0.45) as! i32, (s * 0.68) as! i32, (s * 0.06) as! i32, gold[0], gold[1], gold[2], 255);
    img_io::fill_rect(img, (s * 0.26) as! i32, (s * 0.28) as! i32, (s * 0.07) as! i32, (s * 0.52) as! i32, gold[0], gold[1], gold[2], 255);
    img_io::fill_rect(img, (s * 0.67) as! i32, (s * 0.28) as! i32, (s * 0.07) as! i32, (s * 0.52) as! i32, gold[0], gold[1], gold[2], 255);
    // Lock clasp
    img_io::fill_rect(img, (s * 0.44) as! i32, (s * 0.43) as! i32, (s * 0.12) as! i32, (s * 0.14) as! i32, gold[0], gold[1], gold[2], 255);
    img_io::fill_circle(img, s * 0.50, s * 0.50, s * 0.032, gem[0], gem[1], gem[2], 255);
}

fn draw_ui_icon(img: img_io::Image&, r: Recipe2D) {
    let s = img.w as f32;
    let cx = s * 0.5;
    let cy = s * 0.5;
    let c1 = r.primary;
    let c2 = r.accent;

    if r.subject == SUBJ_GEAR {
        // 8-tooth precision cogwheel
        let outer = s * 0.36;
        let mid = s * 0.28;
        let inner = s * 0.13;
        for y in img.h {
            for x in img.w {
                let dx = (x as f32 + 0.5) - cx;
                let dy = (y as f32 + 0.5) - cy;
                let dist = sqrt(dx * dx + dy * dy);
                let ang = atan2(dy, dx);
                let tooth = if cos(ang * 8.0) > 0.25 { outer } else { mid };
                if dist <= tooth && dist >= inner {
                    img_io::set_px(img, x, y, c1[0], c1[1], c1[2], 255);
                }
            }
        }
    } else if r.subject == SUBJ_HEART {
        for y in img.h {
            for x in img.w {
                let nx = ((x as f32 + 0.5) - cx) / (s * 0.34);
                let ny = -((y as f32 + 0.5) - cy * 1.08) / (s * 0.34);
                let a = nx * nx + ny * ny - 1.0;
                if a * a * a - nx * nx * ny * ny * ny <= 0.0 {
                    img_io::set_px(img, x, y, c1[0], c1[1], c1[2], 255);
                }
            }
        }
    } else if r.subject == SUBJ_BOLT {
        img_io::fill_triangle(img, s * 0.58, s * 0.12, s * 0.24, s * 0.54, s * 0.52, s * 0.54, c1[0], c1[1], c1[2], 255);
        img_io::fill_triangle(img, s * 0.42, s * 0.88, s * 0.76, s * 0.46, s * 0.48, s * 0.46, c2[0], c2[1], c2[2], 255);
    } else {
        // Crisp 5-point star / emblem icon
        let r_out = s * 0.38;
        let r_in = s * 0.17;
        for i in 5 {
            let a0 = ((i as f32) * 72.0 - 90.0) * 0.01745329;
            let a1 = (((i as f32) * 72.0 + 36.0) - 90.0) * 0.01745329;
            let a2 = (((i as f32) * 72.0 - 36.0) - 90.0) * 0.01745329;
            img_io::fill_triangle(
                img,
                cx, cy,
                cx + cos(a0) * r_out, cy + sin(a0) * r_out,
                cx + cos(a1) * r_in, cy + sin(a1) * r_in,
                c1[0], c1[1], c1[2], 255
            );
            img_io::fill_triangle(
                img,
                cx, cy,
                cx + cos(a0) * r_out, cy + sin(a0) * r_out,
                cx + cos(a2) * r_in, cy + sin(a2) * r_in,
                c2[0], c2[1], c2[2], 255
            );
        }
    }
}

fn generate_tileset(r: Recipe2D) -> img_io::Image {
    let n = r.size;
    var img = img_io::new_image(n, n, 24, 26, 34, 255);
    let tile = max(16, n / 4);
    let grass = r.primary;
    let stone = r.secondary;
    let accent = r.accent;

    for gy: i32 in 4 {
        for gx: i32 in 4 {
            let tid = gy * 4 + gx;
            for py: i32 in tile {
                for px: i32 in tile {
                    let u = (px as f32) / (tile as f32);
                    let v = (py as f32) / (tile as f32);
                    let noise = noise_2d::tile_fbm(u, v, 4, 3, r.seed + (tid as! u32) * 37);
                    let border = px < 2 || py < 2 || px >= tile - 2 || py >= tile - 2;
                    var col = grass;
                    if tid >= 4 && tid < 8 {
                        col = stone;
                    } else if tid >= 8 && tid < 12 {
                        // Grass-to-stone transition tiles
                        let edge = if (tid % 2) == 0 { u } else { v };
                        col = if edge + (noise - 0.5) * 0.25 > 0.5 { stone } else { grass };
                    } else if tid >= 12 {
                        // Accent / water / dungeon floor tiles
                        col = accent;
                    }
                    let shade = if border { 0.72 as f32 } else { 0.80 + 0.35 * noise };
                    img_io::set_px(
                        img,
                        gx * tile + px,
                        gy * tile + py,
                        img_io::clamp_u8((col[0] as f32) * shade),
                        img_io::clamp_u8((col[1] as f32) * shade),
                        img_io::clamp_u8((col[2] as f32) * shade),
                        255
                    );
                }
            }
        }
    }
    return img;
}

fn generate_pattern(r: Recipe2D) -> img_io::Image {
    let n = r.size;
    var img = img_io::new_image(n, n, r.secondary[0], r.secondary[1], r.secondary[2], 255);
    let cells = 6;
    for y in n {
        let v = (y as f32) / (n as f32);
        for x in n {
            let u = (x as f32) / (n as f32);
            let gx = fract(u * (cells as f32)) - 0.5;
            let gy = fract(v * (cells as f32)) - 0.5;
            let d = abs(gx) + abs(gy); // geometric diamond motif
            let ring = abs(d - 0.34);
            let col = if d < 0.16 {
                r.accent
            } else if ring < 0.055 {
                r.primary
            } else {
                r.secondary
            };
            img_io::set_px(img, x, y, col[0], col[1], col[2], 255);
        }
    }
    return img;
}

// Render one 2D asset frame according to Recipe2D
fn render_2d_asset(r: Recipe2D) -> img_io::Image {
    if r.preset == PRESET_TILESET {
        return generate_tileset(r);
    }
    if r.preset == PRESET_PATTERN {
        return generate_pattern(r);
    }

    let size = max(64, r.size);
    var img = img_io::new_image(size, size, 0, 0, 0, 0);
    let bob = sin((r.frame_idx as f32) * 1.5707963);

    if r.preset == PRESET_UI_ICON {
        draw_ui_icon(img, r);
    } else if r.preset == PRESET_BADGE {
        draw_shield_or_badge(img, r, true);
    } else {
        // Sprite or Pixel Art
        if r.subject == SUBJ_POTION {
            draw_potion(img, r, bob);
        } else if r.subject == SUBJ_SWORD {
            draw_sword(img, r, bob);
        } else if r.subject == SUBJ_SHIELD {
            draw_shield_or_badge(img, r, false);
        } else if r.subject == SUBJ_CRYSTAL {
            draw_crystal(img, r, bob);
        } else if r.subject == SUBJ_SLIME {
            draw_slime_or_knight(img, r, false, bob);
        } else if r.subject == SUBJ_KNIGHT {
            draw_slime_or_knight(img, r, true, bob);
        } else if r.subject == SUBJ_TREE {
            draw_tree_2d(img, r);
        } else if r.subject == SUBJ_CHEST {
            draw_chest_2d(img, r);
        } else {
            draw_ui_icon(img, r);
        }
    }

    if r.preset == PRESET_PIXEL_ART || r.pixel_grid > 0 {
        let grid = if r.pixel_grid > 0 { r.pixel_grid } else { 32 };
        let px = img_io::pixelize_and_outline(img, grid, 6, true);
        return img_io::resize_nearest(px, size, size);
    }
    return img;
}

// Sprite Sheet Packer (4-frame idle animation strip + JSON atlas metadata for Unity/Unreal/Godot)
fn generate_spritesheet_and_atlas(
    r: Recipe2D,
    name: const u8[:],
    png_path: const u8[:],
    json_path: const u8[:],
    frames: i32 = 4
) -> bool {
    let fw = if r.pixel_grid > 0 { r.pixel_grid } else { min(256, r.size) };
    let fh = fw;
    var sheet = img_io::new_image(fw * frames, fh, 0, 0, 0, 0);

    var atlas: u8[>..] = [];
    format(atlas, "{\n  \"image\": \"", png_path, "\",\n  \"frame_width\": ", fw,
           ",\n  \"frame_height\": ", fh, ",\n  \"frames\": [\n");

    for f: i32 in frames {
        var fr = r;
        fr.frame_idx = f;
        fr.size = fw;
        let frame_img = render_2d_asset(fr);
        for y: i32 in fh {
            for x: i32 in fw {
                let c = img_io::get_px(frame_img, x, y);
                img_io::set_px(sheet, f * fw + x, y, c[0], c[1], c[2], c[3]);
            }
        }
        format(atlas, "    { \"name\": \"", name, "_frame_", f, "\", \"x\": ", f * fw,
               ", \"y\": 0, \"w\": ", fw, ", \"h\": ", fh, " }");
        if f + 1 < frames { atlas.append(","); }
        atlas.append("\n");
    }
    atlas.append("  ]\n}\n");

    let ok1 = img_io::save_png(sheet, png_path);
    let ok2 = write_file(json_path, atlas);
    return ok1 && ok2;
}
