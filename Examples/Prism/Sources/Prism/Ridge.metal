#include <metal_stdlib>
using namespace metal;

// A cylindrical lens with round ends. Evaluate in reference points, then
// apply the squared size factor to the optical scale, once, on the CPU.
kernel void ridge(texture2d<float, access::write> map [[texture(0)]],
                  texture2d<float, access::write> mask [[texture(1)]],
                  device const uchar2 *codes [[buffer(0)]],
                  constant uint &levels [[buffer(1)]],
                  uint2 p [[thread_position_in_grid]]) {
    float step = 160.0f / float(map.get_width());
    float2 xy = (float2(p) + 0.5f) * step - 80.0f;
    float2 axis = normalize(float2(2.0f, -1.0f));
    float2 q = float2(dot(xy, axis), dot(xy, float2(-axis.y, axis.x)));
    q.x -= clamp(q.x, -28.0f, 28.0f);
    constexpr float aperture = 31.0f;
    float distance = length(q);
    float alpha = smoothstep(0.0f, 1.0f, 0.5f + (aperture - distance) / step);
    // Leave the height gradient intact beyond the antialiased edge.
    // At 120 pt, the largest extension gives a peak below 116 of 136.
    float support = aperture + 2.25f * step;
    float h = max(0.0f, support * support - dot(q, q)) / 10.0f;
    float normalized = clamp(h / 272.0f, 0.0f, 0.5f);
    uint index = uint(round(normalized * float(levels - 1)));
    float2 code = float2(codes[index]) / 255.0f;
    map.write(float4(code.xxx, code.y), p);
    mask.write(float4(alpha), p);
}
