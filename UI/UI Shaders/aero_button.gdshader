shader_type canvas_item;

instance uniform float hover_amount : hint_range(0.0, 1.0) = 0.0;
instance uniform float active_amount : hint_range(0.0, 1.0) = 0.0;
instance uniform float disabled_amount : hint_range(0.0, 1.0) = 0.0;
instance uniform vec2 btn_size = vec2(100.0, 32.0);

uniform vec4 accent_color : source_color = vec4(0.29, 0.66, 0.91, 1.0);
uniform float corner_radius_px : hint_range(0.0, 32.0) = 6.0;

float rounded_box_px(vec2 pos_px, vec2 half_size_px, float radius_px) {
    vec2 q = abs(pos_px) - (half_size_px - radius_px);
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius_px;
}

void fragment() {
    vec4 tex = texture(TEXTURE, UV);

    // 1. Text & Icons: desaturate and dim when disabled
    if (TEXTURE_PIXEL_SIZE != vec2(1.0)) {
        float lum = dot(COLOR.rgb, vec3(0.299, 0.587, 0.114));
        vec3 disabled_text_col = mix(vec3(lum), vec3(0.55, 0.60, 0.66), 0.7);
        vec3 final_text_col = mix(COLOR.rgb, disabled_text_col, disabled_amount);
        float final_text_alpha = tex.a * COLOR.a * mix(1.0, 0.55, disabled_amount);
        COLOR = vec4(final_text_col, final_text_alpha);
    } else {
        // Suppress hover/active glow when disabled
        float effective_hover = hover_amount * (1.0 - disabled_amount);
        float effective_active = active_amount * (1.0 - disabled_amount);

        // Base glass vs. active/hover accent tint
        float tint_strength = max(effective_hover * 0.45, effective_active);
        vec3 base_top = mix(vec3(0.98, 0.99, 1.0), mix(accent_color.rgb, vec3(1.0), 0.55), tint_strength);
        vec3 base_bot = mix(vec3(0.84, 0.89, 0.94), accent_color.rgb, tint_strength);
        vec3 body = mix(base_top, base_bot, UV.y);

        // Classic 50% Frutiger Aero top gloss split (fades out when disabled)
        float gloss_mask = 1.0 - smoothstep(0.47, 0.51, UV.y);
        float gloss_fade = mix(0.55, 0.15, UV.y * 2.0) * (1.0 - disabled_amount * 0.85);
        body = mix(body, vec3(1.0), gloss_mask * gloss_fade);

        // Bottom rim bounce light
        float bottom_glow = smoothstep(0.75, 1.0, UV.y) * 0.25;
        body += accent_color.rgb * bottom_glow * tint_strength;

        // Flatten toward a muted frosted grey when disabled
        vec3 disabled_body = mix(vec3(0.88, 0.91, 0.94), vec3(0.82, 0.86, 0.90), UV.y);
        body = mix(body, disabled_body, disabled_amount);

        // Pixel-accurate rounded corners & double border
        vec2 pos_px = (UV - 0.5) * btn_size;
        vec2 half_size = btn_size * 0.5 - vec2(1.0);
        float r = min(corner_radius_px, min(half_size.x, half_size.y));
        float dist = rounded_box_px(pos_px, half_size, r);

        // Slightly more translucent when disabled so it recedes into the toolbar
        float alpha = (1.0 - smoothstep(-0.5, 0.5, dist)) * mix(1.0, 0.72, disabled_amount);

        float outer_border = smoothstep(-1.5, -0.5, dist);
        float inner_rim = smoothstep(-2.5, -1.5, dist) * (1.0 - outer_border);

        vec3 active_border_col = mix(vec3(0.45, 0.55, 0.65), accent_color.rgb * 0.6, tint_strength);
        vec3 border_col = mix(active_border_col, vec3(0.62, 0.67, 0.73), disabled_amount);

        body = mix(body, vec3(1.0), inner_rim * mix(0.65, 0.25, disabled_amount));
        body = mix(body, border_col, outer_border * 0.75);

        COLOR = vec4(body, alpha);
    }
}
