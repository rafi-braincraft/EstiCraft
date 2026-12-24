//  Core Image kernels for the editor.
//
//  Colour arrives as linear light. Tone work happens in the encoded (perceptual) space, so
//  kernels convert with ecEnc / ecDec. Every size is passed in "units": one unit is a
//  thousandth of the longest side, which keeps a small preview and a full export identical.
//
//  Inputs are float, never half. The built-in filters read float, and Core Image merges kernels
//  into one shader: the same photo read both ways fails to compile and renders black.

#include <metal_stdlib>
#include <CoreImage/CoreImage.h>
using namespace metal;

// MARK: - Helpers

static inline float ecLuma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
static inline float3 ecEnc(float3 c) { return coreimage::linear_to_srgb(max(c, float3(0.0))); }
static inline float3 ecDec(float3 c) { return coreimage::srgb_to_linear(max(c, float3(0.0))); }
static inline float3 ecScreen(float3 a, float3 b) { return 1.0 - (1.0 - clamp(a, 0.0, 1.0)) * (1.0 - clamp(b, 0.0, 1.0)); }

static inline float ecHash(float2 p) {
    float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

static inline float2 ecHash2(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.xx + q.yz) * q.zy);
}

static inline float ecNoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(ecHash(i), ecHash(i + float2(1, 0)), f.x),
               mix(ecHash(i + float2(0, 1)), ecHash(i + float2(1, 1)), f.x), f.y);
}

static inline float ecFbm(float2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { v += a * ecNoise(p); p = p * 2.03 + 17.1; a *= 0.5; }
    return v;
}

/// Lets very bright colour drift to white, as film does, instead of turning yellow or cyan.
static inline float3 ecBleach(float3 p, float amount) {
    float L = ecLuma(p);
    return mix(p, float3(L), amount * smoothstep(0.80, 1.0, L));
}

