// 100% Pure-Goose Image Decoder: PNG (full RFC 1951 Inflate: stored, fixed & dynamic Huffman,
// all 5 PNG scanline filters, RGB/RGBA/Gray/GrayAlpha/Indexed) + BMP (24/32-bit) + TGA (24/32-bit).
// Zero C dependencies — runs directly via Goose JIT on Windows/Linux/macOS with NO C compiler!
namespace img_decode;

import std;
import binary;

struct BitReader {
    data_pos: i64,
    bit_buf: u32,
    bit_cnt: i32,
}

fn br_ensure(br: BitReader&, src: const u8[:], n: i32) {
    while br.bit_cnt < n && br.data_pos < src.len {
        br.bit_buf |= (src[br.data_pos] as u32) << (br.bit_cnt as! u32);
        br.data_pos++;
        br.bit_cnt += 8;
    }
}

fn br_bits(br: BitReader&, src: const u8[:], n: i32) -> u32 {
    if n <= 0 { return 0; }
    br_ensure(br, src, n);
    let mask: u32 = ((1 as u32) << (n as! u32)) - 1;
    let v = br.bit_buf & mask;
    br.bit_buf >>= n as! u32;
    br.bit_cnt -= n;
    return v;
}

fn br_align(br: BitReader&) {
    let drop = br.bit_cnt & 7;
    if drop > 0 {
        br.bit_buf >>= drop as! u32;
        br.bit_cnt -= drop;
    }
}

// Canonical Huffman table (max 15-bit codes, max 288 symbols)
struct Huff {
    counts: i32[16],
    symbols: u16[288],
    max_bits: i32,
}

fn huff_build(lens: const u8[:], count: i32) -> Huff, bool {
    var h = Huff { counts: [0; 16], symbols: [0; 288], max_bits: 0 };
    for i: i32 in count {
        let l = lens[i] as i32;
        if l > 15 { return h, false; }
        if l > 0 {
            h.counts[l]++;
            if l > h.max_bits { h.max_bits = l; }
        }
    }
    var offs: i32[16] = [0; 16];
    var sum: i32 = 0;
    for b: i32 in 1..16 {
        offs[b] = sum;
        sum += h.counts[b];
    }
    for i: i32 in count {
        let l = lens[i] as i32;
        if l > 0 {
            h.symbols[offs[l]] = i as! u16;
            offs[l]++;
        }
    }
    return h, true;
}

fn huff_decode(h: const Huff&, br: BitReader&, src: const u8[:]) -> i32, bool {
    var code: i32 = 0;
    var first: i32 = 0;
    var index: i32 = 0;
    for len: i32 in 1..16 {
        code = (code << 1) | (br_bits(br, src, 1) as! i32);
        let cnt = h.counts[len];
        if code - cnt < first {
            return h.symbols[index + (code - first)] as i32, true;
        }
        index += cnt;
        first = (first + cnt) << 1;
    }
    return -1, false;
}

