#include <flutter/runtime_effect.glsl>

uniform vec4 uBounds;
uniform vec4 uColor;

out vec4 fragColor;

void main() {
  float leftHalf = step(FlutterFragCoord().x - uBounds.x, uBounds.z * 0.5);
  fragColor = uColor * leftHalf;
}
