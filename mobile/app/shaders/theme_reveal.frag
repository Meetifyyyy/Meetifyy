#version 460 core

// The theme reveal's overlay (lib/core/theme/theme_reveal.dart): the old
// theme's snapshot everywhere except a circle of uRadius around uOrigin, in
// one full-screen pass with no stencil clip.
//
// Uses squared distance branches (single exit for cross-platform shader
// compatibility) so pixels already revealed inside the circle skip both sqrt()
// and the uSnapshot texture fetch, and pixels outside the 2 × uEdge ring skip
// sqrt() and smoothstep().

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform vec2 uOrigin;
uniform float uRadius;
uniform float uEdge;
uniform sampler2D uSnapshot;

out vec4 fragColor;

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 d = p - uOrigin;
  float distSq = dot(d, d);
  float inner = max(0.0, uRadius - uEdge);
  float outer = uRadius + uEdge;
  if (distSq <= inner * inner) {
    fragColor = vec4(0.0);
  } else if (distSq >= outer * outer) {
    fragColor = texture(uSnapshot, p / uSize);
  } else {
    float outside = smoothstep(inner, outer, sqrt(distSq));
    fragColor = texture(uSnapshot, p / uSize) * outside;
  }
}
