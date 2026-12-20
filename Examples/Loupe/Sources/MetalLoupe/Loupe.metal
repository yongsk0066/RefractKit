#include <metal_stdlib>
using namespace metal;

// Both images start at the top left. The point grid has a one-point pitch.
kernel void writeLoupe(texture2d<float, access::write> height [[texture(0)]],
                       texture2d<float, access::write> mask [[texture(1)]],
                       device const uchar2 *codes [[buffer(0)]],
                       constant float &offset [[buffer(1)]],
                       constant uint &count [[buffer(2)]],
                       uint2 p [[thread_position_in_grid]]) {
    float2 q = float2(p) + 0.5f - float2(80.0f + offset, 80.0f);
    constexpr float radius = 112.0f;
    constexpr float aperture = 56.0f;
    constexpr float range = 136.0f;
    float r2 = dot(q, q);
    float coverage = r2 <= aperture * aperture ? 1.0f : 0.0f;
    float z = sqrt(max(0.0f, radius * radius - r2));
    float rim = sqrt(radius * radius - aperture * aperture);
    // Use the same difference of squares as the static cap near the rim.
    float potential = 9.0f * max(0.0f, aperture * aperture - r2) / (z + rim);
    float h = clamp(0.5f * potential / range, 0.0f, 0.5f);
    uint index = uint(floor(h * float(count - 1) + 0.5f));
    float2 code = float2(codes[index]) / 255.0f;
    height.write(float4(code.xxx, code.y), p);
    mask.write(float4(coverage), p);
}
