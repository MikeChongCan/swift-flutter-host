part of 'phone_probes.dart';

typedef _StressRaster = ({int width, int height, int Function(int x, int y) pixel});
typedef _GalleryCell = ({int image, Rect bounds});

const _galleryCount = 200;
const _chartColors = [0x0b72c8, 0x008571, 0xca6a1f, 0x9047b8];
const _paperColor = 0xf1f4f5;

int _stressPointer = 41000;

Future<void> _stressTap(SceneNode node) async {
  final binding = WidgetsBinding.instance, position = _bounds(node).center;
  final pointer = ++_stressPointer;
  binding.handlePointerEvent(PointerDownEvent(pointer: pointer, position: position));
  binding.handlePointerEvent(PointerUpEvent(pointer: pointer, position: position));
  await gate.frame();
  await gate.frame();
}

Future<bool> _stressWait(bool Function() ready) async {
  final clock = Stopwatch()..start();
  while (!ready() && clock.elapsedMilliseconds < 8000) {
    await gate.frame();
  }
  return ready();
}

Future<_StressRaster> _stressRaster(SwiftHost host, Rect region) async {
  final scale = math.min(1.0, 900 / region.longestSide);
  final width = (region.width * scale).ceil(), height = (region.height * scale).ceil();
  if (width <= 0 || height <= 0) throw StateError('empty raster region $region');
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..clipRect(Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), doAntiAlias: false)
    ..scale(scale)
    ..translate(-region.left, -region.top);
  host.scene.paint(canvas);
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width, height);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
      return (width: width, height: height, pixel: (int x, int y) => bytes.getUint32(4 * (y * width + x)) >> 8);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

bool _stressNear(int a, int b, [int tolerance = 12]) =>
    (((a >> 16) & 255) - ((b >> 16) & 255)).abs() <= tolerance &&
    (((a >> 8) & 255) - ((b >> 8) & 255)).abs() <= tolerance &&
    ((a & 255) - (b & 255)).abs() <= tolerance;

Iterable<_GalleryCell> _galleryCells(SwiftHost host, SceneNode scroll) sync* {
  for (final node in host.scene.nodes.values) {
    final image = node.image?.id;
    if (image == null || node.visibleOpacity <= 0) continue;
    for (var ancestor = node.parent; ancestor != null && ancestor != scroll; ancestor = ancestor.parent) {
      if (ancestor.kind == NodeKind.clip) {
        yield (image: image, bounds: _bounds(ancestor));
        break;
      }
    }
  }
}

(int, int) _gallerySize(int id) => (176 + id % 20 * 12, 148 + id ~/ 20 * 13 + id % 7 * 11);

