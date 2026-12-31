import 'dart:async';
import 'dart:ui' as ui;

import 'text.dart';

/// Programs are immutable and shared. Each paint binds its own uniform values.
class ShaderPrograms {
  ShaderPrograms({required this.onLoaded, required this.report});

  final void Function() onLoaded;
  final void Function(String) report;
  final _loads = <String, Future<void>>{};
  final _programs = <String, ui.FragmentProgram>{};
  ui.Image? _samplerProbe;
  ui.Image? get retainedSamplerProbe => _samplerProbe;
  ui.FragmentShader? _coverageShader;
  ui.ImageFilter? _coverageFilter;
  bool _disposed = false;
  static const plusDarker = 'shaders/plus_darker.frag';
  static const binaryCoverage = 'shaders/binary_coverage.frag';
  static const premultipliedColorMatrix = 'shaders/premultiplied_color_matrix.frag';

  int get requestCount => _loads.length;

  ui.FragmentProgram? lookup(String key) => _programs[key];

  void request(String key) {
    _loads.putIfAbsent(key, () async {
      try {
        final program = key == plusDarker || key == binaryCoverage || key == premultipliedColorMatrix
            ? await _loadPackageShader(key) : await ui.FragmentProgram.fromAsset(key);
        if (_disposed) return;
        _programs[key] = program;
        onLoaded();
      } catch (_) {
        if (!_disposed) report(switch (key) {
          binaryCoverage => 'antialiased(false): coverage shader is unavailable',
          premultipliedColorMatrix => 'GraphicsContext.colorMatrix: premultiplied shader is unavailable',
          _ => 'Shader: no compiled Flutter fragment program at $key',
        });
      }
    });
  }

  static Future<ui.FragmentProgram> _loadPackageShader(String key) async {
    try {
      return await ui.FragmentProgram.fromAsset('packages/swift_host/$key');
    } catch (_) {
      // The package is the root application when running its own tests.
      return ui.FragmentProgram.fromAsset(key);
    }
  }

  Future<void> get pending async { await Future.wait(_loads.values); }

  ui.ImageFilter? get coverageFilter {
    final program = lookup(binaryCoverage);
    if (_coverageFilter == null && program != null) {
      try {
        _coverageShader ??= program.fragmentShader();
        _coverageFilter = ui.ImageFilter.shader(_coverageShader!);
      } on Object {
        report('antialiased(false): coverage shader could not create an image filter');
      }
    }
    return _coverageFilter;
  }

  /// Threshold the silhouette independently of the alpha of the drawing it clips.
  static void maskCoverage(ui.Canvas canvas, ui.Rect area, ui.ImageFilter coverage, ui.Path path, ui.Paint mask) {
    canvas.saveLayer(area, ui.Paint()..blendMode = ui.BlendMode.dstIn..imageFilter = coverage);
    // Keep the input layer defined beyond the silhouette for the filter sampler.
    canvas.drawRect(area, ui.Paint()..color = const ui.Color.from(alpha: 1e-4, red: 0, green: 0, blue: 0));
    canvas.drawPath(path, mask);
    canvas.restore();
  }

  // Paint validates samplers only in debug mode. Probe through the public
  // binding method so an invalid application asset cannot reach the rasterizer.
  bool requiresImageSampler(ui.FragmentShader shader) {
    if (_samplerProbe == null) {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder);
      final picture = recorder.endRecording();
      _samplerProbe = picture.toImageSync(1, 1);
      picture.dispose();
    }
    try {
      shader.setImageSampler(0, _samplerProbe!);
      return true;
    } on Object catch (error) {
      if (error == 'Sampler index out of bounds' || error is RangeError) return false;
      rethrow;
    }
  }

  void dispose() {
    _disposed = true;
    _programs.clear();
    _loads.clear();
    _samplerProbe?.dispose();
    _samplerProbe = null;
    _samplerProbe = null;
    _coverageShader?.dispose();
    _coverageShader = null;
    _coverageFilter = null;
  }
}

class WireShader {
  WireShader.read(WireReader reader, this._programs)
    : asset = reader.string(),
      opacity = reader.f32().clamp(0.0, 1.0),
      _bounds = reader.flag() ? ui.Rect.fromLTWH(reader.f32(), reader.f32(), reader.f32(), reader.f32()) : null,
      _arguments = List.generate(reader.i32(), (_) => List.generate(reader.u8(), (_) => reader.f32())) {
    _programs.request(asset);
  }

