// Pure-Goose Neural Network Core (built from scratch, zero heap, zero external AI).
// Implements contiguous flat-buffer 2-layer MLP (Dense + ReLU/Tanh + Softmax/Sigmoid),
// exact analytical backpropagation (Cross-Entropy & MSE with L2 weight decay),
// and bilingual word + character-trigram feature hashing.
namespace neural;

import std;
import math;
import src.noise_2d;

// Single grow-only parameter buffer laid out contiguously:
// [ W1 (hid * in) | B1 (hid) | W2 (out * hid) | B2 (out) ]
struct Mlp {
    in_dim: i32,
    hid_dim: i32,
    out_dim: i32,
    params: f32[>..],
}

fn param_count(in_dim: i32, hid_dim: i32, out_dim: i32) -> i64 {
    return (hid_dim as i64) * (in_dim as i64)
         + (hid_dim as i64)
         + (out_dim as i64) * (hid_dim as i64)
         + (out_dim as i64);
}

fn mlp_new(in_dim: i32, hid_dim: i32, out_dim: i32, seed: u64) -> Mlp {
    var net = Mlp { in_dim: in_dim, hid_dim: hid_dim, out_dim: out_dim, params: [] };
    var rng = noise_2d::rng_new(seed);
    let scale1 = sqrt(2.0 / max(1.0 as f32, in_dim as f32));
    let scale2 = sqrt(2.0 / max(1.0 as f32, hid_dim as f32));

    let n_w1 = (hid_dim as i64) * (in_dim as i64);
    for i in n_w1 {
        net.params.push((noise_2d::rng_f32(rng) * 2.0 - 1.0) * scale1);
    }
    for i in hid_dim {
        net.params.push(0.01);
    }
    let n_w2 = (out_dim as i64) * (hid_dim as i64);
    for i in n_w2 {
        net.params.push((noise_2d::rng_f32(rng) * 2.0 - 1.0) * scale2);
    }
    for i in out_dim {
        net.params.push(0.0);
    }
    return net;
}

fn off_b1(net: const Mlp&) -> i64 { (net.hid_dim as i64) * (net.in_dim as i64) }
fn off_w2(net: const Mlp&) -> i64 { off_b1(net) + (net.hid_dim as i64) }
fn off_b2(net: const Mlp&) -> i64 { off_w2(net) + (net.out_dim as i64) * (net.hid_dim as i64) }

fn sigmoid(x: f32) -> f32 {
    let cx = clamp(x, -18.0 as f32, 18.0 as f32);
    return 1.0 / (1.0 + exp(-cx));
}

// Forward pass producing logits into `out` (appends out_dim floats) and hidden activations into `hid`.
fn mlp_forward_raw(net: const Mlp&, x: const f32[:], hid: f32[>..]&, out: f32[>..]&) {
    let b1 = off_b1(net);
    let w2 = off_w2(net);
    let b2 = off_b2(net);

    hid.resize(0);
    for h in net.hid_dim {
        var sum = net.params[b1 + h];
        let row = h * net.in_dim;
        for i in net.in_dim {
            sum += net.params[row + i] * x[i];
        }
        // LeakyReLU (slope 0.05) prevents dead neurons
        let act = if sum > 0.0 { sum } else { sum * 0.05 };
        hid.push(act);
    }

    out.resize(0);
    for o in net.out_dim {
        var sum = net.params[b2 + o];
        let row = w2 + o * net.hid_dim;
        for h in net.hid_dim {
            sum += net.params[row + h] * hid[h];
        }
        out.push(sum);
    }
}

fn softmax_inplace(logits: f32[:]) {
    if logits.len == 0 { return; }
    var m = logits[0];
    for i in 1..logits.len {
        if logits[i] > m { m = logits[i]; }
    }
    var sum: f32 = 0.0;
    for i in logits.len {
        let e = exp(clamp(logits[i] - m, -30.0 as f32, 30.0 as f32));
        logits[i] = e;
        sum += e;
    }
    let inv = 1.0 / max(1e-7 as f32, sum);
    for i in logits.len {
        logits[i] *= inv;
    }
}

fn mlp_predict_probs(net: const Mlp&, x: const f32[:], probs: f32[>..]&) -> i32, f32 {
    var hid: f32[>..] = [];
    mlp_forward_raw(net, x, hid, probs);
    softmax_inplace(probs[..]);
    var best_idx: i32 = 0;
    var best_p: f32 = -1.0;
    for i: i32 in net.out_dim {
        if probs[i] > best_p {
            best_p = probs[i];
            best_idx = i;
        }
    }
    return best_idx, best_p;
}

fn mlp_predict_scalar(net: const Mlp&, x: const f32[:]) -> f32 {
    var hid: f32[>..] = [];
    var out: f32[>..] = [];
    mlp_forward_raw(net, x, hid, out);
    return sigmoid(out[0]);
}

