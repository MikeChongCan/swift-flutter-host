part of 'drawing.dart';

class _ColorMatrix extends _Filter {
  _ColorMatrix.read(WireReader reader, this._programs)
    : _flags = reader.u8(), _values = List.generate(20, (_) => reader.f32()) {
    if (_isPremultiplied && ui.ImageFilter.isShaderFilterSupported) {
      _programs.request(ShaderPrograms.premultipliedColorMatrix);
    }
  }

  final ShaderPrograms _programs;
  final int _flags;
  final List<double> _values;
  bool get _isLinear => _flags & 1 != 0;
  bool get _isPremultiplied => _flags & 2 != 0;
  late final _matrix = ui.ColorFilter.matrix([
    for (final (index, value) in _values.indexed) index % 5 == 4 ? value * 255 : value,
  ]);
  ui.FragmentShader? _shader;
  ui.ImageFilter? _filter;

  ui.ImageFilter? _premultipliedFilter() {
    if (_filter != null) return _filter;
    if (!ui.ImageFilter.isShaderFilterSupported) {
      _programs.report('GraphicsContext.colorMatrix: premultiplied matrices require Impeller');
      return null;
    }
    final program = _programs.lookup(ShaderPrograms.premultipliedColorMatrix);
    if (program == null) return null;
    try {
      final shader = _shader ??= program.fragmentShader();
      var index = 2; // Flutter fills in the input size and texture.
      for (var row = 0; row < 4; row++) {
        for (var column = 0; column < 4; column++) {
          shader.setFloat(index++, _values[5 * row + column]);
        }
      }
      for (var row = 0; row < 4; row++) {
        shader.setFloat(index++, _values[5 * row + 4]);
      }
      return _filter = ui.ImageFilter.shader(shader);
    } on Object {
      _programs.report('GraphicsContext.colorMatrix: could not bind the premultiplied matrix');
      return null;
    }
  }

  @override
  ui.Rect? bounds(ui.Rect? source) => _values[19] > 0 ? null : source;

  @override
  void paint(ui.Canvas canvas, ui.Size size, ui.Rect? input, ui.Rect? output, void Function() source) {
    final paint = ui.Paint();
    if (_isPremultiplied) {
      final filter = _premultipliedFilter();
      if (filter == null) {
        source();
        return;
      }
      paint.imageFilter = filter;
    } else {
      paint.colorFilter = _matrix;
    }
    final area = layerArea(canvas, size, output);
    if (_isLinear) {
      paintLayer(canvas, area, ui.Paint()..colorFilter = const ui.ColorFilter.linearToSrgbGamma(), () {
        canvas
          ..saveLayer(area, paint)
          ..saveLayer(area, ui.Paint()..colorFilter = const ui.ColorFilter.srgbToLinearGamma());
        source();
        canvas..restore()..restore();
      });
    } else {
      paintLayer(canvas, area, paint, source);
    }
  }

  void dispose() {
    _filter = null;
    _shader?.dispose();
    _shader = null;
  }
}
