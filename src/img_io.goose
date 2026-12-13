// Pure-Goose RGBA Image buffer, PNG encoder (valid standard PNG with CRC32 + Adler32),
// stb_image decoder bridge, background removal, pixel-art quantization + outline,
// bilinear/nearest resize, and Raster-to-SVG vectorizer.
namespace img_io;

import std;
import math;
import os;
import binary;
import ffi;

extern fn stbi_decode_rgba(src: const u8[:], out_w: i32&, out_h: i32&) -> u64 = "gf_stbi_decode_rgba";
extern fn stbi_free(ptr: u64) = "gf_stbi_free";

// Single resizable array per struct (idiomatic Goose).
struct Image {
    w: i32,
    h: i32,
    pixels: u8[>..],
}

fn new_image(w: i32, h: i32, r: u8 = 0, g: u8 = 0, b: u8 = 0, a: u8 = 0) -> Image {
    var img = Image { w: w, h: h, pixels: [] };
    let total = (w as i64) * (h as i64);
    for i in total {
        img.pixels.push(r);
        img.pixels.push(g);
        img.pixels.push(b);
        img.pixels.push(a);
    }
    return img;
}

fn clone_image(src: const Image&) -> Image {
    var img = Image { w: src.w, h: src.h, pixels: [] };
    img.pixels.append(src.pixels[..]);
    return img;
}

fn clamp_u8(v: f32) -> u8 {
    if v <= 0.0 { return 0; }
    if v >= 255.0 { return 255; }
    return (v + 0.5) as! u8;
}

fn clamp_u8_i(v: i64) -> u8 {
    if v <= 0 { return 0; }
    if v >= 255 { return 255; }
    return v as! u8;
}

fn set_px(img: Image&, x: i32, y: i32, r: u8, g: u8, b: u8, a: u8) {
    if x < 0 || y < 0 || x >= img.w || y >= img.h { return; }
    let idx = ((y as i64) * (img.w as i64) + (x as i64)) * 4;
    img.pixels[idx] = r;
    img.pixels[idx + 1] = g;
    img.pixels[idx + 2] = b;
    img.pixels[idx + 3] = a;
}

fn blend_px(img: Image&, x: i32, y: i32, r: u8, g: u8, b: u8, a: u8) {
    if x < 0 || y < 0 || x >= img.w || y >= img.h || a == 0 { return; }
    let idx = ((y as i64) * (img.w as i64) + (x as i64)) * 4;
    if a == 255 {
        img.pixels[idx] = r;
        img.pixels[idx + 1] = g;
        img.pixels[idx + 2] = b;
        img.pixels[idx + 3] = 255;
        return;
    }
    let af: f32 = (a as f32) / 255.0;
    let inv: f32 = 1.0 - af;
    let da: f32 = (img.pixels[idx + 3] as f32) / 255.0;
    let out_a = af + da * inv;
    if out_a <= 0.0001 { return; }
    let sr = (r as f32) * af + (img.pixels[idx] as f32) * da * inv;
    let sg = (g as f32) * af + (img.pixels[idx + 1] as f32) * da * inv;
    let sb = (b as f32) * af + (img.pixels[idx + 2] as f32) * da * inv;
    img.pixels[idx] = clamp_u8(sr / out_a);
    img.pixels[idx + 1] = clamp_u8(sg / out_a);
    img.pixels[idx + 2] = clamp_u8(sb / out_a);
    img.pixels[idx + 3] = clamp_u8(out_a * 255.0);
}

fn get_px(img: const Image&, x: i32, y: i32) -> u8[4] {
    var cx = x;
    var cy = y;
    if cx < 0 { cx = 0; }
    if cy < 0 { cy = 0; }
    if cx >= img.w { cx = img.w - 1; }
    if cy >= img.h { cy = img.h - 1; }
    let idx = ((cy as i64) * (img.w as i64) + (cx as i64)) * 4;
    return [img.pixels[idx], img.pixels[idx + 1], img.pixels[idx + 2], img.pixels[idx + 3]];
}

fn luma_px(c: u8[4]) -> f32 {
    return (0.299 * (c[0] as f32) + 0.587 * (c[1] as f32) + 0.114 * (c[2] as f32)) / 255.0;
}