  final ShaderPrograms _programs;
  final String asset;
  final double opacity;
  final ui.Rect? _bounds;
  final List<List<double>> _arguments;
  ui.FragmentShader? _shader;
  int? _floatCount;
  bool? _requiresImage;

  ui.FragmentShader? _bind(ui.Rect bounds, {required bool isFilter}) {
    final shader = _shader ??= _programs.lookup(asset)?.fragmentShader();
    if (shader == null) return null;
    var index = isFilter ? 2 : 0;
    if (isFilter) shader..setFloat(0, 0)..setFloat(1, 0);
    final rect = _bounds ?? bounds;
    for (final argument in _arguments) {
      final values = argument.isEmpty ? [rect.left, rect.top, rect.width, rect.height] : argument;
      for (final value in values) {
        shader.setFloat(index++, value);
      }
    }
    if (_floatCount != index) {
      try {
        shader.setFloat(index, 0);
      } on RangeError {
        _floatCount = index;
        return shader;
      }
      throw StateError('Shader float uniforms were not all bound');
    }
    return shader;
  }

  bool applyPaint(ui.Paint paint, ui.Rect bounds, double opacity) {
    try {
      final shader = _bind(bounds, isFilter: false);
      if (shader == null) return false;
      if (_requiresImage ??= _programs.requiresImageSampler(shader)) throw StateError('A paint shader cannot bind image samplers');
      paint
        ..shader = shader
        ..color = ui.Color.fromRGBO(0, 0, 0, this.opacity * opacity);
      return true;
    } on Object {
      _programs.report('Shader: check uniforms and samplers in $asset');
      return false;
    }
  }

  ui.ImageFilter? imageFilter(ui.Rect bounds, String use) {
    if (!ui.ImageFilter.isShaderFilterSupported) {
      _programs.report('$use: Flutter fragment filters require Impeller');
      return null;
    }
    try {
      final shader = _bind(bounds, isFilter: true);
      return shader == null ? null : ui.ImageFilter.shader(shader);
    } on Object {
      _programs.report('$use: check the input size, sampler and uniforms in $asset');
      return null;
    }
  }
}

class WireShaderEffect {
  WireShaderEffect.read(WireReader reader, ShaderPrograms programs)
    : _use = _names[reader.u8()],
      _padding = ui.Offset(reader.f32(), reader.f32()),
      shader = WireShader.read(reader, programs);

  static List<WireShaderEffect> readList(WireReader reader, ShaderPrograms programs) =>
      List.generate(reader.i32(), (_) => WireShaderEffect.read(reader, programs));

  /// Apply filters in modifier order. The outermost save layer restores last.
  static List<(WireShaderEffect, ui.ImageFilter)> prepare(List<WireShaderEffect> effects, ui.Size size) => [
    for (final effect in effects.reversed)
      if (effect.filter(size) case final filter?) (effect, filter),
  ];

  static void beginAll(ui.Canvas canvas, List<(WireShaderEffect, ui.ImageFilter)> effects, ui.Size size, double opacity) {
    for (final (index, (effect, filter)) in effects.indexed) {
      effect.begin(canvas, size, index == 0 ? opacity : 1, filter);
    }
  }

  static const _names = ['colorEffect', 'distortionEffect', 'layerEffect',
    'GraphicsContext.colorShader', 'GraphicsContext.distortionShader', 'GraphicsContext.layerShader'];

  final String _use;
  final ui.Offset _padding;
  final WireShader shader;

  ui.ImageFilter? filter(ui.Size size) {
    final bounds = ui.Offset.zero & size;
    return bounds.isEmpty ? null : shader.imageFilter(bounds, _use);
  }

  ui.Rect area(ui.Size size) => ui.Rect.fromLTRB(-_padding.dx, -_padding.dy, size.width + _padding.dx, size.height + _padding.dy);

  void begin(ui.Canvas canvas, ui.Size size, double opacity, ui.ImageFilter filter) {
    final bounds = area(size);
    canvas
      ..clipRect(bounds, doAntiAlias: false)
      ..saveLayer(bounds, ui.Paint()..imageFilter = filter..color = ui.Color.fromRGBO(0, 0, 0, opacity));
    // Force a full layer even when only a small part of the view has ink. This
    // also lets a distortion shader sample transparently outside the source.
    canvas.drawRect(bounds, ui.Paint()..color = const ui.Color.from(alpha: 1e-4, red: 0, green: 0, blue: 0));
  }
}