static inline float2 ecRotate(float2 p, float a) {
    float s = sin(a), c = cos(a);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

static inline float3 ecHue(float h) {
    return clamp(abs(fract(h + float3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
}

// MARK: - Light and colour

/// a: exposure, brightness, contrast, black point. b: highlights, shadows, fade, whiten.
/// c: temperature, tint, saturation, vibrance. `g` is a blurred copy that steers local light.
[[stitchable]] float4 ecTone(coreimage::sample_t s, coreimage::sample_t g, float4 a, float4 b, float4 c) {
    float3 rgb = float3(s.rgb);
    float3 gain = float3(1.0 + 0.34 * c.x + 0.12 * c.y, 1.0 + 0.02 * c.x - 0.16 * c.y, 1.0 - 0.36 * c.x + 0.12 * c.y);
    rgb *= gain / ecLuma(gain);

    float gl = ecLuma(ecEnc(float3(g.rgb) * exp2(a.x)));
    float ev = a.x + b.y * 1.5 * (1.0 - smoothstep(0.0, 0.55, gl)) + b.x * 1.3 * smoothstep(0.4, 1.0, gl);
    rgb *= exp2(ev);

    float3 p = ecEnc(rgb);
    float k = 0.16 * a.w;
    p = max((p - k) / (1.0 - k), 0.0);
    p = pow(p, float3(exp2(-a.y * 0.9)));

    // Roll highlights off instead of clipping them when the photo is being brightened.
    float3 shoulder = select(p, 0.88 + 0.12 * (1.0 - exp(-(p - 0.88) / 0.12)), p > 0.88);
    float lift = clamp((max(a.x, 0.0) + max(a.y, 0.0) + max(b.x, 0.0) + max(b.y, 0.0)) * 4.0, 0.0, 1.0);
    p = ecBleach(mix(p, shoulder, lift), lift * 0.55);

    float3 q = clamp(p, 0.0, 1.0);
    p = a.z >= 0.0 ? mix(p, q * q * (3.0 - 2.0 * q), a.z) : mix(p, 0.5 + (p - 0.5) * 0.45, -a.z);

    float L = ecLuma(p);
    float hi = max3(p.r, p.g, p.b), lo = min3(p.r, p.g, p.b);
    float sat = (hi - lo) / max(hi, 1e-3);
    p = L + (p - L) * max(1.0 + c.z + c.w * (1.0 - sat) * 0.9, 0.0);

    float white = smoothstep(0.45, 0.9, L) * (1.0 - smoothstep(0.12, 0.45, sat));
    p = mix(p, float3(L) + (1.0 - L) * 0.5, b.w * white);
    p = mix(p, p * 0.80 + 0.14, b.z);
    return float4((ecDec(p)), s.a);
}

/// a: sharpen, clarity, brilliance. `fine` and `wide` are small and large blurs of the photo.
[[stitchable]] float4 ecDetail(coreimage::sample_t s, coreimage::sample_t fine, coreimage::sample_t wide, float3 a) {
    float3 p = ecEnc(float3(s.rgb));
    float L = ecLuma(p), Lf = ecLuma(ecEnc(float3(fine.rgb))), Lw = ecLuma(ecEnc(float3(wide.rgb)));
    float mid = 1.0 - (2.0 * Lw - 1.0) * (2.0 * Lw - 1.0);
    float d = (L - Lf) * a.x * 1.8
            + clamp(L - Lw, -0.35, 0.35) * a.y * 0.75 * mid
            + a.z * ((0.5 - Lw) * 0.30 + clamp(L - Lw, -0.3, 0.3) * 0.45);
    float3 q = p + d;
    float Lq = ecLuma(q);
    q = Lq + (q - Lq) * (1.0 + max(a.z, 0.0) * 0.12 + max(a.y, 0.0) * 0.06);
    return float4((ecDec(clamp(q, 0.0, 1.0))), s.a);
}

[[stitchable]] float4 ecDarkest(coreimage::sample_t s) { return float4(float3(min3(s.r, s.g, s.b)), 1.0); }

[[stitchable]] float4 ecDehaze(coreimage::sample_t s, coreimage::sample_t veil, float amount) {
    float3 p = ecEnc(float3(s.rgb));
    float t = clamp(1.0 - amount * 0.85 * ecEnc(float3(veil.rgb)).r, 0.28, 1.0);
    float3 q = (p - 0.95) / t + 0.95;
    float L = ecLuma(q);
    q = L + (q - L) * (1.0 + amount * 0.15);
    return float4((ecDec(clamp(q, 0.0, 1.0))), s.a);
}

/// Keeps only light brighter than the threshold (encoded), with a soft knee.
[[stitchable]] float4 ecHighlights(coreimage::sample_t s, float threshold, float knee) {
    float3 rgb = float3(s.rgb);
    return float4(float3(rgb * smoothstep(threshold - knee, threshold + knee, ecLuma(ecEnc(rgb)))), 1.0);
}

[[stitchable]] float4 ecAddLight(coreimage::sample_t s, coreimage::sample_t light, float3 tint, float amount) {
    return float4(float3(ecScreen(float3(s.rgb), float3(light.rgb) * tint * amount)), s.a);
}

[[stitchable]] float4 ecEncode(coreimage::sample_t s) { return float4(ecEnc(float3(s.rgb)), 1.0); }

/// Adds a wide blur of the whole photo to itself, dark parts included. `soft` is blurred from encoded
/// values: blurred as linear light, bright areas would spread much further than dark ones.
[[stitchable]] float4 ecGlow(coreimage::sample_t s, coreimage::sample_t soft, float amount) {
    return float4(ecDec(min(ecEnc(float3(s.rgb)) + float3(soft.rgb) * amount, 1.0)), s.a);
}

/// What halation spreads, by HSL lightness of encoded values. Red: bright areas, full a sixth of the scale
/// above `start`, plus a stronger step for near-white, which can pass 1 and so reaches further once blurred.
/// Green: that step alone, for the glow.
[[stitchable]] float4 ecHalationLight(coreimage::sample_t s, float start, float whiteFrom, float whiteTo, float strength) {
    float3 p = clamp(ecEnc(float3(s.rgb)), 0.0, 1.0);
    float light = (max3(p.r, p.g, p.b) + min3(p.r, p.g, p.b)) * 0.5, white = smoothstep(whiteFrom, whiteTo, light);
    return float4(clamp((light - start) * 5.85, 0.0, 1.0) + white * strength, white, 0.0, 1.0);
}

/// Screens the halo over the photo, then the glow. The halo is red where it is weak and orange where it is
/// strong; `hue` holds the cosine and sine that turn its colour (the usual luminance-keeping hue rotation).
/// The glow is neutral and fades, by the power `fade`, where everything around is bright.
[[stitchable]] float4 ecHalation(coreimage::sample_t s, coreimage::sample_t halo, coreimage::sample_t light, float amount, float glow, float fade, float2 hue) {
    float r = min(halo.r * amount, 1.0), g = clamp(halo.r - 0.5, 0.0, 0.5) * amount, c = hue.x, n = hue.y;
    float3 tint = float3((0.213 + 0.787 * c - 0.213 * n) * r + (0.715 - 0.715 * c - 0.715 * n) * g,
                         (0.213 - 0.213 * c + 0.143 * n) * r + (0.715 + 0.285 * c + 0.140 * n) * g,
                         (0.213 - 0.213 * c - 0.787 * n) * r + (0.715 - 0.715 * c + 0.715 * n) * g);
    float w = clamp(float(light.g), 0.0, 1.0), white = clamp(amount * glow * w * pow(1.0 - w, fade), 0.0, 1.0);
    float3 q = ecScreen(ecScreen(clamp(ecEnc(float3(s.rgb)), 0.0, 1.0), clamp(tint, 0.0, 1.0)), float3(white));
    return float4(ecDec(q), s.a);
}

/// Black diffusion: lifted blacks, softened contrast and a bloom that spills over edges.
[[stitchable]] float4 ecMist(coreimage::sample_t s, coreimage::sample_t soft, float amount) {
    float3 p = ecEnc(float3(s.rgb)), b = ecEnc(float3(soft.rgb));
    float3 q = ecScreen(p * 0.90 + 0.02, b * 0.32);
    q = mix(q, b, 0.18);
    return float4((ecDec(mix(p, q, amount))), s.a);
}

// MARK: - Film and glass

/// a: amount, grain size in pixels, seed, colour noise.
[[stitchable]] float4 ecGrain(coreimage::sample_t s, float4 a, coreimage::destination dest) {
    float2 d = dest.coord() / max(a.y, 0.6) + a.z * 37.7;
    float3 n = float3(ecNoise(d) + 0.6 * ecNoise(d * 2.1 + 9.2) - 0.8);
    n += a.w * float3(ecNoise(d + 101.0) - 0.5, 0.0, ecNoise(d + 211.0) - 0.5);
    float3 p = ecEnc(float3(s.rgb));
    float L = ecLuma(p);
    float weight = mix(0.35, 1.0, 1.0 - abs(2.0 * L - 0.9)) ;
    return float4((ecDec(clamp(p + n * a.x * 0.34 * weight, 0.0, 1.0))), s.a);
}

/// a: centre, half size. Positive darkens the edges, negative lightens them.
[[stitchable]] float4 ecVignette(coreimage::sample_t s, float4 a, float amount, coreimage::destination dest) {
    float d = length((dest.coord() - a.xy) / a.zw);
    float v = smoothstep(0.45, 1.45, d);
    float3 p = ecEnc(float3(s.rgb));
    p = amount >= 0.0 ? p * (1.0 - amount * 0.9 * v) : mix(p, float3(1.0), -amount * 0.7 * v);
    return float4((ecDec(p)), s.a);
}

[[stitchable]] float4 ecVintage(coreimage::sample_t s, float amount, float4 a, coreimage::destination dest) {
    float3 p = ecEnc(float3(s.rgb));
    float L = ecLuma(p);
    float3 q = L + (p - L) * 0.72;
    q = q * float3(0.86, 0.82, 0.70) + float3(0.10, 0.075, 0.075);
    q = mix(q, q * q * (3.0 - 2.0 * q), 0.35);
    float2 v = (dest.coord() - a.xy) / a.zw;
    float uneven = ecFbm(v * 1.3 + 4.0) - 0.47;
    q += uneven * float3(0.10, 0.05, 0.02);
    q *= 1.0 - 0.32 * smoothstep(0.6, 1.5, length(v));
    return float4((ecDec(clamp(mix(p, q, amount), 0.0, 1.0))), s.a);
}

/// a: centre, angle, amount. Splits colour toward the edges and folds in a faint second image.
[[stitchable]] float4 ecPrism(coreimage::sampler src, float4 a, float u, coreimage::destination dest) {
    float2 d = dest.coord(), v = d - a.xy, dir = float2(cos(a.z), sin(a.z));
    float edge = smoothstep(0.08, 0.62, length(v) / (u * 1000.0) * 1.25) * a.w;
    float2 off = dir * u * 24.0 * edge;
    float r = src.sample(src.transform(d + off)).r;
    float4 mid = src.sample(src.transform(d));
    float b = src.sample(src.transform(d - off)).b;
    float3 p = ecEnc(float3(r, mid.g, b));
    float side = smoothstep(0.05, 0.5, dot(v, dir) / (u * 1000.0) + 0.12);
    float3 ghost = ecEnc(float3(src.sample(src.transform(a.xy + ecRotate(v, 0.09) * 0.86)).rgb));
    p = mix(p, max(p, ghost), side * a.w * 0.45);
    float band = dot(v, dir) / (u * 1000.0);
    p = ecScreen(p, ecHue(band * 2.6 + 0.05) * exp(-pow((band - 0.24) / 0.10, 2.0)) * 0.42 * a.w);
    return float4((ecDec(p)), mid.a);
}

/// a: light source, angle, amount. b: seed, unit.
[[stitchable]] float4 ecRays(coreimage::sample_t s, float4 a, float2 b, coreimage::destination dest) {
    float2 v = (dest.coord() - a.xy) / (b.y * 1000.0);
    float2 r = ecRotate(v, -a.z);
    float ang = atan2(r.y, r.x), dist = length(v);
    float beams = ecNoise(float2(ang * 9.0 + b.x, 1.7)) * 0.65 + ecNoise(float2(ang * 27.0 + b.x, 7.3)) * 0.35;
    float light = pow(beams, 2.2) * smoothstep(0.95, 0.0, abs(ang)) * exp(-dist * 0.9) * 1.9;
    float3 p = ecScreen(ecEnc(float3(s.rgb)), float3(1.0, 0.86, 0.62) * light * a.w);
    return float4((ecDec(p)), s.a);
}

// MARK: - Textures

static float ecSpecks(float2 p, float cell, float density, float rMin, float rMax, float soft, float seed) {
    float v = 0.0;
    float2 id = floor(p / cell);
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 c = id + float2(x, y);
        if (ecHash(c * 1.31 + seed) > density) continue;
        float2 center = (c + ecHash2(c + seed * 3.1)) * cell;
        float t = ecHash(c * 2.17 + seed + 5.0);
        float r = mix(rMin, rMax, t * t * t);
        v = max(v, (0.45 + 0.55 * ecHash(c + seed + 11.0)) * smoothstep(r, r * soft, length(p - center)));
    }
    return v;
}

static float ecHairs(float2 p, float cell, float density, float width, float seed) {
    float v = 0.0;
    float2 id = floor(p / cell);
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 c = id + float2(x, y);
        if (ecHash(c * 1.7 + seed) > density) continue;
        float R = mix(cell * 0.12, cell * 0.6, ecHash(c + seed + 3.0));
        float2 q = p - (c + ecHash2(c + seed)) * cell;
        float ang = atan2(q.y, q.x) / 6.2831 + 0.5, start = ecHash(c + seed + 8.0), span = mix(0.08, 0.3, ecHash(c + seed + 9.0));
        float along = fract(ang - start) / span;
        v = max(v, smoothstep(width, 0.0, abs(length(q) - R)) * step(along, 1.0) * smoothstep(0.0, 0.1, along) * smoothstep(1.0, 0.9, along));
    }
    return v;
}

/// Height of a crinkled sheet of clear film.
static float ecFilm(float2 q, float seed) {
    float w = ecFbm(q * 0.8 + seed) * 1.3;
    float a = 1.0 - abs(2.0 * ecNoise(q * float2(0.9, 1.7) + w + seed) - 1.0);
    float b = 1.0 - abs(2.0 * ecNoise(q * float2(2.6, 1.5) - w + seed * 2.0) - 1.0);
    return a * a * 0.62 + b * b * 0.24 + ecNoise(q * 6.0 + w) * 0.05;
}

static float ecCrease(float d, float wobble) {
    float e = d + wobble;
    return exp(-e * e / 1.6) * 0.75 + sign(e) * exp(-abs(e) / 22.0) * 0.16;
}

/// a: family, variant, seed, amount. b: width and height in units, unit in pixels, time.
/// Families: 0 dust, 1 scratches, 2 folds, 3 worn ink, 4 plastic, 5 light leak, 6 snow.
[[stitchable]] float4 ecTexture(coreimage::sample_t s, float4 a, float4 b, coreimage::destination dest) {
    float2 p = dest.coord() / b.z;
    int family = int(a.x + 0.5), variant = int(a.y + 0.5);
    float seed = a.z;
    float3 light = 0.0;
    float dark = 0.0;

    if (family == 0) {
        light = ecSpecks(p, 34.0, variant == 0 ? 0.34 : 0.55, 0.7, variant == 2 ? 5.0 : 3.2, 0.35, seed);
        if (variant >= 1) light += ecHairs(p, 260.0, variant == 1 ? 0.35 : 0.7, 0.9, seed + 2.0) * 0.85;
        dark = ecSpecks(p + 91.0, 52.0, 0.16, 0.4, 1.8, 0.4, seed + 7.0) * 0.6;
    } else if (family == 1) {
        int count = variant == 0 ? 6 : (variant == 1 ? 14 : 9);
        for (int i = 0; i < count; i++) {
            float k = float(i) + seed * 5.0;
            float2 q = variant == 2 ? ecRotate(p, (ecHash(float2(k, 9.0)) - 0.5) * 1.6) : p;
            float x0 = ecHash(float2(k, 1.0)) * b.x * 1.1;
            float dx = abs(q.x - (x0 + (ecHash(float2(k, 2.0)) - 0.5) * 0.05 * q.y + ecNoise(float2(q.y * 0.012, k)) * 5.0));
            float on = smoothstep(0.42, 0.62, ecNoise(float2(q.y * 0.006 + k * 3.0, k)));
            light += smoothstep(mix(0.5, 1.5, ecHash(float2(k, 4.0))), 0.0, dx) * on * mix(0.35, 0.95, ecHash(float2(k, 5.0)));
        }
    } else if (family == 2) {
        float rough = (ecFbm(p * 0.09 + seed) - 0.47) * 3.0;
        float c = 0.0;
        if (variant == 0) c = ecCrease(p.x - b.x * 0.5, rough) + ecCrease(p.y - b.y * 0.5, -rough);
        if (variant == 1) c = ecCrease(p.y - b.y * 0.333, rough) - ecCrease(p.y - b.y * 0.667, rough);
        if (variant == 2) {                          // flat facets, each tilted its own way
            for (int layer = 0; layer < 2; layer++) {
                float k = float(layer) * 7.0 + seed;
                float2 q = p / (layer == 0 ? 210.0 : 95.0) + (ecNoise(p * 0.011 + k) - 0.5) * 0.30, id = floor(q);
                float f1 = 9.0, f2 = 9.0, shade = 0.0;
                for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
                    float2 n = id + float2(x, y), v = q - n - ecHash2(n + k), tilt = ecHash2(n + k * 2.0 + 5.0) - 0.5;
                    float d = length(v);
                    if (d < f1) { f2 = f1; f1 = d; shade = dot(tilt, float2(-0.6, 0.8)) + dot(v, tilt) * 0.5; } else if (d < f2) f2 = d;
                }
                c += (shade * 0.62 + smoothstep(0.035, 0.0, f2 - f1) * 0.16) * (layer == 0 ? 1.0 : 0.45);
            }
        }
        light = max(c, 0.0) * 0.62;
        dark = max(-c, 0.0) * 0.9;
    } else if (family == 3) {
        float bands = ecFbm(float2(p.x * 0.0022 + seed, p.y * (variant == 1 ? 0.012 : 0.045)));
        float fibre = ecNoise(p * float2(0.5, 1.4) + seed);
        float miss = smoothstep(0.50, 0.70, bands * 0.82 + fibre * 0.22);
        if (variant == 2) miss = smoothstep(0.50, 0.62, ecFbm(p * 0.017 + seed)) * (0.55 + fibre * 0.45);
        light = miss * 0.62 + (0.5 + 0.5 * sin(p.y * 1.7)) * 0.05;
    } else if (family == 4) {
        float2 q = p * (variant == 1 ? 0.0048 : 0.0080);
        if (variant == 2) q = ecRotate(q, 0.9) * float2(0.42, 1.7);
        float h = ecFilm(q, seed), e = 0.04;
        float2 slope = float2(ecFilm(q + float2(e, 0), seed) - h, ecFilm(q + float2(0, e), seed) - h) / e;
        float3 n = normalize(float3(-slope * 0.85, 1.0));
        float side = dot(n.xy, float2(0.45, 0.55));
        light = pow(max(dot(n, normalize(float3(0.45, 0.55, 0.70))), 0.0), 34.0) * 0.85
              + pow(max(dot(n, normalize(float3(-0.65, 0.20, 0.72))), 0.0), 60.0) * 0.5 + max(side, 0.0) * 0.12;
        dark = max(-side, 0.0) * 0.16;
    } else if (family == 5) {
        float edge = variant == 1 ? 1.0 - p.x / b.x : p.x / b.x;
        float across = variant == 2 ? p.y / b.y : edge;
        float wave = (ecFbm(float2(p.y * 0.0035 + seed, p.x * 0.001)) - 0.47) * 0.85;
        float t = smoothstep(0.52, 1.05, across + wave);
        float3 hot = variant == 1 ? float3(1.0, 0.22, 0.36) : float3(1.0, 0.30, 0.08);
        light = mix(hot, float3(1.0, 0.80, 0.42), t) * t;
        light += hot * 0.10 * smoothstep(0.1, 0.9, across + wave);
    } else {
        float fall = b.w * 60.0;
        float2 q = p + float2(sin((p.y + fall) * 0.012) * 8.0, fall);
        float near = variant == 2 ? 1.0 : (variant == 0 ? 0.35 : 0.65);
        light = ecSpecks(q, 36.0, 0.62, 1.4, 4.4, 0.25, seed) * 0.95
              + ecSpecks(q * 0.9 + 40.0, 84.0, 0.70 * near, 3.6, 10.0, 0.15, seed + 3.0) * 0.85
              + ecSpecks(q * 0.8 + 90.0, 210.0, 0.70 * near, 12.0, 34.0, 0.0, seed + 6.0) * 0.5;
        if (variant == 3) light = max(light, ecSpecks(ecRotate(q, 0.5) * float2(1.0, 0.16), 30.0, 0.6, 1.2, 3.4, 0.1, seed + 9.0) * 0.75);
    }
    float3 q = ecScreen(ecEnc(float3(s.rgb)), light * a.w) * (1.0 - clamp(dark * a.w, 0.0, 1.0));
    return float4((ecDec(q)), s.a);
}

/// Pulls a pixel back to its surroundings when it stands out as a small bright or dark speck.
[[stitchable]] float4 ecDust(coreimage::sample_t s, coreimage::sample_t med, float threshold) {
    float3 p = ecEnc(float3(s.rgb)), m = ecEnc(float3(med.rgb));
    float d = abs(ecLuma(p) - ecLuma(m)), limit = mix(0.30, 0.045, threshold);
    return float4((ecDec(mix(p, m, smoothstep(limit, limit * 1.6, d)))), s.a);
}

// MARK: - Blur and shape

[[stitchable]] float4 ecSpin(coreimage::sampler src, float2 center, float angle, coreimage::destination dest) {
    float2 v = dest.coord() - center;
    float4 sum = 0.0;
    for (int i = 0; i < 28; i++) sum += float4(src.sample(src.transform(center + ecRotate(v, angle * (float(i) / 27.0 - 0.5)))));
    return float4(sum / 28.0);
}

/// Edge-preserving blur: neighbours count less the more their colour differs.
[[stitchable]] float4 ecSurface(coreimage::sampler src, float radius, float edge, coreimage::destination dest) {
    float2 d = dest.coord();
    float4 c = src.sample(src.transform(d));
    float3 pc = ecEnc(float3(c.rgb)), sum = pc;
    float total = 1.0;
    for (int i = 1; i < 40; i++) {
        float t = float(i) / 40.0, ang = float(i) * 2.39996;
        float3 q = ecEnc(float3(src.sample(src.transform(d + float2(cos(ang), sin(ang)) * sqrt(t) * radius)).rgb));
        float3 diff = q - pc;
        float w = exp(-dot(diff, diff) / (edge * edge)) * (1.0 - 0.6 * t);
        sum += q * w; total += w;
    }
    return float4((ecDec(sum / total)), c.a);
}

/// Moves pixels by a displacement map holding fractions of `scale` in red and green.
[[stitchable]] float4 ecWarp(coreimage::sampler src, coreimage::sampler map, float scale, coreimage::destination dest) {
    float2 d = dest.coord();
    float2 move = map.sample(map.transform(d)).xy * scale;
    return src.sample(src.transform(d + move));
}

// MARK: - Faces

/// a: smooth, matte, detail, tan amount. The mask is limited to colours that read as skin.
[[stitchable]] float4 ecSkin(coreimage::sample_t s, coreimage::sample_t low, coreimage::sample_t fine, coreimage::sample_t mask, float4 a, float3 tan) {
    float3 p = ecEnc(float3(s.rgb)), l = ecEnc(float3(low.rgb)), f = ecEnc(float3(fine.rgb));
    float Y = ecLuma(l), Cb = (l.b - Y) * 0.539 + 0.5, Cr = (l.r - Y) * 0.635 + 0.5;
    float skin = smoothstep(0.26, 0.33, Cb) * (1.0 - smoothstep(0.50, 0.54, Cb)) * smoothstep(0.500, 0.522, Cr) * (1.0 - smoothstep(0.68, 0.75, Cr));
    float w = float(mask.r) * skin;
    float3 texture = p - f;
    p = mix(p, l + texture * (0.35 + 0.65 * (1.0 - a.x)), a.x * w);
    float shine = max(ecLuma(p) - ecLuma(l), 0.0) + max(ecLuma(p) - 0.70, 0.0) * 0.7;
    p -= shine * a.y * w * 0.95;
    p += texture * a.z * a.y * w * 0.6;
    float3 toned = p * mix(float3(1.0), tan, 0.85);
    toned = mix(toned, toned * toned * (3.0 - 2.0 * toned), 0.12);
    p = mix(p, toned, a.w * w);
    return float4((ecDec(clamp(p, 0.0, 1.0))), s.a);
}

/// mode 0 stains (lips, lids), 1 recolours and keeps shading (iris), 2 whitens teeth, 3 flushes (cheeks), 4 sharpens and lifts (eyes).
[[stitchable]] float4 ecPaint(coreimage::sample_t s, coreimage::sample_t soft, coreimage::sample_t mask, float3 color, float2 a) {
    float3 p = ecEnc(float3(s.rgb)), q = p;
    float L = ecLuma(p), w = clamp(float(mask.r), 0.0, 1.0) * a.x;
    int mode = int(a.y + 0.5);
    if (mode == 0) {
        float3 stain = color * mix(0.45, 1.25, L) + pow(L, 5.0) * 0.4;
        q = mix(p * mix(float3(1.0), color, 0.7), stain, 0.6);
    } else if (mode == 1) {
        // Dark eyes need light as well as colour, or every shade looks brown.
        float cl = max(ecLuma(color), 0.05), lifted = mix(L, L * 0.70 + cl * 0.52, smoothstep(0.06, 0.20, L));
        q = mix(p, clamp(color / cl * lifted, 0.0, 1.0), smoothstep(0.02, 0.14, L) * (1.0 - smoothstep(0.72, 0.92, L)));
    } else if (mode == 2) {
        float yellow = clamp((min(p.r, p.g) - p.b) * 3.0, 0.0, 1.0);
        float tooth = smoothstep(0.28, 0.5, L) * (1.0 - smoothstep(0.30, 0.5, (max3(p.r, p.g, p.b) - min3(p.r, p.g, p.b)) / max(L, 0.1)));
        q = mix(p, float3(L) * float3(0.99, 1.0, 1.02), 0.45 + 0.45 * yellow) * 1.10 + 0.02;
        w *= tooth;
    } else if (mode == 3) {
        q = mix(p, p * mix(float3(1.0), color, 0.55) + color * 0.10, 0.9);
    } else {
        float3 d = p - ecEnc(float3(soft.rgb));
        q = p + d * 1.5 + 0.05 * smoothstep(0.35, 0.8, L);
    }
    return float4((ecDec(clamp(mix(p, q, w), 0.0, 1.0))), s.a);
}

// MARK: - Relighting

/// Packs a rounded height field and a mask so the light kernel reads both from one sampler.
[[stitchable]] float4 ecVolume(coreimage::sample_t near, coreimage::sample_t far, coreimage::sample_t mask, coreimage::sample_t photo) {
    float relief = ecLuma(ecEnc(float3(photo.rgb)));
    float h = float(near.r) * 0.5 + float(far.r) * 0.9 + relief * 0.10 * float(mask.r);
    return float4(float(h), mask.r, 0.0, 1.0);
}

/// a: light direction, softness. b: colour, power. c: rim, pattern, background dim, unit.
[[stitchable]] float4 ecRelight(coreimage::sampler src, coreimage::sampler volume, float4 a, float4 b, float4 c, coreimage::destination dest) {
    float2 d = dest.coord();
    float4 s = src.sample(src.transform(d));
    float e = c.w * 7.0;
    float4 v = volume.sample(volume.transform(d));
    float dx = float(volume.sample(volume.transform(d + float2(e, 0))).r - volume.sample(volume.transform(d - float2(e, 0))).r);
    float dy = float(volume.sample(volume.transform(d + float2(0, e))).r - volume.sample(volume.transform(d - float2(0, e))).r);
    float3 n = normalize(float3(-dx * 3.4, -dy * 3.4, 1.0)), L = normalize(a.xyz);
    float facing = dot(n, L), mask = float(v.g);
    float key = smoothstep(-a.w * 0.6 - 0.02, 0.55 + a.w * 0.6, facing);
    float rim = pow(clamp(1.0 - n.z, 0.0, 1.0), 0.85) * smoothstep(0.0, 0.5, dot(normalize(n.xy + 1e-4), normalize(L.xy + 1e-4))) * 2.4;
    if (int(c.y + 0.5) == 1) {                       // window bars
        float2 w = ecRotate(d / c.w, -0.42) / 250.0;
        float2 g = abs(fract(w) - 0.5);
        key *= mix(0.25, 1.0, smoothstep(0.47, 0.42, g.x) * smoothstep(0.47, 0.42, g.y));
    }
    float3 p = float3(s.rgb);
    float power = b.w * mask;
    float3 tint = mix(float3(1.0), b.rgb / max(ecLuma(b.rgb), 0.2), 0.62);
    float3 lit = p * mix(1.0, mix(0.40, 1.0, key), power) * mix(float3(1.0), tint, key * power) * (1.0 + 0.55 * key * power);
    lit += (p * 0.5 + 0.08) * b.rgb * rim * c.x * power;
    lit *= mix(1.0, 1.0 - c.z, 1.0 - mask);
    float3 q = ecEnc(lit);
    q = select(q, 0.86 + 0.14 * (1.0 - exp(-(q - 0.86) / 0.14)), q > 0.86);
    return float4((ecDec(ecBleach(q, 0.5))), s.a);
}

/// Light that enters from one side of the frame. a: direction, reach, amount. b: colour, softness.
[[stitchable]] float4 ecSideLight(coreimage::sample_t s, float4 a, float4 b, float4 frame, coreimage::destination dest) {
    float2 v = (dest.coord() - frame.xy) / frame.zw;
    float t = smoothstep(1.0 - a.z * 2.0, 1.35, dot(v, normalize(a.xy + 1e-4)));
    float3 p = ecScreen(ecEnc(float3(s.rgb)), b.rgb * t * a.w);
    return float4((ecDec(p)), s.a);
}

/// Tints the bright, upper part of the frame like a coloured sky.
[[stitchable]] float4 ecSky(coreimage::sample_t s, coreimage::sample_t mask, float3 low, float3 high, float4 a, coreimage::destination dest) {
    float3 p = ecEnc(float3(s.rgb));
    float y = clamp((dest.coord().y - a.x) / a.y, 0.0, 1.0), L = ecLuma(p);
    float3 tone = mix(low, high, y);
    float w = smoothstep(0.38, 0.72, L) * smoothstep(0.25, 0.7, y) * (1.0 - float(mask.r)) * a.z;
    float3 q = mix(p, clamp(tone * (0.45 + 0.75 * L), 0.0, 1.0), w * 0.8);
    return float4((ecDec(q)), s.a);
}

/// Distance stand-in when a photo carries no depth: the subject is near, ground rises into the distance.
/// a: focus (0 far, 1 near), sharp range, bottom, height. Returns how blurred each pixel should be.
[[stitchable]] float4 ecFocus(coreimage::sample_t mask, coreimage::sample_t depth, float4 a, float real, coreimage::destination dest) {
    float y = clamp((dest.coord().y - a.z) / a.w, 0.0, 1.0);
    float guess = mix(0.12 + 0.42 * pow(1.0 - y, 1.6), 0.9, float(mask.r));
    float z = mix(guess, float(depth.r), real);
    return float4(float3(float(smoothstep(a.y * 0.5, a.y * 0.5 + 0.42, abs(z - a.x)))), 1.0);
}

[[stitchable]] float4 ecInvert(coreimage::sample_t s) { return float4(1.0 - s.rgb, 1.0); }

[[stitchable]] float4 ecBlend(coreimage::sample_t top, coreimage::sample_t bottom, coreimage::sample_t mask, float amount) {
    return mix(bottom, top, float(clamp(float(mask.r) * amount, 0.0, 1.0)));
}
