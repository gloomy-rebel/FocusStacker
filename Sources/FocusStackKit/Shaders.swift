/// Metal source, compiled when the engine starts. Keeping it in Swift avoids
/// shipping resource bundles with the command line tool and the app.
let metalSource = """
#include <metal_stdlib>
using namespace metal;

struct Warp { float a; float b; float tx; float ty; };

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

// Resamples a frame onto the reference geometry. Alpha marks pixels with data.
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
    target.write(float4(saturate(sum), valid ? 1.0f : 0.0f), gid);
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
kernel void laplacianEnergy(texture2d<float, access::read> luma [[texture(0)]],
                            texture2d<float, access::read> color [[texture(1)]],
                            texture2d<float, access::write> energy [[texture(2)]],
                            uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(luma.get_width(), luma.get_height());
    int2 p = int2(gid);
    float c = luma.read(gid).r;
    float l = luma.read(clamped(p + int2(-1, 0), size)).r;
    float r = luma.read(clamped(p + int2(1, 0), size)).r;
    float u = luma.read(clamped(p + int2(0, -1), size)).r;
    float d = luma.read(clamped(p + int2(0, 1), size)).r;
    float m = abs(2.0f * c - l - r) + abs(2.0f * c - u - d);
    float valid = color.read(gid).a;
    energy.write(valid > 0.5f ? m * m : 0.0f, gid);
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
"""