// Full RFC 1950/1951 Zlib Inflate (Uncompressed, Fixed Huffman, Dynamic Huffman)
fn zlib_inflate(zdata: const u8[:], out: u8[>..]&) -> bool {
    if zdata.len < 6 { return false; }
    let cmf = zdata[0];
    let flg = zdata[1];
    if (cmf & 0x0F) != 8 { return false; }
    if (((cmf as u32) * 256 + (flg as u32)) % 31) != 0 { return false; }
    var start: i64 = 2;
    if (flg & 0x20) != 0 { start += 4; }
    if start >= zdata.len { return false; }

    var br = BitReader { data_pos: start, bit_buf: 0, bit_cnt: 0 };

    let len_base: i32[29] = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
        35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
    ];
    let len_extra: i32[29] = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
        3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
    ];
    let dist_base: i32[30] = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
        257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
    ];
    let dist_extra: i32[30] = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
        7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
    ];
    let cl_order: i32[19] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

    var bfinal: u32 = 0;
    while bfinal == 0 {
        bfinal = br_bits(br, zdata, 1);
        let btype = br_bits(br, zdata, 2);

        if btype == 0 {
            // Uncompressed stored block
            br_align(br);
            let blen = br_bits(br, zdata, 16) as i64;
            let _nlen = br_bits(br, zdata, 16);
            // Flush any bytes buffered in bit_buf back to data_pos
            let back = (br.bit_cnt / 8) as i64;
            br.data_pos -= back;
            br.bit_buf = 0;
            br.bit_cnt = 0;
            if br.data_pos + blen > zdata.len { return false; }
            out.append(zdata[br.data_pos..br.data_pos + blen]);
            br.data_pos += blen;
        } else if btype == 1 || btype == 2 {
            var lit_lens: u8[288] = [0; 288];
            var dist_lens: u8[32] = [0; 32];
            var nlit: i32 = 288;
            var ndist: i32 = 32;

            if btype == 1 {
                for i: i32 in 0..144 { lit_lens[i] = 8; }
                for i: i32 in 144..256 { lit_lens[i] = 9; }
                for i: i32 in 256..280 { lit_lens[i] = 7; }
                for i: i32 in 280..288 { lit_lens[i] = 8; }
                for i: i32 in 32 { dist_lens[i] = 5; }
            } else {
                nlit = (br_bits(br, zdata, 5) as! i32) + 257;
                ndist = (br_bits(br, zdata, 5) as! i32) + 1;
                let nclen = (br_bits(br, zdata, 4) as! i32) + 4;
                if nlit > 288 || ndist > 32 { return false; }

                var cl_lens: u8[19] = [0; 19];
                for i: i32 in nclen {
                    cl_lens[cl_order[i]] = br_bits(br, zdata, 3) as! u8;
                }
                let cl_huff, cok = huff_build(cl_lens[..], 19);
                if !cok { return false; }

                var all_lens: u8[320] = [0; 320];
                let total_l = nlit + ndist;
                var idx: i32 = 0;
                while idx < total_l {
                    let sym, sok = huff_decode(cl_huff, br, zdata);
                    if !sok { return false; }
                    if sym < 16 {
                        all_lens[idx] = sym as! u8;
                        idx++;
                    } else if sym == 16 {
                        if idx == 0 { return false; }
                        let rep = (br_bits(br, zdata, 2) as! i32) + 3;
                        let prev = all_lens[idx - 1];
                        for r in rep {
                            if idx < total_l { all_lens[idx] = prev; idx++; }
                        }
                    } else if sym == 17 {
                        let rep = (br_bits(br, zdata, 3) as! i32) + 3;
                        for r in rep {
                            if idx < total_l { all_lens[idx] = 0; idx++; }
                        }
                    } else if sym == 18 {
                        let rep = (br_bits(br, zdata, 7) as! i32) + 11;
                        for r in rep {
                            if idx < total_l { all_lens[idx] = 0; idx++; }
                        }
                    } else {
                        return false;
                    }
                }
                for i: i32 in nlit { lit_lens[i] = all_lens[i]; }
                for i: i32 in ndist { dist_lens[i] = all_lens[nlit + i]; }
            }

            let lit_h, lok = huff_build(lit_lens[..], nlit);
            let dist_h, dok = huff_build(dist_lens[..], ndist);
            if !lok || !dok { return false; }

            loop {
                let sym, sok = huff_decode(lit_h, br, zdata);
                if !sok { return false; }
                if sym < 256 {
                    out.push(sym as! u8);
                } else if sym == 256 {
                    break;
                } else {
                    let li = sym - 257;
                    if li < 0 || li >= 29 { return false; }
                    let mlen = len_base[li] + (br_bits(br, zdata, len_extra[li]) as! i32);
                    let di, diok = huff_decode(dist_h, br, zdata);
                    if !diok || di < 0 || di >= 30 { return false; }
                    let dist = dist_base[di] + (br_bits(br, zdata, dist_extra[di]) as! i32);
                    if (dist as i64) > out.len { return false; }
                    for k in mlen {
                        let b = out[out.len - (dist as i64)];
                        out.push(b);
                    }
                }
            }
        } else {
            return false;
        }
    }
    return true;
}

