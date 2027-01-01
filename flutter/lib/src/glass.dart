import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'shape.dart';
import 'text.dart';

class GlassEffect {
  GlassEffect.read(WireReader reader)
    : path = WirePath.read(reader), pathSize = ui.Size(reader.f32(), reader.f32()),
      variant = reader.u8(), container = reader.i32(), spacing = reader.f32(),
      shape = reader.i32(), union = reader.i32(), _flags = reader.u8(), tint = ui.Color(reader.u32());

  final WirePath path;
  final ui.Size pathSize;
  final int variant, container, shape, union, _flags;
  final double spacing;
  final ui.Color tint;
  bool get matched => _flags & 3 == 1;
  bool get materializes => _flags & 3 == 2;
  bool get interactive => _flags & 4 != 0;
  bool get dark => _flags & 8 != 0;
  bool get reduceTransparency => _flags & 16 != 0;
  bool get isMaterial => variant & 0x80 != 0;

  Object family(int presentation) => (presentation, container, variant, shape, tint, dark, reduceTransparency);
}

typedef GlassMember = ({int id, GlassEffect effect, ui.Path path, ui.Path? clip, double opacity,
  double progress, int presentation, bool pressed, bool inButton});

class GlassSurface {
  GlassSurface(this.path, this.effect, this.opacity, this.pressed, {this.inButton = false});

  final ui.Path path;
  final GlassEffect effect;
  final double opacity;
  final bool pressed, inButton;

  late final bounds = path.getBounds();
  // Include three standard deviations of input and a guard for rounding
  // at antialiased edges. Clip the result to the actual outline.
  late final sampleBounds = bounds.inflate(3 * sigma + 4);

  double get sigma {
    if (effect.reduceTransparency) return 0;
    if (!effect.isMaterial) return (effect.variant == 1 ? 4.0 : 12.0) * opacity;
    final thickness = (effect.variant & 0x3f).clamp(0, 5);
    final inactive = effect.variant & 0x40 != 0;
    return const [6.0, 9.0, 12.0, 16.0, 20.0, 10.0][thickness] * (inactive ? .8 : 1) * opacity;
  }

  void paint(ui.Canvas canvas, ui.Path outline) {
    if (effect.isMaterial) {
      canvas.drawPath(outline, ui.Paint()..color = effect.tint.withValues(alpha: effect.tint.a * opacity));
      return;
    }
    final base = effect.dark ? .055 : .97;
    final alpha = effect.reduceTransparency ? 1.0 : effect.variant == 1 ? .16 : .43;
    final background = ui.Color.from(alpha: alpha * opacity, red: base, green: base, blue: base);
    final tint = effect.tint.withValues(alpha: effect.tint.a * .33 * opacity);
    canvas.save();
    canvas.clipPath(outline);
    canvas.drawPath(outline, ui.Paint()..color = ui.Color.alphaBlend(tint, background));
    final rim = ui.Paint()..style = ui.PaintingStyle.stroke;
    if (effect.interactive && !inButton && !pressed && effect.container == 0 &&
        effect.variant == 0 && !effect.dark && effect.tint.a == 0) {
      // The clip keeps one point of the stroke inside. A white highlight alone
      // disappears over pale fills. Fade through transparent into a lower shade.
      final bounds = outline.getBounds();
      rim
        ..strokeWidth = 2
        ..shader = ui.Gradient.linear(bounds.topCenter, bounds.center, [
          ui.Color.fromRGBO(255, 255, 255, .62 * opacity),
          const ui.Color(0x00ffffff), const ui.Color(0x00000000),
          ui.Color.fromRGBO(0, 0, 0, .045 * opacity),
        ], const [0, .5, .5, 1]);
    } else {
      rim
        ..strokeWidth = pressed ? 1.3 : 0.65
        ..color = ui.Color.fromRGBO(255, 255, 255, (pressed ? .62 : .29) * opacity);
    }
    canvas.drawPath(outline, rim);
    canvas.restore();
  }
}

