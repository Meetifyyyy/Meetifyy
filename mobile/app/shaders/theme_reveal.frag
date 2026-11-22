#version 460 core

// The theme reveal's overlay (lib/core/theme/theme_reveal.dart): composites
// the old theme's snapshot outside a circle of uRadius around uOrigin and
// (when uHasNew > 0.5) the new theme's snapshot inside it, in one full-screen
// GPU pass with no stencil clip and no live re-rasterization of the app.
//
// Uses squared distance branches (single exit for cross-platform shader
// compatibility) so pixels already revealed inside the circle skip sqrt() and
// fetch only uNewSnapshot (or output transparent in single-snapshot fallback),
// and pixels outside the 2 × uEdge ring skip sqrt() and fetch only uSnapshot.

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform vec2 uOrigin;
uniform float uRadius;
uniform float uEdge;
uniform float uHasNew;
uniform sampler2D uSnapshot;
uniform sampler2D uNewSnapshot;

out vec4 fragColor;

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 d = p - uOrigin;
  float distSq = dot(d, d);
  float inner = max(0.0, uRadius - uEdge);
  float outer = uRadius + uEdge;
  vec2 uv = p / uSize;
  if (distSq <= inner * inner) {
    fragColor = uHasNew > 0.5 ? texture(uNewSnapshot, uv) : vec4(0.0);
  } else if (distSq >= outer * outer) {
    fragColor = texture(uSnapshot, uv);
  } else {
    float outside = smoothstep(inner, outer, sqrt(distSq));
    vec4 oldColor = texture(uSnapshot, uv);
    fragColor = uHasNew > 0.5
        ? mix(texture(uNewSnapshot, uv), oldColor, outside)
        : oldColor * outside;
  }
}