fn paeth(a: i32, b: i32, c: i32) -> i32 {
    let p = a + b - c;
    let pa = abs(p - a);
    let pb = abs(p - b);
    let pc = abs(p - c);
    if pa <= pb && pa <= pc { return a; }
    if pb <= pc { return b; }
    return c;
}

// Decode PNG bytes into RGBA8 pixels
fn decode_png(data: const u8[:], out_w: i32&, out_h: i32&, out_px: u8[>..]&) -> bool {
    if data.len < 33 { return false; }
    if data[0] != 137 || data[1] != 80 || data[2] != 78 || data[3] != 71 { return false; }

    var w: i32 = 0;
    var h: i32 = 0;
    var bit_depth: u8 = 0;
    var color_type: u8 = 0;
    var idat: u8[>..] = [];
    var plte: u8[>..] = [];
    var trns: u8[>..] = [];

    var pos: i64 = 8;
    while pos + 12 <= data.len {
        let clen = binary::u32be(data, pos) as i64;
        let tag = data[pos + 4..pos + 8];
        let payload_start = pos + 8;
        if payload_start + clen + 4 > data.len { break; }
        let payload = data[payload_start..payload_start + clen];
        pos = payload_start + clen + 4;

        if tag == "IHDR" && clen >= 13 {
            w = binary::u32be(payload, 0) as! i32;
            h = binary::u32be(payload, 4) as! i32;
            bit_depth = payload[8];
            color_type = payload[9];
            if payload[12] != 0 { return false; } // non-interlaced only
        } else if tag == "IDAT" {
            idat.append(payload);
        } else if tag == "PLTE" {
            plte.append(payload);
        } else if tag == "tRNS" {
            trns.append(payload);
        } else if tag == "IEND" {
            break;
        }
    }

    if w <= 0 || h <= 0 || bit_depth != 8 || idat.len == 0 { return false; }
    var bpp: i32 = 4;
    if color_type == 0 { bpp = 1; }
    else if color_type == 2 { bpp = 3; }
    else if color_type == 3 { bpp = 1; }
    else if color_type == 4 { bpp = 2; }
    else if color_type == 6 { bpp = 4; }
    else { return false; }

    var raw: u8[>..] = [];
    if !zlib_inflate(idat[..], raw) { return false; }

    let stride = (w as i64) * (bpp as i64);
    if raw.len < (h as i64) * (stride + 1) { return false; }

    var recon: u8[>..] = [];
    for i in (h as i64) * stride { recon.push(0); }

    for y: i32 in h {
        let src_row = (y as i64) * (stride + 1);
        let dst_row = (y as i64) * stride;
        let ftype = raw[src_row];
        for x: i64 in stride {
            let rv = raw[src_row + 1 + x] as i32;
            let a = if x >= (bpp as i64) { recon[dst_row + x - (bpp as i64)] as i32 } else { 0 };
            let b = if y > 0 { recon[dst_row - stride + x] as i32 } else { 0 };
            let c = if y > 0 && x >= (bpp as i64) { recon[dst_row - stride + x - (bpp as i64)] as i32 } else { 0 };
            var val: i32 = rv;
            if ftype == 1 { val = (rv + a) & 255; }
            else if ftype == 2 { val = (rv + b) & 255; }
            else if ftype == 3 { val = (rv + ((a + b) >> 1)) & 255; }
            else if ftype == 4 { val = (rv + paeth(a, b, c)) & 255; }
            recon[dst_row + x] = val as! u8;
        }
    }

    out_w = w;
    out_h = h;
    out_px.resize(0);
    for y: i32 in h {
        let row = (y as i64) * stride;
        for x: i32 in w {
            let off = row + (x as i64) * (bpp as i64);
            if color_type == 6 {
                out_px.push(recon[off]); out_px.push(recon[off + 1]);
                out_px.push(recon[off + 2]); out_px.push(recon[off + 3]);
            } else if color_type == 2 {
                out_px.push(recon[off]); out_px.push(recon[off + 1]);
                out_px.push(recon[off + 2]); out_px.push(255);
            } else if color_type == 0 {
                let g = recon[off];
                out_px.push(g); out_px.push(g); out_px.push(g); out_px.push(255);
            } else if color_type == 4 {
                let g = recon[off]; let a = recon[off + 1];
                out_px.push(g); out_px.push(g); out_px.push(g); out_px.push(a);
            } else if color_type == 3 {
                let pi = (recon[off] as i64) * 3;
                if pi + 2 < plte.len {
                    out_px.push(plte[pi]); out_px.push(plte[pi + 1]); out_px.push(plte[pi + 2]);
                } else {
                    out_px.push(0); out_px.push(0); out_px.push(0);
                }
                let alpha: u8 = if (recon[off] as i64) < trns.len { trns[recon[off]] } else { 255 };
                out_px.push(alpha);
            }
        }
    }
    return true;
}