/// Draw a combined material before the first member's foreground. Use a single
/// clip and tint so shared pixels do not become darker or blur twice.
Map<int, GlassSurface> glassSurfaces(List<GlassMember> members) {
  ui.Path clipped(ui.Path path, ui.Path? clip) => clip == null ? path : ui.Path.combine(ui.PathOperation.intersect, path, clip);
  ui.Path add(ui.Path a, ui.Path b) => ui.Path.combine(ui.PathOperation.union, a, b);
  double gap(ui.Rect a, ui.Rect b) {
    final dx = math.max(0, math.max(a.left - b.right, b.left - a.right));
    final dy = math.max(0, math.max(a.top - b.bottom, b.top - a.bottom));
    return math.sqrt(dx * dx + dy * dy);
  }

  final byFamily = <Object, List<GlassMember>>{};
  for (final member in members) {
    final family = member.effect.container == 0 ? member.id : member.effect.family(member.presentation);
    byFamily.putIfAbsent(family, () => []).add(member);
  }

  final results = <int, GlassSurface>{};
  for (final family in byFamily.values) {
    final adjusted = <GlassMember>[];
    for (final member in family) {
      var path = member.path;
      if (member.effect.matched && member.progress < 1 && member.effect.spacing > 0) {
        final to = path.getBounds();
        var nearest = member.effect.spacing;
        ui.Rect? from;
        for (final other in family) {
          if (other.id == member.id || other.progress < 1) continue;
          final bounds = other.path.getBounds(), distance = gap(to, bounds);
          if (distance >= nearest) continue;
          nearest = distance;
          from = bounds;
        }
        if (from != null && !to.isEmpty) {
          final rect = ui.Rect.lerp(from, to, member.progress)!;
          final sx = rect.width / to.width, sy = rect.height / to.height;
          path = path.transform(Float64List(16)
            ..[0] = sx ..[5] = sy ..[10] = 1 ..[15] = 1
            ..[12] = rect.left - to.left * sx ..[13] = rect.top - to.top * sy);
        }
      }
      path = clipped(path, member.clip);
      if (!path.getBounds().isEmpty) adjusted.add((id: member.id, effect: member.effect, path: path, clip: member.clip,
          opacity: member.opacity, progress: member.progress, presentation: member.presentation,
          pressed: member.pressed, inButton: member.inButton));
    }

    while (adjusted.isNotEmpty) {
      final group = [adjusted.removeAt(0)];
      var joined = group.first.path, opacity = group.first.opacity, pressed = group.first.pressed;
      for (var i = 0; i < group.length; i++) {
        final a = group[i], aBounds = a.path.getBounds();
        for (var j = 0; j < adjusted.length;) {
          final b = adjusted[j], bBounds = b.path.getBounds();
          final distance = gap(aBounds, bBounds), spacing = math.min(a.effect.spacing, b.effect.spacing);
          final explicit = a.effect.union != 0 && a.effect.union == b.effect.union;
          final materializing = (a.effect.materializes && a.progress < 1) || (b.effect.materializes && b.progress < 1);
          final nearby = !materializing && a.effect.union == b.effect.union &&
              (aBounds.overlaps(bBounds) || spacing > 0 && distance < spacing);
          if (!explicit && !nearby) {
            j++;
            continue;
          }
          group.add(adjusted.removeAt(j));
          joined = add(joined, b.path);
          opacity = math.max(opacity, b.opacity);
          pressed |= b.pressed;
          if (nearby && distance > 0) {
            final width = math.min(aBounds.shortestSide, bBounds.shortestSide) * .48 * math.pow(1 - distance / spacing, 2);
            final start = aBounds.center, end = bBounds.center;
            final vector = end - start;
            final normal = ui.Offset(vector.dy, -vector.dx) / vector.distance * (width / 2);
            final bridge = ui.Path()..addPolygon([start + normal, end + normal, end - normal, start - normal], true);
            // Keep the bridge inside both scroll/mask clips when they differ.
            joined = add(joined, clipped(clipped(bridge, a.clip), b.clip));
          }
        }
      }
      results[group.first.id] = GlassSurface(joined, group.first.effect, opacity, pressed, inButton: group.first.inButton);
    }
  }
  return results;
}
