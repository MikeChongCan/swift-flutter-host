#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform vec4 uRed;
uniform vec4 uGreen;
uniform vec4 uBlue;
uniform vec4 uAlpha;
uniform vec4 uOffset;
uniform sampler2D uSource;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  vec4 p = texture(uSource, uv);
  vec4 result = vec4(dot(uRed, p), dot(uGreen, p), dot(uBlue, p), dot(uAlpha, p)) + uOffset;
  float alpha = clamp(result.a, 0.0, 1.0);
  fragColor = vec4(clamp(result.rgb, vec3(0.0), vec3(alpha)), alpha);
}
