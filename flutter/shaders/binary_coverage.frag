#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform sampler2D uCoverage;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  fragColor = vec4(step(0.5, texture(uCoverage, uv).a));
}
