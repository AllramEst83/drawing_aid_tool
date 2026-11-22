#version 320 es
// Edge outline: Sobel on luminance, drawn as a dark line over the image,
// scaled by uStrength (0..1).
precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uStrength;
// Image pixels per screen pixel: keeps the line the same thickness on the
// phone preview and on the TV.
uniform float uStep;
uniform sampler2D uImage;

out vec4 fragColor;

float lum(vec2 uv) {
  vec3 c = texture(uImage, uv).rgb;
  return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec2 px = max(uStep, 1.0) / uSize;
  float tl = lum(uv + vec2(-px.x, -px.y));
  float tc = lum(uv + vec2(0.0, -px.y));
  float tr = lum(uv + vec2(px.x, -px.y));
  float ml = lum(uv + vec2(-px.x, 0.0));
  float mr = lum(uv + vec2(px.x, 0.0));
  float bl = lum(uv + vec2(-px.x, px.y));
  float bc = lum(uv + vec2(0.0, px.y));
  float br = lum(uv + vec2(px.x, px.y));
  float gx = -tl - 2.0 * ml - bl + tr + 2.0 * mr + br;
  float gy = -tl - 2.0 * tc - tr + bl + 2.0 * bc + br;
  float e = smoothstep(0.08, 0.5, length(vec2(gx, gy)));
  vec4 c = texture(uImage, uv);
  fragColor = vec4(c.rgb * (1.0 - e * uStrength), c.a);
}
