//!HOOK MAIN
//!BIND HOOKED
//!DESC Anime4K Fast - Edge-aware Sharpen

// 效率档：单 pass、9 tap 邻域，自适应边缘锐化 + 轻微对比增强。
// 目标是在低 GPU 负载（移动端 / 集显）下抑制放大后的线条软化。

vec4 hook() {
    vec4 center = HOOKED_texOff(vec2(0.0, 0.0));
    vec4 north = HOOKED_texOff(vec2(0.0, -1.0));
    vec4 south = HOOKED_texOff(vec2(0.0, 1.0));
    vec4 west = HOOKED_texOff(vec2(-1.0, 0.0));
    vec4 east = HOOKED_texOff(vec2(1.0, 0.0));

    vec3 blurred = (north.rgb + south.rgb + west.rgb + east.rgb) * 0.25;
    vec3 detail = center.rgb - blurred;

    // 边缘强度：梯度越大锐化越保守，避免振铃
    float gradient = length(detail);
    float strength = 1.35 / (1.0 + gradient * 6.0);

    vec3 sharpened = center.rgb + detail * strength;

    // 微弱 S 曲线对比增强，提升线条通透度
    sharpened = clamp(sharpened, 0.0, 1.0);
    sharpened = mix(sharpened, sharpened * sharpened * (3.0 - 2.0 * sharpened), 0.08);

    return vec4(clamp(sharpened, 0.0, 1.0), center.a);
}