// --- Pure-Goose Drawing Primitives ---

fn fill_rect(img: Image&, x0: i32, y0: i32, w: i32, h: i32, r: u8, g: u8, b: u8, a: u8) {
    for dy in h {
        for dx in w {
            blend_px(img, x0 + dx, y0 + dy, r, g, b, a);
        }
    }
}

fn fill_circle(img: Image&, cx: f32, cy: f32, rad: f32, r: u8, g: u8, b: u8, a: u8) {
    let x0 = (cx - rad - 1.0) as! i32;
    let x1 = (cx + rad + 1.0) as! i32;
    let y0 = (cy - rad - 1.0) as! i32;
    let y1 = (cy + rad + 1.0) as! i32;
    let r2 = rad * rad;
    for y in y0..y1 + 1 {
        for x in x0..x1 + 1 {
            let dx = (x as f32 + 0.5) - cx;
            let dy = (y as f32 + 0.5) - cy;
            if dx * dx + dy * dy <= r2 {
                blend_px(img, x, y, r, g, b, a);
            }
        }
    }
}

fn fill_ellipse_shaded(
    img: Image&, cx: f32, cy: f32, rx: f32, ry: f32,
    r: u8, g: u8, b: u8, a: u8, gloss: f32
) {
    let x0 = (cx - rx - 1.0) as! i32;
    let x1 = (cx + rx + 1.0) as! i32;
    let y0 = (cy - ry - 1.0) as! i32;
    let y1 = (cy + ry + 1.0) as! i32;
    for y in y0..y1 + 1 {
        for x in x0..x1 + 1 {
            let nx = ((x as f32 + 0.5) - cx) / max(rx, 0.001 as f32);
            let ny = ((y as f32 + 0.5) - cy) / max(ry, 0.001 as f32);
            let d2 = nx * nx + ny * ny;
            if d2 <= 1.0 {
                let nz = sqrt(max(0.0 as f32, 1.0 - d2));
                // Key light from upper-left
                let l = max(0.0 as f32, -0.45 * nx - 0.55 * ny + 0.70 * nz);
                let rim = pow(1.0 - nz, 3.0 as f32) * 0.25;
                let spec = pow(max(0.0 as f32, -0.35 * nx - 0.45 * ny + 0.82 * nz), 16.0 as f32) * gloss;
                let shade = 0.35 + 0.75 * l + rim;
                let cr = clamp_u8((r as f32) * shade + spec * 255.0);
                let cg = clamp_u8((g as f32) * shade + spec * 255.0);
                let cb = clamp_u8((b as f32) * shade + spec * 255.0);
                blend_px(img, x, y, cr, cg, cb, a);
            }
        }
    }
}

fn draw_line(img: Image&, x0: i32, y0: i32, x1: i32, y1: i32, thickness: i32, r: u8, g: u8, b: u8, a: u8) {
    let dx = (x1 - x0) as f32;
    let dy = (y1 - y0) as f32;
    let steps = max(abs(x1 - x0), abs(y1 - y0));
    if steps == 0 {
        fill_circle(img, x0 as f32, y0 as f32, max(1, thickness) as f32 * 0.5, r, g, b, a);
        return;
    }
    let rad = max(1, thickness) as f32 * 0.5;
    for i in 0..steps + 1 {
        let t = (i as f32) / (steps as f32);
        fill_circle(img, (x0 as f32) + dx * t, (y0 as f32) + dy * t, rad, r, g, b, a);
    }
}

fn fill_triangle(
    img: Image&,
    x0: f32, y0: f32, x1: f32, y1: f32, x2: f32, y2: f32,
    r: u8, g: u8, b: u8, a: u8
) {
    let min_x = max(0, min(x0, min(x1, x2)) as! i32);
    let max_x = min(img.w - 1, (max(x0, max(x1, x2)) + 1.0) as! i32);
    let min_y = max(0, min(y0, min(y1, y2)) as! i32);
    let max_y = min(img.h - 1, (max(y0, max(y1, y2)) + 1.0) as! i32);
    let area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
    if abs(area) < 0.0001 { return; }
    for y in min_y..max_y + 1 {
        for x in min_x..max_x + 1 {
            let px = x as f32 + 0.5;
            let py = y as f32 + 0.5;
            let w0 = ((x1 - px) * (y2 - py) - (y1 - py) * (x2 - px)) / area;
            let w1 = ((x2 - px) * (y0 - py) - (y2 - py) * (x0 - px)) / area;
            let w2 = 1.0 - w0 - w1;
            if w0 >= 0.0 && w1 >= 0.0 && w2 >= 0.0 {
                blend_px(img, x, y, r, g, b, a);
            }
        }
    }
}

