/// Metal source, compiled when the engine starts. Keeping it in Swift avoids
/// shipping resource bundles with the command line tool and the app.
let metalSource = """
#include <metal_stdlib>
using namespace metal;

struct Warp { float a; float b; float tx; float ty; float gain; };

// Catmull-Rom weights for the four samples around a fractional position.
static float4 cubicWeights(float t) {
    float t2 = t * t, t3 = t2 * t;
    return 0.5f * float4(-t3 + 2.0f * t2 - t,
                         3.0f * t3 - 5.0f * t2 + 2.0f,
                         -3.0f * t3 + 4.0f * t2 + t,
                         t3 - t2);
}

static uint2 clamped(int2 p, int2 size) {
    return uint2(clamp(p, int2(0), size - 1));
}

// Resamples a frame onto the reference geometry and matches its exposure.
// Alpha marks pixels with data.
kernel void warpFrame(texture2d<float, access::read> source [[texture(0)]],
                      texture2d<float, access::write> target [[texture(1)]],
                      constant Warp &warp [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(source.get_width(), source.get_height());
    float2 center = 0.5f * float2(size - 1);
    float2 q = float2(gid) - center;
    float2 p = float2(warp.a * q.x - warp.b * q.y + warp.tx,
                      warp.b * q.x + warp.a * q.y + warp.ty) + center;
    bool valid = all(p >= float2(-0.01f)) && all(p <= float2(size - 1) + 0.01f);

    float2 base = floor(p);
    float2 f = p - base;
    float4 wx = cubicWeights(f.x), wy = cubicWeights(f.y);
    float3 sum = 0.0f;
    for (int j = 0; j < 4; j++) {
        for (int i = 0; i < 4; i++) {
            sum += wx[i] * wy[j] * source.read(clamped(int2(base) + int2(i - 1, j - 1), size)).rgb;
        }
    }
    target.write(float4(saturate(sum / warp.gain), valid ? 1.0f : 0.0f), gid);
}

// Luma with a small 3x3 binomial filter to keep sensor noise out of the focus measure.
kernel void smoothedLuma(texture2d<float, access::read> color [[texture(0)]],
                         texture2d<float, access::write> luma [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(color.get_width(), color.get_height());
    const float k[3] = {0.25f, 0.5f, 0.25f};
    float sum = 0.0f;
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float3 c = color.read(clamped(int2(gid) + int2(i, j), size)).rgb;
            sum += k[i + 1] * k[j + 1] * dot(c, float3(0.25f, 0.65f, 0.1f));
        }
    }
    luma.write(sum, gid);
}

// Squared modified Laplacian: the local amount of fine detail.
static float modifiedLaplacian(texture2d<float, access::read> luma, uint2 gid) {
    int2 size = int2(luma.get_width(), luma.get_height());
    int2 p = int2(gid);
    float c = luma.read(gid).r;
    float l = luma.read(clamped(p + int2(-1, 0), size)).r;
    float r = luma.read(clamped(p + int2(1, 0), size)).r;
    float u = luma.read(clamped(p + int2(0, -1), size)).r;
    float d = luma.read(clamped(p + int2(0, 1), size)).r;
    float m = abs(2.0f * c - l - r) + abs(2.0f * c - u - d);
    return m * m;
}

kernel void laplacianEnergy(texture2d<float, access::read> luma [[texture(0)]],
                            texture2d<float, access::read> color [[texture(1)]],
                            texture2d<float, access::write> energy [[texture(2)]],
                            uint2 gid [[thread_position_in_grid]]) {
    float valid = color.read(gid).a;
    energy.write(valid > 0.5f ? modifiedLaplacian(luma, gid) : 0.0f, gid);
}

// The same measure on a reduced image.
kernel void reducedEnergy(texture2d<float, access::read> luma [[texture(0)]],
                          texture2d<float, access::write> energy [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    energy.write(modifiedLaplacian(luma, gid), gid);
}

// Averages 4x4 blocks.
kernel void shrinkByFour(texture2d<float, access::read> source [[texture(0)]],
                         texture2d<float, access::write> target [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(source.get_width(), source.get_height());
    float sum = 0.0f;
    for (int j = 0; j < 4; j++) {
        for (int i = 0; i < 4; i++) {
            sum += source.read(clamped(int2(gid) * 4 + int2(i, j), size)).r;
        }
    }
    target.write(sum / 16.0f, gid);
}

// Multi-scale focus measure. Detail measured on reduced images finds soft edges
// that are lost in noise at full size, and its wider reach lets flat areas follow
// the nearest edges instead of averaging every defocused frame. Those levels are
// weighted down so that they only decide where the finer ones see nothing.
// `threshold` is what sensor noise alone produces at each level.
kernel void combineScales(texture2d<float, access::read> fine [[texture(0)]],
                          texture2d<float, access::sample> medium [[texture(1)]],
                          texture2d<float, access::sample> coarse [[texture(2)]],
                          texture2d<float, access::write> focus [[texture(3)]],
                          constant float3 &threshold [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    constexpr sampler linear(coord::pixel, filter::linear, address::clamp_to_edge);
    float2 p = float2(gid) + 0.5f;
    float f = max(fine.read(gid).r - threshold.x, 0.0f);
    float m = max(medium.sample(linear, p / 4.0f).r - threshold.y, 0.0f);
    float c = max(coarse.sample(linear, p / 16.0f).r - threshold.z, 0.0f);
    focus.write(f + 0.1f * m + 0.01f * c, gid);
}

// One pass of a separable filter with the given weights (2 * radius + 1 of them).
kernel void separableFilter(texture2d<float, access::read> source [[texture(0)]],
                            texture2d<float, access::write> target [[texture(1)]],
                            constant float *weights [[buffer(0)]],
                            constant int &radius [[buffer(1)]],
                            constant int2 &direction [[buffer(2)]],
                            uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(source.get_width(), source.get_height());
    float4 sum = 0.0f;
    for (int i = -radius; i <= radius; i++) {
        sum += weights[i + radius] * source.read(clamped(int2(gid) + i * direction, size));
    }
    target.write(sum, gid);
}

// MARK: - Method A: weighted average

// Weights are (focus / best focus so far)^exponent. When a sharper frame shows
// up, the running sums are rescaled, which keeps everything in float range.
kernel void accumulateByFocus(texture2d<float, access::read> color [[texture(0)]],
                              texture2d<float, access::read> focus [[texture(1)]],
                              device float4 *sums [[buffer(0)]],
                              device float *best [[buffer(1)]],
                              constant float &exponent [[buffer(2)]],
                              uint2 gid [[thread_position_in_grid]]) {
    float4 c = color.read(gid);
    if (c.a <= 0.5f) { return; }
    uint i = gid.y * color.get_width() + gid.x;
    float f = max(focus.read(gid).r, 0.0f) + 1e-9f;
    float weight = 1.0f;
    if (f > best[i]) {
        sums[i] *= powr(best[i] / f, exponent);
        best[i] = f;
    } else {
        weight = powr(f / best[i], exponent);
    }
    sums[i] += float4(c.rgb * weight, weight);
}

kernel void resolveSums(device const float4 *sums [[buffer(0)]],
                        texture2d<float, access::write> target [[texture(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    float4 s = sums[gid.y * target.get_width() + gid.x];
    float3 c = s.w > 0.0f ? s.rgb / s.w : float3(0.0f);
    target.write(float4(saturate(c), 1.0f), gid);
}

// MARK: - Depth map

// Per pixel: the sharpest frame so far and the focus values on both sides of it.
// `detail` is the most full size detail seen in any frame.
struct Peak {
    float best;
    float index;
    float before;
    float after;
    float previous;
    float total;
    float count;
    float detail;
};

kernel void trackPeak(texture2d<float, access::read> color [[texture(0)]],
                      texture2d<float, access::read> focus [[texture(1)]],
                      texture2d<float, access::read> fine [[texture(2)]],
                      device Peak *peaks [[buffer(0)]],
                      constant int &frame [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    device Peak &p = peaks[gid.y * color.get_width() + gid.x];
    bool valid = color.read(gid).a > 0.5f;
    float f = valid ? max(focus.read(gid).r, 0.0f) : 0.0f;
    float detail = valid ? fine.read(gid).r : 0.0f;
    if (frame == 0) {
        p = Peak{f, 0.0f, -1.0f, -1.0f, f, f, valid ? 1.0f : 0.0f, detail};
        return;
    }
    if (f > p.best) {
        p.best = f;
        p.index = float(frame);
        p.before = p.previous;
        p.after = -1.0f;
    } else if (float(frame) == p.index + 1.0f) {
        p.after = f;
    }
    p.previous = f;
    p.total += f;
    p.count += valid ? 1.0f : 0.0f;
    p.detail = max(p.detail, detail);
}

// Turns the peaks into (depth * confidence, confidence).
// Confidence is low where no frame stands out: flat or noisy areas.
kernel void depthFromPeaks(device const Peak *peaks [[buffer(0)]],
                           constant float &noiseFloor [[buffer(1)]],
                           texture2d<float, access::write> weighted [[texture(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
    Peak p = peaks[gid.y * weighted.get_width() + gid.x];
    float depth = p.index;
    if (p.before >= 0.0f && p.after >= 0.0f) {
        // Parabola through the logarithm of the three samples around the peak.
        float l = log(p.before + 1e-12f);
        float c = log(p.best + 1e-12f);
        float r = log(p.after + 1e-12f);
        float curvature = l - 2.0f * c + r;
        if (curvature < 0.0f) {
            depth += clamp(0.5f * (l - r) / curvature, -0.5f, 0.5f);
        }
    }
    float mean = p.total / max(p.count, 1.0f);
    float distinct = saturate(1.0f - mean / max(p.best, 1e-12f));
    // Noise was already subtracted from the focus measure; this fades in what is left.
    float strength = smoothstep(noiseFloor, 10.0f * noiseFloor, p.best);
    float confidence = strength * distinct * distinct;
    weighted.write(float4(depth * confidence, confidence, 0.0f, 0.0f), gid);
}

// 3x3 median of the depth, applied before confidence weighting to drop outliers.
kernel void medianDepth(texture2d<float, access::read> source [[texture(0)]],
                        texture2d<float, access::write> target [[texture(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(source.get_width(), source.get_height());
    float v[9];
    int n = 0;
    float2 center = source.read(gid).rg;
    float own = center.y > 0.0f ? center.x / center.y : 0.0f;
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 s = source.read(clamped(int2(gid) + int2(i, j), size)).rg;
            v[n++] = s.y > 0.0f ? s.x / s.y : own;
        }
    }
    for (int i = 1; i < 9; i++) {
        float x = v[i];
        int j = i - 1;
        while (j >= 0 && v[j] > x) { v[j + 1] = v[j]; j--; }
        v[j + 1] = x;
    }
    target.write(float4(v[4] * center.y, center.y, 0.0f, 0.0f), gid);
}

// Pull: average (depth * confidence, confidence) into the next coarser level.
kernel void pullDepth(texture2d<float, access::read> fine [[texture(0)]],
                      texture2d<float, access::write> coarse [[texture(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(fine.get_width(), fine.get_height());
    int2 p = int2(gid) * 2;
    float2 sum = fine.read(clamped(p, size)).rg
               + fine.read(clamped(p + int2(1, 0), size)).rg
               + fine.read(clamped(p + int2(0, 1), size)).rg
               + fine.read(clamped(p + int2(1, 1), size)).rg;
    coarse.write(float4(0.25f * sum, 0.0f, 0.0f), gid);
}

// Push: where a level lacks confidence, take the depth from the coarser result.
kernel void pushDepth(texture2d<float, access::read> level [[texture(0)]],
                      texture2d<float, access::sample> coarser [[texture(1)]],
                      texture2d<float, access::write> target [[texture(2)]],
                      constant float &trust [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    constexpr sampler linear(coord::pixel, filter::linear, address::clamp_to_edge);
    float2 s = level.read(gid).rg;
    float fallback = coarser.sample(linear, (float2(gid) + 0.5f) * 0.5f).r;
    float own = s.y > 0.0f ? s.x / s.y : fallback;
    target.write(mix(fallback, own, saturate(s.y / trust)), gid);
}

// Top of the pyramid: nothing coarser to fall back to.
kernel void seedDepth(texture2d<float, access::read> level [[texture(0)]],
                      texture2d<float, access::write> target [[texture(1)]],
                      constant float &fallback [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    float2 s = level.read(gid).rg;
    target.write(s.y > 0.0f ? s.x / s.y : fallback, gid);
}

// Method A keeps its average only where there is real detail. Elsewhere noise,
// or the detail of a nearby subject, would decide the weights and leave blotches
// and halos, so those pixels follow the depth map, as in method B.

// Marks the pixels where some frame has full size detail well above the noise.
kernel void detailMask(device const Peak *peaks [[buffer(0)]],
                       constant float &noiseFloor [[buffer(1)]],
                       texture2d<float, access::write> mask [[texture(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    float detail = peaks[gid.y * mask.get_width() + gid.x].detail;
    mask.write(smoothstep(3.0f * noiseFloor, 6.0f * noiseFloor, detail), gid);
}

// The share of the average in a pixel, from the part of its surroundings that is
// marked, so that isolated specks do not count. A 1x1 texture serves every pixel.
static float averageShare(texture2d<float, access::read> coverage, uint2 gid) {
    uint2 size = uint2(coverage.get_width(), coverage.get_height());
    return smoothstep(0.25f, 0.55f, coverage.read(min(gid, size - 1)).r);
}

// Turns the accumulated average into its share of the blend, ready for the
// frames of the depth map to add the rest.
kernel void seedBlend(texture2d<float, access::read> coverage [[texture(0)]],
                      device float4 *sums [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    device float4 &s = sums[gid.y * coverage.get_width() + gid.x];
    s = s.w > 0.0f ? float4(s.rgb / s.w, 1.0f) * averageShare(coverage, gid) : float4(0.0f);
}

// Adds a frame with a linear weight that is 1 when the depth map points at it.
// The tiny constant covers pixels whose chosen frames have no data there.
kernel void accumulateByDepth(texture2d<float, access::read> color [[texture(0)]],
                              texture2d<float, access::read> depth [[texture(1)]],
                              texture2d<float, access::read> coverage [[texture(2)]],
                              device float4 *sums [[buffer(0)]],
                              constant int &frame [[buffer(1)]],
                              uint2 gid [[thread_position_in_grid]]) {
    float4 c = color.read(gid);
    if (c.a <= 0.5f) { return; }
    float weight = max(0.0f, 1.0f - abs(depth.read(gid).r - float(frame))) + 1e-6f;
    weight *= 1.0f - averageShare(coverage, gid);
    sums[gid.y * color.get_width() + gid.x] += float4(c.rgb * weight, weight);
}

// MARK: - Method C: pyramid

static float lumaOf(float3 color) {
    return dot(color, float3(0.25f, 0.65f, 0.1f));
}

// Halves a level with a 5x5 binomial filter. Pixel x of the result is centered
// on pixel 2x of the source.
kernel void pyramidReduce(texture2d<float, access::read> fine [[texture(0)]],
                          texture2d<float, access::write> coarse [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(fine.get_width(), fine.get_height());
    const float k[5] = {0.0625f, 0.25f, 0.375f, 0.25f, 0.0625f};
    float4 sum = 0.0f;
    for (int j = -2; j <= 2; j++) {
        for (int i = -2; i <= 2; i++) {
            sum += k[i + 2] * k[j + 2] * fine.read(clamped(int2(gid) * 2 + int2(i, j), size));
        }
    }
    coarse.write(sum, gid);
}

// The value that a halved level takes at a pixel of the finer one. A band is what
// this leaves out, so adding it back restores the finer level exactly.
static float4 expandAt(texture2d<float, access::read> coarse, uint2 gid) {
    int2 size = int2(coarse.get_width(), coarse.get_height());
    int2 middle = int2(gid / 2);
    float3 wx = (gid.x & 1) ? float3(0.0f, 0.5f, 0.5f) : float3(0.125f, 0.75f, 0.125f);
    float3 wy = (gid.y & 1) ? float3(0.0f, 0.5f, 0.5f) : float3(0.125f, 0.75f, 0.125f);
    float4 sum = 0.0f;
    for (int j = 0; j < 3; j++) {
        for (int i = 0; i < 3; i++) {
            sum += wx[i] * wy[j] * coarse.read(clamped(middle + int2(i - 1, j - 1), size));
        }
    }
    return sum;
}

// Squared luma of a band: how much detail the frame has there. Alpha is below 1
// where the level includes pixels without data.
kernel void bandEnergy(texture2d<float, access::read> fine [[texture(0)]],
                       texture2d<float, access::read> coarse [[texture(1)]],
                       texture2d<float, access::write> energy [[texture(2)]],
                       uint2 gid [[thread_position_in_grid]]) {
    float4 color = fine.read(gid);
    float d = lumaOf(color.rgb - expandAt(coarse, gid).rgb);
    energy.write(color.a < 0.999f ? 0.0f : d * d, gid);
}

// Drops what noise alone measures.
kernel void thresholdActivity(texture2d<float, access::read_write> activity [[texture(0)]],
                              constant float &threshold [[buffer(0)]],
                              uint2 gid [[thread_position_in_grid]]) {
    activity.write(max(activity.read(gid).r - threshold, 0.0f), gid);
}

// A frame is also as active as the detail around it in coarser levels, so that
// plain areas follow the nearest edges. Without this they would average frames in
// which a nearby subject is out of focus, which leaves a halo around it.
kernel void spreadActivity(texture2d<float, access::read_write> activity [[texture(0)]],
                           texture2d<float, access::read> coarse [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    activity.write(activity.read(gid).r + expandAt(coarse, gid).r, gid);
}

// Averages with weights (activity / best activity so far)^4, rescaling the sums
// as `accumulateByFocus` does. `base` is the activity every frame has, so that
// where none stands out all count alike.
static void addByActivity(device float4 *sums, device float *best, uint i,
                          float3 value, float activity, float valid, float base) {
    float a = (activity + base) * valid;
    if (a <= 0.0f) { return; }
    float weight = 1.0f;
    if (a > best[i]) {
        sums[i] *= powr(best[i] / a, 4.0f);
        best[i] = a;
    } else {
        weight = powr(a / best[i], 4.0f);
    }
    sums[i] += float4(value * weight, weight);
}

static float validShare(float alpha) {
    return saturate(2.0f * alpha - 1.0f);
}

kernel void accumulateBand(texture2d<float, access::read> fine [[texture(0)]],
                           texture2d<float, access::read> coarse [[texture(1)]],
                           texture2d<float, access::read> activity [[texture(2)]],
                           device float4 *sums [[buffer(0)]],
                           device float *best [[buffer(1)]],
                           constant float &base [[buffer(2)]],
                           uint2 gid [[thread_position_in_grid]]) {
    float4 color = fine.read(gid);
    addByActivity(sums, best, gid.y * fine.get_width() + gid.x,
                  color.rgb - expandAt(coarse, gid).rgb, activity.read(gid).r, validShare(color.a), base);
}

// The low frequencies below the last band, chosen the same way.
kernel void accumulateBase(texture2d<float, access::read> level [[texture(0)]],
                           texture2d<float, access::read> activity [[texture(1)]],
                           device float4 *sums [[buffer(0)]],
                           device float *best [[buffer(1)]],
                           constant float &base [[buffer(2)]],
                           uint2 gid [[thread_position_in_grid]]) {
    float4 color = level.read(gid);
    addByActivity(sums, best, gid.y * level.get_width() + gid.x,
                  color.rgb, activity.read(gid).r, validShare(color.a), base);
}

// Darkest and brightest luma of every pixel.
kernel void accumulateEnvelope(texture2d<float, access::read> color [[texture(0)]],
                               device float2 *range [[buffer(0)]],
                               constant int &frame [[buffer(1)]],
                               uint2 gid [[thread_position_in_grid]]) {
    uint i = gid.y * color.get_width() + gid.x;
    if (frame == 0) { range[i] = float2(1.0f, 0.0f); }
    float4 c = color.read(gid);
    if (c.a <= 0.5f) { return; }
    float y = lumaOf(c.rgb);
    range[i] = float2(min(range[i].x, y), max(range[i].y, y));
}

kernel void collapseBand(texture2d<float, access::read> coarse [[texture(0)]],
                         texture2d<float, access::write> target [[texture(1)]],
                         device const float4 *sums [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    float4 s = sums[gid.y * target.get_width() + gid.x];
    float3 band = s.w > 0.0f ? s.rgb / s.w : float3(0.0f);
    target.write(float4(band + expandAt(coarse, gid).rgb, 1.0f), gid);
}

// The last step. Adding bands of different frames can overshoot, which shows as
// extra contrast and glare, so no pixel gets darker or brighter than it was in
// some frame.
kernel void collapseFinest(texture2d<float, access::read> coarse [[texture(0)]],
                           texture2d<float, access::write> target [[texture(1)]],
                           device const float4 *sums [[buffer(0)]],
                           device const float2 *range [[buffer(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    uint i = gid.y * target.get_width() + gid.x;
    float4 s = sums[i];
    float3 c = (s.w > 0.0f ? s.rgb / s.w : float3(0.0f)) + expandAt(coarse, gid).rgb;
    float2 limits = range[i];
    if (limits.x <= limits.y) {
        float y = lumaOf(c);
        c += clamp(y, limits.x, limits.y) - y;
    }
    target.write(float4(saturate(c), 1.0f), gid);
}

// For the depth map animation: the sharpest frame of every pixel, in pairs of
// (sharpness, frame).
kernel void trackSharpest(texture2d<float, access::read> focus [[texture(0)]],
                          device float2 *peaks [[buffer(0)]],
                          constant int &frame [[buffer(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    float value = focus.read(gid).r;
    uint i = gid.y * focus.get_width() + gid.x;
    if (frame == 0) {
        peaks[i] = float2(value, 0.0f);
    } else if (value > peaks[i].x) {
        peaks[i] = float2(value, float(frame));
    }
}

// MARK: - Previews

// The area of the full size image shown by a thumbnail, and the number of full
// size pixels covered by each of its pixels.
struct Reduction { float2 origin; float2 step; };

// Method B has no colors until its second pass; this keeps, for the preview,
// each pixel of the sharpest frame seen so far.
kernel void keepSharpest(texture2d<float, access::read> color [[texture(0)]],
                         texture2d<float, access::write> sharpest [[texture(1)]],
                         device const Peak *peaks [[buffer(0)]],
                         constant int &frame [[buffer(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (peaks[gid.y * color.get_width() + gid.x].index == float(frame)) {
        sharpest.write(color.read(gid), gid);
    }
}

kernel void previewTexture(texture2d<float, access::read> source [[texture(0)]],
                           texture2d<float, access::write> target [[texture(1)]],
                           constant Reduction &reduction [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
    uint2 first = uint2(reduction.origin + float2(gid) * reduction.step);
    uint2 last = max(uint2(reduction.origin + float2(gid + 1) * reduction.step), first + 1);
    last = min(last, uint2(source.get_width(), source.get_height()));
    float3 sum = 0.0f;
    float n = 0.0f;
    for (uint y = first.y; y < last.y; y++) {
        for (uint x = first.x; x < last.x; x++) {
            sum += source.read(uint2(x, y)).rgb;
            n += 1.0f;
        }
    }
    target.write(float4(sum / max(n, 1.0f), 1.0f), gid);
}

kernel void previewSums(device const float4 *sums [[buffer(0)]],
                        texture2d<float, access::read> fallback [[texture(0)]],
                        texture2d<float, access::write> target [[texture(1)]],
                        constant Reduction &reduction [[buffer(1)]],
                        constant float &minimumWeight [[buffer(2)]],
                        uint2 gid [[thread_position_in_grid]]) {
    uint width = fallback.get_width();
    uint2 first = uint2(reduction.origin + float2(gid) * reduction.step);
    uint2 last = max(uint2(reduction.origin + float2(gid + 1) * reduction.step), first + 1);
    last = min(last, uint2(width, fallback.get_height()));
    float3 sum = 0.0f;
    float n = 0.0f;
    for (uint y = first.y; y < last.y; y++) {
        for (uint x = first.x; x < last.x; x++) {
            float4 s = sums[y * width + x];
            sum += s.w > minimumWeight ? saturate(s.rgb / s.w) : fallback.read(uint2(x, y)).rgb;
            n += 1.0f;
        }
    }
    target.write(float4(sum / max(n, 1.0f), 1.0f), gid);
}

// A depth thumbnail holds, per pixel, the mean depth of the full size pixels it
// covers where detail was found, and the fraction of them. The shades of gray are
// chosen afterwards, from all the depths present.
kernel void previewPeaks(device const float *peaks [[buffer(0)]],
                         texture2d<float, access::write> target [[texture(0)]],
                         constant Reduction &reduction [[buffer(1)]],
                         constant uint2 &grid [[buffer(2)]],    // floats per pixel, width
                         constant float &minimumFocus [[buffer(3)]],
                         uint2 gid [[thread_position_in_grid]]) {
    uint2 first = uint2(reduction.origin + float2(gid) * reduction.step);
    uint2 last = max(uint2(reduction.origin + float2(gid + 1) * reduction.step), first + 1);
    float sum = 0.0f;
    float found = 0.0f;
    float n = 0.0f;
    for (uint y = first.y; y < last.y; y++) {
        for (uint x = first.x; x < last.x; x++) {
            uint i = (y * grid.y + x) * grid.x;
            if (peaks[i] > minimumFocus) {
                sum += peaks[i + 1];
                found += 1.0f;
            }
            n += 1.0f;
        }
    }
    target.write(float4(sum / max(found, 1.0f), found / max(n, 1.0f), 0.0f, 0.0f), gid);
}

kernel void previewDepth(texture2d<float, access::read> depth [[texture(0)]],
                         texture2d<float, access::write> target [[texture(1)]],
                         constant Reduction &reduction [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    uint2 first = uint2(reduction.origin + float2(gid) * reduction.step);
    uint2 last = max(uint2(reduction.origin + float2(gid + 1) * reduction.step), first + 1);
    last = min(last, uint2(depth.get_width(), depth.get_height()));
    float sum = 0.0f;
    float n = 0.0f;
    for (uint y = first.y; y < last.y; y++) {
        for (uint x = first.x; x < last.x; x++) {
            sum += depth.read(uint2(x, y)).r;
            n += 1.0f;
        }
    }
    target.write(float4(sum / max(n, 1.0f), 1.0f, 0.0f, 0.0f), gid);
}

// MARK: - Source map

// Methods A and B. Where the average rules (A), the frame of the sharpest peak;
// elsewhere the frame the depth map points at.
kernel void sourceFromDepth(texture2d<float, access::read> depth [[texture(0)]],
                            texture2d<float, access::read> coverage [[texture(1)]],
                            texture2d<ushort, access::write> index [[texture(2)]],
                            device const Peak *peaks [[buffer(0)]],
                            constant int &frames [[buffer(1)]],
                            uint2 gid [[thread_position_in_grid]]) {
    uint width = depth.get_width();
    float chosen = averageShare(coverage, gid) >= 0.5f
        ? peaks[gid.y * width + gid.x].index
        : depth.read(gid).r;
    index.write(ushort(clamp(int(round(chosen)), 0, frames - 1)), gid);
}

// Method C. The frame of the sharpest measure, as the median of its 5x5 surroundings.
kernel void sourceFromSharpest(texture2d<ushort, access::write> index [[texture(0)]],
                               device const float2 *peaks [[buffer(0)]],
                               uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(index.get_width(), index.get_height());
    ushort values[25];
    for (int j = 0; j < 5; j++) {
        for (int i = 0; i < 5; i++) {
            uint2 p = clamped(int2(gid) + int2(i - 2, j - 2), size);
            values[j * 5 + i] = ushort(peaks[p.y * size.x + p.x].y);
        }
    }
    // Partial selection sort up to the middle element.
    for (int i = 0; i <= 12; i++) {
        int smallest = i;
        for (int j = i + 1; j < 25; j++) {
            if (values[j] < values[smallest]) { smallest = j; }
        }
        ushort held = values[i];
        values[i] = values[smallest];
        values[smallest] = held;
    }
    index.write(values[12], gid);
}
"""
