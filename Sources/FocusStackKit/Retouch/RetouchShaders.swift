/// The brush kernel, compiled together with the stacking kernels.
let retouchSource = """

// MARK: - Retouching

struct StampParams {
    float2 center;      // in canvas pixels; pixel centers are at +0.5
    float radius;
    float hardness;
    float tolerance;
    float gain;
    int mode;           // 0 copy from a frame, 1 clone, 2 erase
    int textureOnly;
    int2 box;           // first canvas pixel of the stamp
    int2 shift;         // clone: the source of pixel q is q + shift
    int2 frameOrigin;   // copy: canvas pixel q is frame pixel q + frameOrigin
    int2 targetOrigin;  // canvas position of pixel (0, 0) of the target copy
    int2 sourceOrigin;  // canvas position of pixel (0, 0) of the source copy
    int frame;          // what the source map says where a frame was copied
    int editsMap;
};

static float3 targetColor(texture2d<float, access::read> target, constant StampParams &s, int2 q) {
    int2 size = int2(target.get_width(), target.get_height());
    return target.read(uint2(clamp(q - s.targetOrigin, int2(0), size - 1))).rgb;
}

static float3 sourceColor(texture2d<float, access::read> copy, texture2d<float, access::read> frame,
                          constant StampParams &s, int2 q) {
    if (s.mode == 0) {
        int2 size = int2(frame.get_width(), frame.get_height());
        return frame.read(uint2(clamp(q + s.frameOrigin, int2(0), size - 1))).rgb;
    }
    int2 size = int2(copy.get_width(), copy.get_height());
    return copy.read(uint2(clamp(q + s.shift - s.sourceOrigin, int2(0), size - 1))).rgb;
}

// One round dab. The target and source copies hold the pixels as they were
// before the dab, so that reading around a pixel never sees the writes of its neighbors.
kernel void stampBrush(texture2d<float, access::read_write> canvas [[texture(0)]],
                       texture2d<float, access::read> target [[texture(1)]],
                       texture2d<float, access::read> copy [[texture(2)]],
                       texture2d<float, access::read> frame [[texture(3)]],
                       texture2d<float, access::read> base [[texture(4)]],
                       texture2d<ushort, access::read_write> map [[texture(5)]],
                       texture2d<ushort, access::read> baseMap [[texture(6)]],
                       constant StampParams &s [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    int2 q = s.box + int2(gid);
    int2 size = int2(canvas.get_width(), canvas.get_height());
    if (any(q < 0) || any(q >= size)) { return; }

    float dist = length(float2(q) + 0.5f - s.center);
    float mask = s.hardness >= 0.999f
        ? saturate(s.radius - dist + 0.5f)
        : 1.0f - smoothstep(s.hardness, 1.0f, dist / s.radius);
    if (mask <= 0.0f) { return; }

    float3 here = targetColor(target, s, q);
    if (s.tolerance < 0.999f) {
        float3 middle = 0.0f;
        int2 c = int2(floor(s.center));
        for (int j = -1; j <= 1; j++) {
            for (int i = -1; i <= 1; i++) { middle += targetColor(target, s, c + int2(i, j)); }
        }
        middle /= 9.0f;
        float3 d = here - middle;
        float distance = sqrt(0.30f * d.x * d.x + 0.59f * d.y * d.y + 0.11f * d.z * d.z);
        float limit = 0.5f * s.tolerance;
        mask *= 1.0f - smoothstep(0.7f * limit, limit, distance);
        if (mask <= 0.0f) { return; }
    }

    float3 result;
    if (s.mode == 2) {
        result = base.read(uint2(q)).rgb;
    } else if (s.textureOnly != 0) {
        // The target keeps its color; the detail of the source is brought in on top.
        float3 lowTarget = 0.0f, lowSource = 0.0f;
        for (int j = -3; j <= 3; j++) {
            for (int i = -3; i <= 3; i++) {
                int2 o = q + int2(2 * i, 2 * j);
                lowTarget += targetColor(target, s, o);
                lowSource += sourceColor(copy, frame, s, o);
            }
        }
        lowTarget /= 49.0f;
        lowSource /= 49.0f;
        result = lowTarget + s.gain * (sourceColor(copy, frame, s, q) - lowSource);
    } else {
        result = s.gain * sourceColor(copy, frame, s, q);
    }
    float4 current = canvas.read(uint2(q));
    canvas.write(float4(mix(current.rgb, saturate(result), mask), current.a), uint2(q));
    if (mask > 0.5f && s.editsMap != 0) {
        map.write(s.mode == 2 ? baseMap.read(uint2(q)) : ushort4(ushort(s.frame)), uint2(q));
    }
}
"""