// Decode uncompressed 24-bit or 32-bit Windows BMP into RGBA8
fn decode_bmp(data: const u8[:], out_w: i32&, out_h: i32&, out_px: u8[>..]&) -> bool {
    if data.len < 54 || data[0] != 'B' || data[1] != 'M' { return false; }
    let pix_off = binary::u32le(data, 10) as i64;
    let w = binary::u32le(data, 18) as! i32;
    let raw_h = binary::u32le(data, 22) as! i32;
    let top_down = raw_h < 0;
    let h = abs(raw_h);
    let bpp = binary::u16le(data, 28) as i32;
    if w <= 0 || h <= 0 || (bpp != 24 && bpp != 32) { return false; }

    let bytes_pp = bpp / 8;
    let row_stride = (((w * bytes_pp) + 3) / 4) * 4;
    if pix_off + (h as i64) * (row_stride as i64) > data.len { return false; }

    out_w = w;
    out_h = h;
    out_px.resize(0);
    for y: i32 in h {
        let sy = if top_down { y } else { h - 1 - y };
        let r_off = pix_off + (sy as i64) * (row_stride as i64);
        for x: i32 in w {
            let p = r_off + (x as i64) * (bytes_pp as i64);
            let b = data[p]; let g = data[p + 1]; let r = data[p + 2];
            let a: u8 = if bytes_pp == 4 { data[p + 3] } else { 255 };
            out_px.push(r); out_px.push(g); out_px.push(b); out_px.push(a);
        }
    }
    return true;
}

// Decode uncompressed true-color 24/32-bit TGA into RGBA8
fn decode_tga(data: const u8[:], out_w: i32&, out_h: i32&, out_px: u8[>..]&) -> bool {
    if data.len < 18 || data[2] != 2 { return false; }
    let id_len = data[0] as i64;
    let w = binary::u16le(data, 12) as i32;
    let h = binary::u16le(data, 14) as i32;
    let bpp = data[16] as i32;
    let top_down = (data[17] & 0x20) != 0;
    if w <= 0 || h <= 0 || (bpp != 24 && bpp != 32) { return false; }

    let bytes_pp = bpp / 8;
    let start = 18 + id_len;
    if start + (w as i64) * (h as i64) * (bytes_pp as i64) > data.len { return false; }

    out_w = w;
    out_h = h;
    out_px.resize(0);
    for y: i32 in h {
        let sy = if top_down { y } else { h - 1 - y };
        let r_off = start + (sy as i64) * (w as i64) * (bytes_pp as i64);
        for x: i32 in w {
            let p = r_off + (x as i64) * (bytes_pp as i64);
            let b = data[p]; let g = data[p + 1]; let r = data[p + 2];
            let a: u8 = if bytes_pp == 4 { data[p + 3] } else { 255 };
            out_px.push(r); out_px.push(g); out_px.push(b); out_px.push(a);
        }
    }
    return true;
}

fn decode_any(data: const u8[:], out_w: i32&, out_h: i32&, out_px: u8[>..]&) -> bool {
    if decode_png(data, out_w, out_h, out_px) { return true; }
    if decode_bmp(data, out_w, out_h, out_px) { return true; }
    return decode_tga(data, out_w, out_h, out_px);
}
