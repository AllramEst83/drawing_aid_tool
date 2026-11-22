#version 320 es
// Notan: splits luminance into bands and draws each band as an evenly spaced
// grey. Mirrors posterizeBand in lib/src/filter_math.dart.
precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uBands;
uniform float uT0;
uniform float uT1;
uniform float uT2;
uniform float uT3;
uniform sampler2D uImage;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec4 c = texture(uImage, uv);
  float l = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
  float band = 0.0;
  if (uBands > 1.5 && l >= uT0) band += 1.0;
  if (uBands > 2.5 && l >= uT1) band += 1.0;
  if (uBands > 3.5 && l >= uT2) band += 1.0;
  if (uBands > 4.5 && l >= uT3) band += 1.0;
  float v = band / max(uBands - 1.0, 1.0);
  fragColor = vec4(vec3(v) * c.a, c.a);
}
