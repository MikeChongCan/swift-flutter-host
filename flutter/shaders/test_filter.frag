#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uGain;
uniform sampler2D uSource;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  fragColor = texture(uSource, uv).bgra * uGain;
}