// --- Pure-Goose PNG Encoder (IEEE CRC-32 + RFC 1950 zlib stored blocks) ---
// 100% compliant standard PNG readable by Unity, Unreal, Blender, browsers, PIL, stb_image.

fn crc32_update(crc_in: u32, data: const u8[:]) -> u32 {
    var crc = crc_in;
    for b in data {
        crc ^= b as u32;
        for k in 8 {
            if (crc & 1) != 0 {
                crc = (crc >> 1) ^ 0xEDB88320;
            } else {
                crc = crc >> 1;
            }
        }
    }
    return crc;
}

fn png_push_chunk(out: u8[>..]&, tag: const u8[:], payload: const u8[:]) {
    binary::write_u32be(out, payload.len as! u32);
    out.append(tag);
    out.append(payload);
    var crc: u32 = 0xFFFFFFFF;
    crc = crc32_update(crc, tag);
    crc = crc32_update(crc, payload);
    binary::write_u32be(out, ~crc);
}

fn encode_png(img: const Image&, out: u8[>..]&) {
    // PNG signature
    let sig: u8[8] = [137, 80, 78, 71, 13, 10, 26, 10];
    out.append(sig);

    // IHDR chunk (RGBA8 = color type 6)
    var ihdr: u8[>..] = [];
    binary::write_u32be(ihdr, img.w as! u32);
    binary::write_u32be(ihdr, img.h as! u32);
    ihdr.push(8); // bit depth
    ihdr.push(6); // RGBA
    ihdr.push(0); // compression
    ihdr.push(0); // filter
    ihdr.push(0); // interlace
    png_push_chunk(out, "IHDR", ihdr);

    // Raw filtered scanlines (filter byte 0 per row)
    let row_bytes = (img.w as i64) * 4;
    var raw: u8[>..] = [];
    for y in img.h {
        raw.push(0); // Filter None
        let start = (y as i64) * row_bytes;
        raw.append(img.pixels[start..start + row_bytes]);
    }

    // Adler-32 over raw scanlines
    var s1: u32 = 1;
    var s2: u32 = 0;
    for b in raw {
        s1 = (s1 + (b as u32)) % 65521;
        s2 = (s2 + s1) % 65521;
    }
    let adler = (s2 << 16) | s1;

    // Zlib stream with uncompressed deflate blocks (max 65535 bytes per block)
    var zlib: u8[>..] = [];
    zlib.push(0x78); // CMF: deflate, 32K window
    zlib.push(0x01); // FLG: no dict, check bits

    var pos: i64 = 0;
    let total = raw.len;
    while pos < total {
        let remain = total - pos;
        let block_len = if remain > 65535 { 65535 } else { remain };
        let is_final: u8 = if pos + block_len >= total { 1 } else { 0 };
        zlib.push(is_final);
        let bl16 = block_len as! u16;
        let nbl16 = ~bl16;
        binary::write_u16le(zlib, bl16);
        binary::write_u16le(zlib, nbl16);
        zlib.append(raw[pos..pos + block_len]);
        pos += block_len;
    }
    if total == 0 {
        zlib.push(1);
        binary::write_u16le(zlib, 0);
        binary::write_u16le(zlib, 65535);
    }
    binary::write_u32be(zlib, adler);

    png_push_chunk(out, "IDAT", zlib);
    var empty: u8[>..] = [];
    png_push_chunk(out, "IEND", empty);
}

fn save_png(img: const Image&, path: const u8[:]) -> bool {
    var bytes: u8[>..] = [];
    encode_png(img, bytes);
    return write_file(path, bytes);
}

