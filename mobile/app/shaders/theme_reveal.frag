#version 460 core

// The theme reveal's overlay (lib/core/theme/theme_reveal.dart): the old
// theme's snapshot everywhere except a circle of uRadius around uOrigin, in
// one full-screen pass with no stencil clip. The edge is antialiased over
// 2 × uEdge. Coordinates are those FlutterFragCoord reports for this canvas
// (logical pixels, the painter's own space).

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform vec2 uOrigin;
uniform float uRadius;
uniform float uEdge;
uniform sampler2D uSnapshot;

out vec4 fragColor;

void main() {
  vec2 p = FlutterFragCoord().xy;
  float outside = smoothstep(uRadius - uEdge, uRadius + uEdge, distance(p, uOrigin));
  fragColor = texture(uSnapshot, p / uSize) * outside;
}
