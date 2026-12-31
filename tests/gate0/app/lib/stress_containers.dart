part of 'phone_probes.dart';

// A parked tab or covered sheet may still have a label in the scene.
Rect _activeButton(SwiftHost host, String title) {
  final button = gate.button(title);
  final rect = _bounds(button);
  if (rect.isEmpty || host.scene.buttonAt(rect.center) != button) {
    throw StateError('Cannot reach "$title" at $rect');
  }
  return rect;
}

Future<void> _stressSheets(SwiftHost host, _Check check) async {
  const cycles = 8;
  final scene = host.scene;
  var longest = 0;
  Future<void> press(String title, int depth, String expected) async {
    _activeButton(host, title);
    gate.press(title);
    for (var frames = 1; frames <= 240; frames++) {
      await gate.frame();
      final sheets = scene.nodes.values.where((node) => node.kind == NodeKind.sheet);
      if (sheets.length == depth && sheets.every((node) => node.offsetY == 0) && gate.shows(expected)) {
        longest = math.max(longest, frames);
        return;
      }
    }
    throw StateError('After "$title" expected depth $depth and "$expected" within 240 frames');
  }

  for (var cycle = 1; cycle <= cycles; cycle++) {
    await press('Edit draft', 1, 'Reviews 0');
    final editor = scene.singleSheet;
    await press('Review draft', 2, 'Finish review');
    await press('Finish review', 1, 'Reviews 1');
    if (scene.singleSheet != editor || gate.shows('Finish review')) {
      throw StateError('Cycle $cycle lost its editor or retained the review');
    }
    await press('Save draft', 0, 'Saved drafts $cycle');
    if (scene.hasSheets || gate.shows('Review draft') || gate.shows('Save draft')) {
      throw StateError('Cycle $cycle left a sheet or editor controls mounted');
    }
    _activeButton(host, 'Edit draft');
  }
  check('nested', longest > 0 && longest <= 240, '$cycles cycles, depth 0-1-2-1-0, longest transition $longest frames');
  check('dismissals', gate.shows('Saved drafts $cycles') && !scene.hasSheets, '$cycles saves and $cycles reviews');
}

Future<void> _stressTabs(SwiftHost host, _Check check) async {
  const names = ['Books', 'News', 'Audio', 'Notes'];
  final counts = List.filled(names.length, 0);
  // Give each tab a different local value, then switch once per frame.
  const switches = 64;
  for (var step = 0; step <= switches; step++) {
    final index = step % names.length, name = names[index];
    if (step > 0) {
      _activeButton(host, name);
      gate.press(name);
      await gate.frame();
    }
    _activeButton(host, '$name read ${counts[index]}');
    if (counts[index] <= index) {
      gate.press('$name read ${counts[index]}');
      counts[index]++;
      await gate.frame();
      _activeButton(host, '$name read ${counts[index]}');
    }
  }
  check('switches', listEquals(counts, [1, 2, 3, 4]), '$switches switches, retained read counts $counts');
}

Future<void> _stressRotation(SwiftHost host, _Check check) async {
  const portrait = Size(834, 1194), landscape = Size(1194, 834);
  final resize = stressWindowSize;
  final view = WidgetsBinding.instance.platformDispatcher.views.single;
  var changes = 0;
  try {
    // Start in portrait so the initial resize from a phone does not count.
    for (var turn = 0; turn <= 50; turn++) {
      final wide = turn.isOdd, size = wide ? landscape : portrait;
      if (turn > 0) gate.press('Next page');
      if (resize != null) {
        await resize(size);
        await gate.frame(); // SwiftView reports the physical change during paint.
      } else {
        host.updateView(MediaQueryData(size: size, devicePixelRatio: view.devicePixelRatio),
            Offset.zero & size, TextDirection.ltr);
      }
      await gate.frame();
      final next = _activeButton(host, 'Next page').center;
      final pane = Rect.fromLTRB(wide ? 300 : 0, wide ? 0 : 100, size.width, size.height);
      final backgrounds = host.scene.nodes.values.where((node) => node.kind == NodeKind.shape).map(_bounds);
      if (!backgrounds.any((rect) => _matches(rect, pane)) || !pane.contains(next) ||
          pane.contains(_bounds(gate.textNode('Chapters')).center) || !gate.shows('Reading page ${turn + 1}')) {
        throw StateError('Turn $turn expected page ${turn + 1} in $pane, got ${backgrounds.toList()}, next at $next');
      }
      if (turn > 0) changes++;
    }
    check('relayout', changes == 50, '$changes rotations $portrait / $landscape, ${resize == null ? "bridge" : "physical"} metrics');
  } finally {
    if (resize != null) {
      await resize(null);
    } else {
      final query = MediaQueryData.fromView(view);
      host.updateView(query, Offset.zero & query.size, TextDirection.ltr);
    }
    await gate.frame();
  }
}