fn load_image(path: const u8[:]) -> Image, bool {
    var file_bytes: u8[>..] = [];
    if !read_file(path, file_bytes) {
        return Image { w: 0, h: 0, pixels: [] }, false;
    }
    var w: i32 = 0;
    var h: i32 = 0;
    let ptr = stbi_decode_rgba(file_bytes, w, h);
    if ptr == 0 || w <= 0 || h <= 0 {
        return Image { w: 0, h: 0, pixels: [] }, false;
    }
    var img = Image { w: w, h: h, pixels: [] };
    let n = (w as i64) * (h as i64) * 4;
    let ok = ffi::bytes(ptr, n, img.pixels);
    stbi_free(ptr);
    return img, ok;
}

// --- Post-Processing: Resize, Background Removal, Pixel Art, Outline, SVG ---

fn resize_nearest(src: const Image&, nw: i32, nh: i32) -> Image {
    var dst = new_image(nw, nh);
    for y in nh {
        let sy = ((y as i64) * (src.h as i64)) / max(1 as i64, nh as i64);
        for x in nw {
            let sx = ((x as i64) * (src.w as i64)) / max(1 as i64, nw as i64);
            let c = get_px(src, sx as! i32, sy as! i32);
            set_px(dst, x, y, c[0], c[1], c[2], c[3]);
        }
    }
    return dst;
}

fn resize_bilinear(src: const Image&, nw: i32, nh: i32) -> Image {
    var dst = new_image(nw, nh);
    let sx_scale = (src.w as f32) / max(1.0 as f32, nw as f32);
    let sy_scale = (src.h as f32) / max(1.0 as f32, nh as f32);
    for y in nh {
        let fy = ((y as f32) + 0.5) * sy_scale - 0.5;
        let y0 = floor(fy) as! i32;
        let ty = fy - (y0 as f32);
        for x in nw {
            let fx = ((x as f32) + 0.5) * sx_scale - 0.5;
            let x0 = floor(fx) as! i32;
            let tx = fx - (x0 as f32);
            let c00 = get_px(src, x0, y0);
            let c10 = get_px(src, x0 + 1, y0);
            let c01 = get_px(src, x0, y0 + 1);
            let c11 = get_px(src, x0 + 1, y0 + 1);
            var out_c: u8[4] = [0; 4];
            for ch in 4 {
                let top = (c00[ch] as f32) * (1.0 - tx) + (c10[ch] as f32) * tx;
                let bot = (c01[ch] as f32) * (1.0 - tx) + (c11[ch] as f32) * tx;
                out_c[ch] = clamp_u8(top * (1.0 - ty) + bot * ty);
            }
            set_px(dst, x, y, out_c[0], out_c[1], out_c[2], out_c[3]);
        }
    }
    return dst;
}

// Corner-seeded iterative BFS flood-fill background removal (zero recursion, zero heap).
fn remove_bg_floodfill(img: Image&, tolerance: i32 = 34) {
    if img.w <= 0 || img.h <= 0 { return; }
    let bg = get_px(img, 0, 0);
    if bg[3] < 16 { return; } // Already transparent at corner

    let total = (img.w as i64) * (img.h as i64);
    var visited: u8[>..] = [];
    for i in total { visited.push(0); }

    var qx: i32[>..] = [];
    var qy: i32[>..] = [];

    let corners_x: i32[4] = [0, img.w - 1, 0, img.w - 1];
    let corners_y: i32[4] = [0, 0, img.h - 1, img.h - 1];
    for i in 4 {
        let cx = corners_x[i];
        let cy = corners_y[i];
        let c = get_px(img, cx, cy);
        let diff = abs(c[0] as i32 - bg[0] as i32) + abs(c[1] as i32 - bg[1] as i32) + abs(c[2] as i32 - bg[2] as i32);
        if diff <= tolerance * 3 || c[3] < 16 {
            let vi = (cy as i64) * (img.w as i64) + (cx as i64);
            if visited[vi] == 0 {
                visited[vi] = 1;
                qx.push(cx);
                qy.push(cy);
            }
        }
    }

    var head: i64 = 0;
    let dxs: i32[4] = [1, -1, 0, 0];
    let dys: i32[4] = [0, 0, 1, -1];
    while head < qx.len {
        let x = qx[head];
        let y = qy[head];
        head++;
        set_px(img, x, y, 0, 0, 0, 0);
        for d in 4 {
            let nx = x + dxs[d];
            let ny = y + dys[d];
            if nx >= 0 && ny >= 0 && nx < img.w && ny < img.h {
                let vi = (ny as i64) * (img.w as i64) + (nx as i64);
                if visited[vi] == 0 {
                    let nc = get_px(img, nx, ny);
                    let diff = abs(nc[0] as i32 - bg[0] as i32)
                             + abs(nc[1] as i32 - bg[1] as i32)
                             + abs(nc[2] as i32 - bg[2] as i32);
                    if diff <= tolerance * 3 || nc[3] < 16 {
                        visited[vi] = 1;
                        qx.push(nx);
                        qy.push(ny);
                    }
                }
            }
        }
    }
}

