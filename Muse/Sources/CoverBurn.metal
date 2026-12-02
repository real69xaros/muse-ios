#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Now-playing cover change: the old cover burns away like paper (glowing edge, charred rim)
// and the next cover shows through from behind.

static float museHash(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
}

static float museNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(museHash(i), museHash(i + float2(1.0, 0.0)), u.x),
               mix(museHash(i + float2(0.0, 1.0)), museHash(i + float2(1.0, 1.0)), u.x), u.y);
}

static float museFbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 5; i++) {
        v += a * museNoise(p);
        p *= 2.0;
        a *= 0.5;
    }
    return v;
}

[[ stitchable ]] half4 museBurn(float2 position, SwiftUI::Layer layer, float progress, float2 size) {
    half4 c = layer.sample(position);
    if (progress <= 0.0) { return c; }
    float2 uv = position / max(size, float2(1.0));
    // ragged noise, burning from the bottom corner upwards
    float n = museFbm(uv * 5.0) * 0.7 + (1.0 - uv.y) * 0.2 + (1.0 - uv.x) * 0.1;
    float front = progress * 1.3 - 0.15;
    float d = n - front;
    if (d < 0.0) { return half4(0.0); }
    const float glow = 0.035;
    const float charRim = 0.09;
    if (d < glow) {
        // the burning edge: white-yellow at the front, orange behind it
        float k = d / glow;
        half3 fire = mix(half3(1.0, 0.95, 0.65), half3(1.0, 0.42, 0.05), half(k));
        return half4(fire * c.a, c.a);
    }
    if (d < charRim) {
        // charred brown rim fading into the untouched cover
        float k = (d - glow) / (charRim - glow);
        half3 ember = mix(half3(0.55, 0.12, 0.02), c.rgb * 0.35h, half(min(k * 1.6, 1.0)));
        half3 col = mix(ember, c.rgb, half(k * k));
        return half4(col, c.a);
    }
    return c;
}
