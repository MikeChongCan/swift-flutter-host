#include <flutter/runtime_effect.glsl>

uniform vec2 uExtent;
uniform sampler2D uBackdrop;
uniform sampler2D uSource;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uExtent;
  vec4 src = texture(uSource, uv);
  vec4 dst = texture(uBackdrop, uv);
  // Premultiply the linear burn in the overlap. The nonoverlapping
  // contributions and the alpha follow ordinary source-over composition.
  vec3 overlap = max(vec3(0.0), src.rgb * dst.a + dst.rgb * src.a - src.a * dst.a);
  vec3 rgb = src.rgb * (1.0 - dst.a) + dst.rgb * (1.0 - src.a) + overlap;
  fragColor = vec4(rgb, src.a + dst.a * (1.0 - src.a));
}