Future<void> _stressGrid(SwiftHost host, _Check check) async {
  final scroll = host.scene.scrolls.single;
  final viewport = _bounds(scroll);
  final jump = scroll.jumpVertically ?? (throw StateError('grid viewport has no scroll controller'));
  int mounted() => host.scene.nodes.values.where((node) => node.image?.id != null).length;
  List<_GalleryCell> visible() => _galleryCells(host, scroll)
      .where((cell) => viewport.contains(cell.bounds.center)).toList();

  final dimensions = {for (var id = 0; id < _galleryCount; id++) _gallerySize(id)};
  final seen = <(int, int)>{};
  var peakMounted = 0, peakBytes = 0, visited = 0;
  Future<bool> collect() async {
    final ready = await _stressWait(() {
      peakMounted = math.max(peakMounted, mounted());
      peakBytes = math.max(peakBytes, host.scene.dataImageBytes);
      final cells = visible();
      return cells.isNotEmpty && cells.every((cell) => host.scene.encodedImage(cell.image) != null);
    });
    if (ready) {
      visited++;
      for (final cell in visible()) {
        final image = host.scene.encodedImage(cell.image)!;
        seen.add((image.width, image.height));
      }
    }
    return ready;
  }

  Future<(bool, List<int>)> bitmap() async {
    final cells = visible().where((cell) => viewport.contains(cell.bounds.topLeft) &&
        viewport.contains(cell.bounds.bottomRight - const Offset(.01, .01))).toList()
      ..sort((a, b) => a.bounds.top == b.bounds.top
          ? a.bounds.left.compareTo(b.bounds.left) : a.bounds.top.compareTo(b.bounds.top));
    if (cells.isEmpty) return (false, <int>[]);
    final region = cells.first.bounds, raster = await _stressRaster(host, region);
    final swatches = [for (final row in [1, 2, 3]) raster.pixel(raster.width ~/ 2, raster.height * row ~/ 4)];
    final corner = raster.pixel(1, 1);
    return (_stressNear(corner, _paperColor) && swatches.every((color) => !_stressNear(color, _paperColor)) &&
        swatches.toSet().length >= 2, swatches);
  }

  final initialReady = await collect();
  final initial = visible();
  final rowCounts = <int, int>{};
  for (final cell in initial) {
    rowCounts.update(cell.bounds.top.round(), (count) => count + 1, ifAbsent: () => 1);
  }
  final rows = rowCounts.keys.toList()..sort();
  final pitch = rows.length >= 2 ? rows[1] - rows[0] : 0;
  final columns = rowCounts.values.fold(0, math.max);
  final grid = initialReady && columns >= 2 && pitch > 110 && pitch < 160 &&
      initial.every((cell) => cell.bounds.width >= 114 && (cell.bounds.height - 104).abs() < 1);
  check('grid', grid, 'tracks=$columns pitch=$pitch viewport=$viewport visible=${initial.length}');
  if (!grid) return;

  final (initialPaint, initialSwatches) = await bitmap();
  check('first-bitmaps', initialPaint && seen.contains(_gallerySize(0)), 'decoded=${seen.length} samples=$initialSwatches');

  // Count the visible rows plus two prefetched rows on each side, with one
  // extra row for partial visibility. The byte limit uses the largest images.
  final cellBudget = math.min(_galleryCount, ((viewport.height / pitch).ceil() + 5) * columns);
  final weights = dimensions.map((size) => size.$1 * size.$2 * 4).toList()..sort((a, b) => b.compareTo(a));
  final byteBudget = weights.take(cellBudget).fold(0, (sum, bytes) => sum + bytes);

  await _stressTap(gate.button('Last'));
  final tailReady = await _stressWait(() => scroll.scrollOffset.dy > viewport.height && gate.shows('Print 200'));
  final tailLoaded = await collect();
  final (tailPaint, tailSwatches) = await bitmap();
  check('last', tailReady && tailLoaded && tailPaint && seen.contains(_gallerySize(199)) &&
      !listEquals(initialSwatches, tailSwatches), 'offset=${scroll.scrollOffset.dy} samples=$tailSwatches');

  await _stressTap(gate.button('First'));
  final returned = await _stressWait(() => scroll.scrollOffset.dy.abs() < 1 && gate.shows('Print 1'));
  check('return', returned && await collect(), 'offset=${scroll.scrollOffset.dy}');

  final end = scroll.scroll!.extent.height - viewport.height;
  final step = viewport.height * .74;
  var sweep = returned && end > viewport.height && step > 0;
  for (var at = step; sweep; at += step) {
    final target = math.min(at, end);
    jump(target);
    await gate.frame();
    await gate.frame();
    sweep = await collect();
    if (target == end || visited > _galleryCount) break;
  }
  check('all-bitmaps', sweep && seen.length == _galleryCount && seen.containsAll(dimensions),
      'distinct decoded dimensions=${seen.length}/$_galleryCount viewports=$visited');
  check('resident-window', peakMounted > 0 && peakMounted <= cellBudget && peakBytes > 0 && peakBytes <= byteBudget,
      'images=$peakMounted/$cellBudget rgbaBytes=$peakBytes/$byteBudget');
  await _stressTap(gate.button('First'));
}

SceneNode _stressCanvas(SwiftHost host) => host.scene.nodes.values.singleWhere((node) => node.drawing != null);

({List<int> pixels, List<int> bands}) _chartInk(_StressRaster raster) {
  final counts = List.filled(_chartColors.length, 0);
  final bands = List.generate(_chartColors.length, (_) => <int>{});
  for (var y = 0; y < raster.height; y++) {
    for (var x = 0; x < raster.width; x++) {
      final color = raster.pixel(x, y);
      for (final (series, target) in _chartColors.indexed) {
        if (!_stressNear(color, target)) continue;
        counts[series]++;
        bands[series].add(x * 16 ~/ raster.width);
      }
    }
  }
  return (pixels: counts, bands: bands.map((entries) => entries.length).toList());
}