// Single SGD backpropagation step with Softmax Cross-Entropy loss + L2 weight decay.
fn mlp_train_ce(net: Mlp&, x: const f32[:], target_cls: i32, lr: f32, decay: f32 = 0.0002) -> f32 {
    var hid: f32[>..] = [];
    var probs: f32[>..] = [];
    mlp_forward_raw(net, x, hid, probs);
    softmax_inplace(probs[..]);

    let p_true = max(1e-6 as f32, probs[target_cls]);
    let loss = -log(p_true);

    let b1 = off_b1(net);
    let w2 = off_w2(net);
    let b2 = off_b2(net);

    // Output layer gradient dL/dz2 = probs - one_hot(target)
    var dz2: f32[>..] = [];
    for o: i32 in net.out_dim {
        let t: f32 = if o == target_cls { 1.0 } else { 0.0 };
        dz2.push(probs[o] - t);
    }

    // Backprop to hidden layer before mutating W2
    var dh: f32[>..] = [];
    for h in net.hid_dim {
        var acc: f32 = 0.0;
        for o in net.out_dim {
            acc += net.params[w2 + o * net.hid_dim + h] * dz2[o];
        }
        // Derivative of LeakyReLU
        let slope: f32 = if hid[h] > 0.0 { 1.0 } else { 0.05 };
        dh.push(acc * slope);
    }

    // Update W2 and B2
    for o in net.out_dim {
        let g = dz2[o];
        net.params[b2 + o] -= lr * g;
        let row = w2 + o * net.hid_dim;
        for h in net.hid_dim {
            let w = net.params[row + h];
            net.params[row + h] = w - lr * (g * hid[h] + decay * w);
        }
    }

    // Update W1 and B1
    for h in net.hid_dim {
        let g = dh[h];
        net.params[b1 + h] -= lr * g;
        let row = h * net.in_dim;
        for i in net.in_dim {
            let xi = x[i];
            if xi != 0.0 {
                let w = net.params[row + i];
                net.params[row + i] = w - lr * (g * xi + decay * w);
            }
        }
    }
    return loss;
}

// Single SGD backpropagation step for Sigmoid scalar regression (MSE loss, used by Depth MLP).
fn mlp_train_mse_scalar(net: Mlp&, x: const f32[:], target_y: f32, lr: f32, decay: f32 = 0.0001) -> f32 {
    var hid: f32[>..] = [];
    var out: f32[>..] = [];
    mlp_forward_raw(net, x, hid, out);

    let pred = sigmoid(out[0]);
    let diff = pred - target_y;
    let loss = 0.5 * diff * diff;
    let dz2 = diff * pred * (1.0 - pred);

    let b1 = off_b1(net);
    let w2 = off_w2(net);
    let b2 = off_b2(net);

    var dh: f32[>..] = [];
    for h in net.hid_dim {
        let g = net.params[w2 + h] * dz2;
        let slope: f32 = if hid[h] > 0.0 { 1.0 } else { 0.05 };
        dh.push(g * slope);
    }

    net.params[b2] -= lr * dz2;
    for h in net.hid_dim {
        let w = net.params[w2 + h];
        net.params[w2 + h] = w - lr * (dz2 * hid[h] + decay * w);
    }

    for h in net.hid_dim {
        let g = dh[h];
        net.params[b1 + h] -= lr * g;
        let row = h * net.in_dim;
        for i in net.in_dim {
            let w = net.params[row + i];
            net.params[row + i] = w - lr * (g * x[i] + decay * w);
        }
    }
    return loss;
}

// --- Bilingual Word + Character-Trigram Hashing Featurizer ---

fn fnv1a_hash(bytes: const u8[:]) -> u32 {
    var h: u32 = 2166136261;
    for b in bytes {
        var c = b;
        if c >= 'A' && c <= 'Z' { c = c + 32; }
        h ^= c;
        h *= 16777619;
    }
    return h;
}

fn is_word_char(c: u8) -> bool {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
}

// Encode natural language text (ID/EN) into an L2-normalized feature vector of length `dim`.
fn featurize_text(text: const u8[:], dim: i32, out: f32[>..]&) {
    out.resize(0);
    for i in dim { out.push(0.0); }

    var start: i64 = 0;
    let n = text.len;
    while start < n {
        while start < n && !is_word_char(text[start]) { start++; }
        if start >= n { break; }
        var end = start;
        while end < n && is_word_char(text[end]) { end++; }
        let word = text[start..end];

        // Full word feature (higher weight)
        let hw = fnv1a_hash(word);
        let idx = (hw % (dim as! u32)) as i64;
        let sign: f32 = if ((hw >> 16) & 1) == 0 { 1.0 } else { -1.0 };
        out[idx] += 2.0 * sign;

        // Character 3-grams for fuzzy matching / Indonesian prefixes & suffixes
        if word.len >= 3 {
            for k in 0..word.len - 2 {
                let tri = word[k..k + 3];
                let ht = fnv1a_hash(tri);
                let tidx = (ht % (dim as! u32)) as i64;
                let tsign: f32 = if ((ht >> 16) & 1) == 0 { 1.0 } else { -1.0 };
                out[tidx] += 0.65 * tsign;
            }
        }
        start = end;
    }

    // L2 normalize
    var norm_sq: f32 = 0.0;
    for i in dim { norm_sq += out[i] * out[i]; }
    if norm_sq > 1e-8 {
        let inv = 1.0 / sqrt(norm_sq);
        for i in dim { out[i] *= inv; }
    }
}
