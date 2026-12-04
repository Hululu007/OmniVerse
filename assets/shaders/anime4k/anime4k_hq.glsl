//!HOOK MAIN
//!BIND HOOKED
//!DESC Anime4K HQ - Multi-directional Gradient Edge Reconstruction

// 画质档：25 tap 多方向梯度感知边缘重建 + 细节增强。
// 通过四个对角方向的最小梯度判断边缘走向，沿边缘方向插值、
// 垂直边缘方向锐化，减少锯齿与光晕。

float anime4k_hq_luma(vec3 color) {
    return dot(color, vec3(0.299, 0.587, 0.114));
}

vec4 hook() {
    vec4 center = HOOKED_texOff(vec2(0.0, 0.0));

    vec4 n1 = HOOKED_texOff(vec2(0.0, -1.0));
    vec4 s1 = HOOKED_texOff(vec2(0.0, 1.0));
    vec4 w1 = HOOKED_texOff(vec2(-1.0, 0.0));
    vec4 e1 = HOOKED_texOff(vec2(1.0, 0.0));

    vec4 nw = HOOKED_texOff(vec2(-1.0, -1.0));
    vec4 ne = HOOKED_texOff(vec2(1.0, -1.0));
    vec4 sw = HOOKED_texOff(vec2(-1.0, 1.0));
    vec4 se = HOOKED_texOff(vec2(1.0, 1.0));

    vec4 n2 = HOOKED_texOff(vec2(0.0, -2.0));
    vec4 s2 = HOOKED_texOff(vec2(0.0, 2.0));
    vec4 w2 = HOOKED_texOff(vec2(-2.0, 0.0));
    vec4 e2 = HOOKED_texOff(vec2(2.0, 0.0));

    float lc = anime4k_hq_luma(center.rgb);
    float ln = anime4k_hq_luma(n1.rgb);
    float ls = anime4k_hq_luma(s1.rgb);
    float lw = anime4k_hq_luma(w1.rgb);
    float le = anime4k_hq_luma(e1.rgb);
    float lnw = anime4k_hq_luma(nw.rgb);
    float lne = anime4k_hq_luma(ne.rgb);
    float lsw = anime4k_hq_luma(sw.rgb);
    float lse = anime4k_hq_luma(se.rgb);

    // 四个方向的梯度能量
    float g_h = abs(le - lw);
    float g_v = abs(ln - ls);
    float g_d1 = abs(lse - lnw);
    float g_d2 = abs(lne - lsw);
    float g_min = min(min(g_h, g_v), min(g_d1, g_d2));

    // 沿最小梯度方向（即边缘走向）做平滑，抑制锯齿
    vec3 along;
    if (g_min == g_h) {
        along = (n1.rgb + s1.rgb) * 0.5;
    } else if (g_min == g_v) {
        along = (w1.rgb + e1.rgb) * 0.5;
    } else if (g_min == g_d1) {
        along = (nw.rgb + se.rgb) * 0.5;
    } else {
        along = (ne.rgb + sw.rgb) * 0.5;
    }

    vec3 cross_blur = (n1.rgb + s1.rgb + w1.rgb + e1.rgb) * 0.25;
    vec3 far_blur = (n2.rgb + s2.rgb + w2.rgb + e2.rgb) * 0.25;

    // 细节层：原始高频 + 对角拉普拉斯补偿
    vec3 high_freq = center.rgb - cross_blur;
    vec3 diagonal = center.rgb * 4.0 - (nw.rgb + ne.rgb + sw.rgb + se.rgb);

    float edge = smoothstep(0.015, 0.22, max(g_h, g_v));
    vec3 reconstructed = mix(along, center.rgb, 0.55) + high_freq * (0.9 + edge * 0.6);
    reconstructed += diagonal * 0.045;
    reconstructed = mix(reconstructed, far_blur, 0.04);

    // 保边去噪：极低梯度区域收敛到邻域均值，避免噪点被放大
    float low_edge = 1.0 - smoothstep(0.0, 0.02, g_min);
    reconstructed = mix(reconstructed, cross_blur, low_edge * 0.18);

    // 局部对比增强
    reconstructed = clamp(reconstructed, 0.0, 1.0);
    reconstructed = mix(reconstructed, reconstructed * reconstructed * (3.0 - 2.0 * reconstructed), 0.10);

    return vec4(clamp(reconstructed, 0.0, 1.0), center.a);
}