Future<void> _stressChart(SwiftHost host, _Check check) async {
  Future<_StressRaster> raster() => _stressRaster(host, _bounds(_stressCanvas(host)));
  bool covers(({List<int> pixels, List<int> bands}) ink) => ink.pixels.every((count) => count >= 100) &&
      ink.bands.every((count) => count >= 12);

  final initial = await raster(), full = _chartInk(initial);
  check('four-series', gate.shows('960 readings') && covers(full), 'ink=${full.pixels} horizontal bands=${full.bands}');

  await _stressTap(gate.button('Recent'));
  final shorter = await raster(), recent = _chartInk(shorter);
  var changed = 0;
  for (var y = 0; y < math.min(initial.height, shorter.height); y++) {
    for (var x = 0; x < math.min(initial.width, shorter.width); x++) {
      if (!_stressNear(initial.pixel(x, y), shorter.pixel(x, y))) changed++;
    }
  }
  check('recent', gate.shows('320 readings') && covers(recent) && changed > 250,
      'ink=${recent.pixels} horizontal bands=${recent.bands} changedPixels=$changed');

  await _stressTap(gate.button('Full range'));
  final restored = _chartInk(await raster());
  check('full-range', gate.shows('960 readings') && covers(restored) && listEquals(full.bands, restored.bands),
      'ink=${restored.pixels} horizontal bands=${restored.bands}');
}

List<int> _mapInk(_StressRaster raster) {
  const colors = [0x76b5d0, 0xb4cf9c, 0xffe5a8, 0x285b72, 0x7f3c98];
  final counts = List.filled(colors.length, 0);
  for (var y = 0; y < raster.height; y++) {
    for (var x = 0; x < raster.width; x++) {
      final pixel = raster.pixel(x, y);
      for (final (index, target) in colors.indexed) {
        if (_stressNear(pixel, target, 8)) counts[index]++;
      }
    }
  }
  return counts;
}

Future<void> _stressMap(SwiftHost host, _Check check) async {
  Iterable<SceneNode> pins() => host.scene.nodes.values.where((node) => node.kind == NodeKind.button &&
      node.accessibility?.identifier?.startsWith('district-pin-') == true);
  SceneNode pin(int id) => pins().singleWhere((node) => node.accessibility!.identifier == 'district-pin-$id');
  Future<_StressRaster> raster() => _stressRaster(host, _bounds(_stressCanvas(host)));

  final map = _bounds(_stressCanvas(host)), nodes = pins().toList();
  final overview = await raster(), initial = _mapInk(overview);
  check('district', gate.shows('Offline illustration') && map.width >= 200 && map.height >= 300 &&
      initial[0] > overview.width * overview.height * .05 && initial[1] > 900 && initial[2] > 500 && initial[3] > 900 && initial[4] == 0,
      'map=$map river/parks/roads/pins/route=$initial');
  check('pin-targets', nodes.length == 24 && nodes.every((node) => map.contains(_bounds(node).center) && node.isTouchable) &&
      nodes.map((node) => node.accessibility!.identifier).toSet().length == 24, 'targets=${nodes.length}');

  await _stressTap(pin(0));
  check('library-callout', gate.shows('Elm Library') && gate.shows('Close details'), 'library=${gate.shows('Elm Library')}');
  await _stressTap(pin(23));
  check('observatory-callout', gate.shows('Observatory') && !gate.shows('Elm Library'), 'observatory=${gate.shows('Observatory')}');
  await _stressTap(gate.button('Close details'));
  check('dismiss-callout', !gate.shows('Close details') && !gate.shows('Observatory'), 'remaining pins=${pins().length}');

  await _stressTap(gate.button('Show routes'));
  final routed = _mapInk(await raster());
  check('route', gate.shows('Hide routes') && routed[4] >= 300 && routed[0] >= initial[0] * .8 && pins().length == 24,
      'river/parks/roads/pins/route=$routed');
}
