shader_type canvas_item;

// Capture the 3D scene & anything behind this UI panel
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;

// Shared theme parameters (updated globally via AeroUI.set_accent_color)
uniform vec4 accent_color : source_color = vec4(0.29, 0.66, 0.91, 1.0);
uniform float blur_amount : hint_range(0.0, 5.0) = 2.6;
uniform float glass_opacity : hint_range(0.0, 1.0) = 0.58;
uniform float sheen_strength : hint_range(0.0, 0.5) = 0.14;

// Per-panel instance parameters (synced automatically by AeroUI)
instance uniform vec2 panel_size = vec2(200.0, 200.0);
instance uniform float corner_radius_px : hint_range(0.0, 32.0) = 8.0;
// 0.0 = Outer frosted frame/toolbar, 1.0 = Brighter inner well (like Scene Tree / Properties)
instance uniform float inner_well_amount : hint_range(0.0, 1.0) = 0.0;

float rounded_box_px(vec2 pos_px, vec2 half_size_px, float radius_px) {
    vec2 q = abs(pos_px) - (half_size_px - radius_px);
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius_px;
}

void fragment() {
    // 1. Sample blurred background behind this panel
    vec3 blurred_bg = textureLod(screen_texture, SCREEN_UV, blur_amount).rgb;

    // 2. Build the light Aero frost color (tinted gently by accent_color)
    vec3 outer_tint = mix(vec3(0.92, 0.96, 0.99), accent_color.rgb, 0.22);
    vec3 inner_tint = mix(vec3(0.97, 0.99, 1.0), accent_color.rgb, 0.08);
    vec3 base_tint = mix(outer_tint, inner_tint, inner_well_amount);

    // Outer panels show more blurred 3D background; inner wells are cleaner white glass
    float effective_opacity = mix(glass_opacity, min(0.88, glass_opacity + 0.28), inner_well_amount);
    vec3 glass = mix(blurred_bg, base_tint, effective_opacity);

    // 3. Subtle diagonal Windows Vista/7 Aero glass light streaks
    float diag = UV.x * 0.65 + UV.y * 0.35;
    float streak1 = smoothstep(0.15, 0.32, diag) * (1.0 - smoothstep(0.32, 0.52, diag));
    float streak2 = smoothstep(0.58, 0.66, diag) * (1.0 - smoothstep(0.66, 0.78, diag));
    float total_sheen = (streak1 * 0.8 + streak2 * 0.45) * sheen_strength * (1.0 - inner_well_amount * 0.5);
    glass += vec3(1.0) * total_sheen;

    // Top-edge soft white highlight gradient
    glass += vec3(1.0) * (1.0 - smoothstep(0.0, 0.12, UV.y)) * 0.12;

    // 4. Pixel-accurate rounded corners & double Aero border
    vec2 pos_px = (UV - 0.5) * panel_size;
    vec2 half_size = panel_size * 0.5 - vec2(0.5);
    float r = min(corner_radius_px, min(half_size.x, half_size.y));
    float dist = rounded_box_px(pos_px, half_size, r);

    float alpha = 1.0 - smoothstep(-0.5, 0.5, dist);

    // Outer subtle dark hairline + inner bright white glass rim
    float outer_border = smoothstep(-1.5, -0.5, dist);
    float inner_rim = smoothstep(-2.5, -1.5, dist) * (1.0 - outer_border);

    vec3 outer_col = mix(vec3(0.42, 0.52, 0.62), accent_color.rgb * 0.65, 0.35);
    glass = mix(glass, vec3(1.0), inner_rim * 0.75);
    glass = mix(glass, outer_col, outer_border * 0.65);

    COLOR = vec4(glass, alpha);
}