// Quantize RGB channels + crisp dark pixel-art outline around opaque silhouette.
fn pixelize_and_outline(src: const Image&, grid: i32, levels: i32 = 6, add_outline: bool = true) -> Image {
    var small = resize_nearest(src, grid, grid);
    let step = max(1, 255 / max(2, levels - 1));
    for y in small.h {
        for x in small.w {
            let c = get_px(small, x, y);
            if c[3] < 128 {
                set_px(small, x, y, 0, 0, 0, 0);
            } else {
                let qr = clamp_u8_i((((c[0] as i64) + (step as i64) / 2) / (step as i64)) * (step as i64));
                let qg = clamp_u8_i((((c[1] as i64) + (step as i64) / 2) / (step as i64)) * (step as i64));
                let qb = clamp_u8_i((((c[2] as i64) + (step as i64) / 2) / (step as i64)) * (step as i64));
                set_px(small, x, y, qr, qg, qb, 255);
            }
        }
    }
    if !add_outline { return small; }

    var outlined = clone_image(small);
    let dxs: i32[4] = [1, -1, 0, 0];
    let dys: i32[4] = [0, 0, 1, -1];
    for y in small.h {
        for x in small.w {
            let c = get_px(small, x, y);
            if c[3] == 0 {
                var touches_fg = false;
                for d in 4 {
                    let nx = x + dxs[d];
                    let ny = y + dys[d];
                    if nx >= 0 && ny >= 0 && nx < small.w && ny < small.h {
                        if get_px(small, nx, ny)[3] >= 128 {
                            touches_fg = true;
                            break;
                        }
                    }
                }
                if touches_fg {
                    set_px(outlined, x, y, 18, 20, 28, 255);
                }
            }
        }
    }
    return outlined;
}

fn hex_nibble(v: u8) -> u8 {
    if v < 10 { return ('0' as u8) + v; }
    return ('a' as u8) + (v - 10);
}

fn push_hex_color(out: u8[>..]&, r: u8, g: u8, b: u8) {
    out.push('#');
    out.push(hex_nibble(r >> 4));
    out.push(hex_nibble(r & 15));
    out.push(hex_nibble(g >> 4));
    out.push(hex_nibble(g & 15));
    out.push(hex_nibble(b >> 4));
    out.push(hex_nibble(b & 15));
}

// Run-length-encoded clean SVG vectorizer (great for UI icons, badges, pixel art).
fn save_svg_from_image(src: const Image&, path: const u8[:], grid: i32 = 48) -> bool {
    var small = pixelize_and_outline(src, grid, 8, false);
    var out: u8[>..] = [];
    format(out, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 ", grid, " ", grid,
           "\" width=\"512\" height=\"512\" shape-rendering=\"crispEdges\">\n");
    for y in small.h {
        var x: i32 = 0;
        while x < small.w {
            let c = get_px(small, x, y);
            if c[3] < 128 {
                x++;
                continue;
            }
            let x0 = x;
            while x < small.w {
                let nc = get_px(small, x, y);
                if nc[3] < 128 || nc[0] != c[0] || nc[1] != c[1] || nc[2] != c[2] {
                    break;
                }
                x++;
            }
            let rw = x - x0;
            format(out, "  <rect x=\"", x0, "\" y=\"", y, "\" width=\"", rw, "\" height=\"1\" fill=\"");
            push_hex_color(out, c[0], c[1], c[2]);
            out.append("\"/>\n");
        }
    }
    out.append("</svg>\n");
    return write_file(path, out);
}
