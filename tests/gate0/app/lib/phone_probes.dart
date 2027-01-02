import 'dart:convert' show utf8;
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:swift_host/swift_host.dart';

import 'gate.dart';
import 'outline_probe.dart';

part 'graphics_memory.dart';
part 'stress.dart';
part 'stress_links.dart';
part 'stress_containers.dart';
part 'stress_drawing.dart';
part 'stress_text.dart';

final phoneProbes = <String, Future<void> Function()>{
  for (final page in graphicsPages.entries)
    page.key: () => _run(page.key, page.value, (host, check) => checkGraphicsPage(page.value, host, check), profile: SceneProfile()),
  'mem-after-blank': () => _run('mem-after-blank', TestScene.memoryEmpty, (empty, check) async {
    // Keep the Flutter engine, window and surface. Open exactly the same
    // two Swift scenes as the independent cold starts, without a readback.
    await checkGraphicsPage(TestScene.memoryEmpty, empty, (step, ok, details) => check('blank-$step', ok, details));
    await wait(2000);
    final list = await gate.show(TestScene.memoryList, profile: SceneProfile());
    await checkGraphicsPage(TestScene.memoryList, list, check);
  }, profile: SceneProfile()),
  'zones': () => _run('zones', TestScene.timeZones, _timeZones),
  'semantics-idle': () => _run('semantics-idle', TestScene.semanticsIdle, _semanticsIdle),
  'stress-links': () => _stress('stress-links', TestScene.stressLinks, _stressLinks),
  'stress-grid': () => _stress('stress-grid', TestScene.stressGrid, _stressGrid),
  'stress-chart': () => _stress('stress-chart', TestScene.stressChart, _stressChart),
  'stress-map': () => _stress('stress-map', TestScene.stressMap, _stressMap),
  'stress-chat': () => _stress('stress-chat', TestScene.stressChat, _stressChat),
  'stress-editor': () => _stress('stress-editor', TestScene.stressEditor, _stressEditor),
  'stress-sheets': () => _stress('stress-sheets', TestScene.stressSheets, _stressSheets),
  'stress-tabs': () => _stress('stress-tabs', TestScene.stressTabs, _stressTabs),
  'stress-rotation': () => _stress('stress-rotation', TestScene.stressRotation, _stressRotation),
  'mask-bounds': () => _run('mask-bounds', TestScene.maskBounds, _maskBounds),
  'menu-navigation': () => _run('menu-navigation', TestScene.menuNavigation, _menuNavigation),
  'outline': () => _run('outline', TestScene.outline, _outline),
  'section-header': () => _run('section-header', TestScene.sectionHeader, _sectionHeader),
  'row-actions': () => _run('row-actions', TestScene.rowActions, _rowActions),
  'field-bounds': () => _run('field-bounds', TestScene.fieldBounds, _fields),
  'large-title': () => _run('large-title', TestScene.largeTitle, _largeTitle),
  'lazy-rows': () => _run('lazy-rows', TestScene.lazyRows, _lazyRows),
  'lazy-list': () => _run('lazy-list', TestScene.lazyList, _lazyRows),
};

typedef _Check = void Function(String, bool, Object);

Future<void> _run(String name, TestScene scene, Future<void> Function(SwiftHost, _Check) body, {SceneProfile? profile}) async {
  gate.result.value = '';
  var passed = 0, total = 0;
  void check(String step, bool ok, Object details) {
    total++;
    if (ok) passed++;
    gate.log('GATE $name $step ${ok ? 'PASS' : 'FAIL'} $details');
  }

  try {
    await body(await gate.show(scene, profile: profile), check);
  } catch (error) {
    check('run', false, error);
  } finally {
    gate.log('GATE $name DONE $passed/$total');
  }
}

Future<void> _timeZones(SwiftHost host, _Check check) async {
  String visible([String prefix = 'zone ']) => host.scene.nodes.values.map((node) => node.text?.string ?? '').firstWhere(
        (line) => line.startsWith(prefix), orElse: () => '',
      );

  Future<void> sample(String name, String? expected, [String? offsets]) async {
    final until = Stopwatch()..start();
    String line;
    do {
      await gate.frame();
      line = visible();
      if (line.startsWith(expected == null ? 'zone ' : 'zone $expected ')) break;
    } while (until.elapsed < const Duration(seconds: 4));
    final matches = expected == null || line.startsWith('zone $expected ');
    check(name, matches && line.contains(' OK ') && (offsets == null || line.contains(offsets)), line);
  }

  final expected = Platform.environment['GATE_EXPECTED_ZONE'];
  await sample('startup', expected);
  if (Platform.isWindows) {
    if (expected == 'America/Edmonton') {
      final winter = visible('2027-01-15 ');
      check('winter', winter == '2027-01-15 12:00 UTC = 06:00 -0600', winter);
    }
    DateTime? reading(String text) => DateTime.tryParse(text.replaceFirst('Local ', ''));
    final first = visible('Local ');
    final limit = Stopwatch()..start();
    while (visible('Local ') == first && limit.elapsed < const Duration(seconds: 5)) {
      await gate.frame();
    }
    final second = visible('Local ');
    final before = reading(first);
    final after = reading(second);
    check('clock', before != null && after != null && after.isAfter(before) &&
        after.difference(DateTime.now()).abs() < const Duration(seconds: 3), '$first -> $second');
  }
  if (!Platform.isAndroid) return;
  final initial = visible();
  if (initial.isEmpty) return;
  final original = initial.split(' ')[1];
  try {
    for (final entry in const {
      'Edmonton': '-0700 -0600 -0600 -0600',
      'Winnipeg': '-0600 -0500 -0500 -0500',
      'Vancouver': '-0800 -0700 -0700 -0700',
    }.entries) {
      final id = 'America/${entry.key}';
      await gate.zone(id);
      await sample(entry.key, id, entry.value);
    }
  } finally {
    await gate.zone(null);
  }
  await sample('restore', original);
}

Rect _bounds(SceneNode node) => MatrixUtils.transformRect(node.toScene, Offset.zero & node.frame.size);

Future<void> _tap(SceneNode node) async {
  final view = WidgetsBinding.instance.platformDispatcher.views.single;
  final center = _bounds(node).center * view.devicePixelRatio;
  await gate.script([{'do': 'touch', 'x': center.dx, 'y': center.dy}]);
  await gate.frame();
  await gate.frame();
}

bool _matches(Rect a, Rect b, {double within = 1}) =>
    (a.left - b.left).abs() <= within && (a.top - b.top).abs() <= within &&
    (a.right - b.right).abs() <= within && (a.bottom - b.bottom).abs() <= within;

const _platform = MethodChannel('gate0');
const _fieldIDs = ['gate-name', 'gate-code'];
typedef _EditorBounds = ({int id, Rect screen, Rect parent, bool focused, bool secure});

void _visitBounds(RenderView view, void Function(SemanticsNode node, Rect screen, Rect parent) inspect) {
  final root = view.owner?.semanticsOwner?.rootSemanticsNode;
  void visit(SemanticsNode node, Matrix4 previous, Rect parent) {
    final transform = node.transform == null ? previous : previous.multiplied(node.transform!);
    final rect = MatrixUtils.transformRect(transform, node.rect);
    inspect(node, rect, parent);
    node.visitChildren((child) {
      visit(child, transform, rect);
      return true;
    });
  }
  if (root != null) visit(root, Matrix4.identity(), Rect.zero);
}

Future<void> _semanticsIdle(SwiftHost host, _Check check) async {
  final binding = WidgetsBinding.instance;
  final semantics = binding.ensureSemantics();
  final view = binding.renderViews.single;
  SemanticsNode button() {
    final hits = <SemanticsNode>[];
    _visitBounds(view, (node, screen, _) {
      if (node.identifier == 'change-label' && !screen.isEmpty && !node.flagsCollection.isHidden) hits.add(node);
    });
    return hits.single;
  }

  try {
    await gate.frame();
    final owner = view.owner!.semanticsOwner!;
    final target = button();
    final nodes = host.scene.nodes.values;
    final spinner = nodes.singleWhere((n) => n.shape?.stroke != null && n.frame.size == const Size.square(20));
    final arrow = nodes.singleWhere((n) => n.kind == NodeKind.symbol);
    final viewport = Offset.zero & (view.flutterView.physicalSize / view.flutterView.devicePixelRatio);
    bool visible(SceneNode node) => node.visibleOpacity > 0 && viewport.overlaps(_bounds(node));
    check('initial', target.label == 'Change label' && target.getSemanticsData().hasAction(SemanticsAction.tap) &&
        visible(spinner) && visible(arrow), 'label=${target.label} arc=${_bounds(spinner)} arrow=${_bounds(arrow)}');

    // SemanticsOwner notifies listeners after submitting an update to the
    // platform. Count submissions, independently of paints and scene batches.
    var updates = 0, frames = 0, arcs = 0, turns = 0;
    void count() => updates++;
    owner.addListener(count);
    try {
      var arc = spinner.shape!.path.getBounds(), rotation = arrow.toScene.entry(0, 0);
      final clock = Stopwatch()..start();
      while (clock.elapsed < const Duration(seconds: 5)) {
        await gate.frame();
        frames++;
        final next = spinner.shape!.path.getBounds(), angle = arrow.toScene.entry(0, 0);
        if (next != arc) arcs++;
        if (angle != rotation) turns++;
        arc = next;
        rotation = angle;
      }
      check('motion', arcs >= 30 && turns >= 30 && visible(spinner) && visible(arrow),
          'frames=$frames arcChanges=$arcs rotationChanges=$turns');
      check('idle', updates == 0, 'updates=$updates ms=${clock.elapsedMilliseconds}');
      updates = 0;
      owner.performAction(target.id, SemanticsAction.tap);
      // Include subsequent animation frames to catch a repeated submission.
      for (var i = 0; i < 12; i++) {
        await gate.frame();
      }
      final after = button();
      check('label', updates == 1 && after.id == target.id && after.label == 'Updated' && host.scene.reports.isEmpty,
          'updates=$updates label=${after.label} reports=${host.scene.reports}');
    } finally {
      owner.removeListener(count);
    }
  } finally {
    semantics.dispose();
  }
}

Map<String, _EditorBounds> _semanticsBounds(RenderView view) {
  final fields = <String, _EditorBounds>{};
  _visitBounds(view, (node, rect, parent) {
    final data = node.getSemanticsData(), flags = data.flagsCollection;
    if (_fieldIDs.contains(data.identifier) && flags.isTextField && !flags.isHidden) {
      if (fields.containsKey(data.identifier)) throw StateError('duplicate editor ${data.identifier}');
      fields[data.identifier] = (id: node.id, screen: rect, parent: rect.shift(-parent.topLeft),
        focused: flags.isFocused == Tristate.isTrue, secure: flags.isObscured);
    }
  });
  return fields;
}

Rect _readRect(Object? data) {
  final sides = (data as List).cast<num>();
  return Rect.fromLTRB(sides[0].toDouble(), sides[1].toDouble(), sides[2].toDouble(), sides[3].toDouble());
}

Future<void> _maskBounds(SwiftHost host, _Check check) async {
  Future<void> sample(String phase, bool moved) async {
    final plate = host.scene.nodes.values.singleWhere((node) =>
        node.kind == NodeKind.color && node.frame.size == const Size(200, 96));
    final origin = _bounds(plate).topLeft;
    const width = 200, height = 244;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..translate(-origin.dx, -origin.dy);
    final scene = host.scene, previous = scene.profile, stats = SceneProfile();
    scene.profile = stats;
    try {
      scene.paint(canvas);
    } finally {
      scene.profile = previous;
    }
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width, height);
      try {
        final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        int pixel(int x, int y) => data.getUint32(4 * (y * width + x)) >> 8;
        bool near(int rgb, int expected) => const [16, 8, 0].every((shift) =>
            (((rgb >> shift) & 255) - ((expected >> shift) & 255)).abs() <= 6);
        final red = moved ? 142 : 58, blue = moved ? 56 : 144;
        final solid = pixel(red - 16, 24), half = pixel(red + 16, 24);
        check('$phase-alpha', near(solid, 0xff0000) && near(half, 0x800000), [solid, half]);
        final clear = [pixel(red - 40, 24), pixel(red + 40, 24), pixel(200 - red, 24)];
        check('$phase-clip', clear.every((p) => near(p, 0)), clear);
        final offset = [pixel(blue, 72), pixel(200 - blue, 72), pixel(100, 72), pixel(blue, 84)];
        check('$phase-offset', near(offset.first, 0x0000ff) && offset.skip(1).every((p) => near(p, 0)), offset);

        var circles = 0;
        for (var row = 0; row < 4; row++) {
          for (var column = 0; column < 8; column++) {
            final x = 16 + 24 * column, y = 124 + 20 * row;
            final expected = (row + column).isEven == moved ? 128 : 255;
            if (near(pixel(x, y), expected << 8) && near(pixel(x - 8, y), 0)) circles++;
          }
        }
        check('$phase-grid', circles == 32, '$circles/32');
        final edge = moved ? 108 : 128;
        final fade = [for (final x in [edge - 12, edge + 16, edge + 48, edge + 68]) pixel(x, 228)];
        check('$phase-fade', near(fade[0], 0xffffff) && near(fade[1], 0xbfbfbf) &&
            near(fade[2], 0x404040) && near(fade[3], 0), fade);

        // Count source coverage on this recording, independent of GPU allocation.
        final ratio = scene.pixelRatio;
        final full = scene.nodes.values.where((node) => node.isMaskSource).fold<int>(0, (sum, node) =>
            sum + (node.frame.width * ratio).round() * (node.frame.height * ratio).round());
        final minimumSaving = ((edge - 2) * 32 * ratio * ratio).floor();
        check('$phase-coverage', stats.maskPixels > 0 && full - stats.maskPixels >= minimumSaving,
            '${stats.maskPixels}/$full source pixels');
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  await sample('initial', false);
  await _tap(gate.button('Move masks'));
  await gate.frame();
  await sample('moved', true);
}

Future<void> _menuNavigation(SwiftHost host, _Check check) async {
  Future<void> tap(String title) async {
    await _tap(gate.button(title));
    // Allow the 350 ms stack transition and presentation removal to settle.
    await wait(450);
    await gate.frame();
  }

  bool atRoot() => !gate.shows('Page 1') && !gate.shows('Page 2') && !gate.shows('Page 3');
  String snapshot() {
    final visible = ['Advance', 'Page 1', 'Page 2', 'Page 3', 'Close callout'].where((s) => gate.shows(s));
    return 'visible=${visible.toList()}';
  }

  await tap('Tools');
  check('open', gate.shows('Advance'), snapshot());
  // Aim at the link behind the presentation. Only the backdrop should handle it.
  await tap('Next');
  check('menu-outside', !gate.shows('Advance') && atRoot(), snapshot());
  await tap('Next');
  check('link', gate.shows('Page 1'), snapshot());
  await tap('Return');
  await tap('Tools');
  await tap('Advance');
  check('push', gate.shows('Page 2') && !gate.shows('Advance'), snapshot());
  await tap('Return');
  check('pop', atRoot() && !gate.shows('Advance'), snapshot());

  await tap('Callout');
  check('popover', gate.shows('Close callout'), snapshot());
  await tap('Next');
  check('popover-outside', !gate.shows('Close callout') && atRoot(), snapshot());
  await tap('Callout');
  final before = _bounds(gate.button('Change page'));
  await tap('Change page');
  final after = gate.shows('Change page') ? _bounds(gate.button('Change page')) : Rect.zero;
  check('anchor', gate.shows('Page 3') && !before.isEmpty && _matches(before, after), 'before=$before after=$after');
  await tap('Close callout');
  check('close', gate.shows('Page 3') && !gate.shows('Close callout'), snapshot());
}

// Resolve the current semantics node for every tap. A rebuilt title can
// have a different node number while retaining its public identifier.
Future<void> _outline(SwiftHost host, _Check check) async {
  final ratio = WidgetsBinding.instance.platformDispatcher.views.single.devicePixelRatio;
  await checkOutline(host, check: check, tap: (point, animated) async {
    final position = point * ratio;
    await gate.script([{'do': 'touch', 'x': position.dx, 'y': position.dy}]);
    await gate.frame();
    if (animated) await wait(260);
    await gate.frame();
  });
}

Future<void> _sectionHeader(SwiftHost host, _Check check) async {
  final binding = WidgetsBinding.instance;
  final semantics = binding.ensureSemantics();
  final view = binding.renderViews.single;
  ({SemanticsNode node, Rect screen}) find(String identifier) {
    final hits = <({SemanticsNode node, Rect screen})>[];
    _visitBounds(view, (node, screen, _) {
      final data = node.getSemanticsData();
      if (data.identifier == identifier && !data.flagsCollection.isHidden) hits.add((node: node, screen: screen));
    });
    if (hits.length != 1) throw StateError('$identifier matched ${hits.length} nodes');
    return hits.single;
  }

  bool heading(String id, String title) {
    final hit = find(id);
    final data = hit.node.getSemanticsData(), flags = data.flagsCollection;
    return hit.node.label == title && flags.isHeader && flags.isButton && data.hasAction(SemanticsAction.tap) &&
        hit.screen.height / view.flutterView.devicePixelRatio >= 44 - .01;
  }

  Future<void> tap(String identifier, String expected) async {
    final hit = find(identifier), center = hit.screen.center;
    if (hit.screen.isEmpty) throw StateError('No bounds for $identifier');
    await gate.script([{'do': 'touch', 'x': center.dx, 'y': center.dy}]);
    for (var frame = 0; frame < 60; frame++) {
      await gate.frame();
      if (gate.shows(expected)) {
        await gate.frame();
        return;
      }
    }
    throw StateError('No "$expected" after touching $identifier');
  }

  try {
    await gate.frame();
    check('open', heading('done-header', 'Done 2') && gate.shows('Open'), find('done-header').screen);
    await tap('done-header', 'Closed');
    check('closed', heading('done-header', 'Done 2') && gate.shows('Closed'), find('done-header').screen);
    await tap('done-header', 'Open');
    check('reopened', heading('done-header', 'Done 2') && gate.shows('Open'), find('done-header').screen);

    final add = find('add-action').node;
    check('separate', heading('waiting-header', 'Waiting') && add.label == 'Add' &&
        add.getSemanticsData().hasAction(SemanticsAction.tap), find('add-action').screen);
    await tap('add-action', 'Done 3');
    check('rebuilt', heading('done-header', 'Done 3') && gate.shows('Visible') && gate.shows('Open'),
        find('done-header').screen);
    await tap('done-header', 'Closed');
    check('rebuilt-tap', heading('done-header', 'Done 3') && gate.shows('Closed') && gate.shows('Visible') &&
        host.scene.reports.isEmpty, find('done-header').screen);

    const ids = ['done-header', 'waiting-header', 'add-action'];
    final expected = {for (final id in ids) find(id).node.id: id};
    final native = await _platform.invokeMapMethod<String, dynamic>('accessibilityNodes', expected.keys.toList());
    if (native != null) {
      final nodes = (native['nodes'] as List).cast<Map>();
      check('android', nodes.length == ids.length && nodes.every((n) =>
          expected[n['id']] == n['identifier'] && n['click'] == true && n['visible'] == true), nodes);
    } else {
      gate.log('GATE section-header info Enable an Android accessibility service to check native nodes.');
    }
  } finally {
    semantics.dispose();
  }
}

Future<void> _rowActions(SwiftHost host, _Check check) async {
  final binding = WidgetsBinding.instance;
  final semantics = binding.ensureSemantics();
  final view = binding.renderViews.single;

  List<SemanticsNode> read() {
    final found = <SemanticsNode>[];
    bool visit(SemanticsNode node) {
      if (node.getSemanticsData().flagsCollection.isHidden) return true;
      if (node.label.isNotEmpty) found.add(node);
      node.visitChildren(visit);
      return true;
    }
    visit(view.owner!.semanticsOwner!.rootSemanticsNode!);
    return found;
  }

  Future<bool> perform(String label, SemanticsAction action, String expected) async {
    final node = read().where((n) => n.label == label).singleOrNull;
    if (node == null || !node.getSemanticsData().hasAction(action)) return false;
    node.owner!.performAction(node.id, action);
    for (var i = 0; i < 60; i++) {
      await gate.frame();
      if (read().any((n) => n.label == expected)) return true;
    }
    return false;
  }

  try {
    await gate.frame();
    final initial = read();
    final names = initial.map((node) => node.label).toList();
    const expected = ['Finish Oak', 'Oak', 'Pin Oak'];
    final row = [for (final label in expected) ...initial.where((n) => n.label == label)];
    final stops = row.length == 3 && row.every((node) {
      final data = node.getSemanticsData();
      return !node.rect.isEmpty && data.flagsCollection.isButton == (node.label != 'Oak') &&
          data.hasAction(SemanticsAction.tap) && data.hasAction(SemanticsAction.longPress);
    });
    check('targets', stops && row[0].rect.right <= row[1].rect.left && row[1].rect.right <= row[2].rect.left, names);
    check('button-label', names.where((name) => name.contains('Collection')).singleOrNull == 'Collection', names);
    check('symbols', ['Stack Of Rectangles', 'Go Down'].every((label) =>
        initial.where((n) => n.label == label && n.getSemanticsData().flagsCollection.isImage).length == 1), names);
    if (row.length != 3) return;

    final native = await _platform.invokeMapMethod<String, dynamic>('accessibilityNodes', [for (final node in row) node.id]);
    if (native != null) {
      final actual = (native['nodes'] as List).cast<Map>();
      check('android', actual.length == 3 && actual.indexed.every((entry) {
        final (i, node) = entry;
        return node['id'] == row[i].id && node['label'] == expected[i] && node['visible'] == true &&
            node['click'] == true && node['longClick'] == true && !_readRect(node['screen']).isEmpty;
      }), actual);
    } else {
      gate.log('GATE row-actions info Enable an Android accessibility service to check native nodes.');
    }
    check('first', await perform('Finish Oak', SemanticsAction.tap, 'Reopen Oak'), 'Finish Oak');
    check('last', await perform('Pin Oak', SemanticsAction.tap, 'Unpin Oak'), 'Pin Oak');
    check('title', await perform('Oak', SemanticsAction.tap, 'Oak details'), 'Oak');
    check('context-menu', await perform('Oak details', SemanticsAction.longPress, 'Inspect'), 'Inspect');
    check('selection', await perform('Inspect', SemanticsAction.tap, 'Inspected'), 'Inspected');
  } finally {
    semantics.dispose();
  }
}

Future<void> _fields(SwiftHost host, _Check check) async {
  final binding = WidgetsBinding.instance;
  final semantics = binding.ensureSemantics();
  final view = binding.renderViews.single;
  final ratio = view.flutterView.devicePixelRatio;
  final scale = Matrix4.diagonal3Values(ratio, ratio, 1);
  final nodes = {for (final field in host.scene.fields)
    if (_fieldIDs.contains(field.accessibility?.identifier)) field.accessibility!.identifier!: field};
  final names = {'gate-name': 'Name', 'gate-code': 'Code'};
  Map<String, _EditorBounds>? first;
  var sawAndroidProvider = false;

  Future<Map<String, _EditorBounds>> read(String step, {String? focused}) async {
    await gate.frame();
    final current = _semanticsBounds(view);
    final matches = _fieldIDs.every((id) {
      final field = current[id], painted = nodes[id];
      if (field == null || painted == null) return false;
      final expected = MatrixUtils.transformRect(scale, _bounds(painted));
      return !field.screen.isEmpty && !field.parent.isEmpty && field.screen.topLeft != Offset.zero &&
          field.parent.topLeft != Offset.zero && _matches(field.screen, expected) &&
          field.focused == (id == focused) && field.secure == (id == 'gate-code') &&
          (first == null || field.id == first[id]?.id);
    });
    check('$step-projected', matches, current.entries.map((entry) =>
      '${names[entry.key]} screen=${entry.value.screen} parent=${entry.value.parent} focused=${entry.value.focused}').join(' '));

    if (current.length == _fieldIDs.length) {
      final native = await _platform.invokeMapMethod<String, dynamic>('accessibilityNodes', [for (final id in _fieldIDs) current[id]!.id]);
      if (native != null) {
        sawAndroidProvider = true;
        final origin = (native['origin'] as List).cast<num>();
        final offset = Offset(origin[0].toDouble(), origin[1].toDouble());
        final actual = (native['nodes'] as List).cast<Map>();
        final ok = actual.length == 2 && actual.every((node) {
          final match = current.values.where((field) => field.id == node['id']).singleOrNull;
          return match != null && node['visible'] == true && node['focused'] == match.focused && node['secure'] == match.secure &&
              _matches(_readRect(node['screen']), match.screen.shift(offset)) && _matches(_readRect(node['parent']), match.parent) &&
              !_readRect(node['screen']).isEmpty && _readRect(node['parent']).topLeft != Offset.zero;
        });
        check('$step-android', ok, actual);
      } else if (sawAndroidProvider) {
        check('$step-android', false, 'Android accessibility node provider became unavailable');
      }
    }
    return current;
  }

  try {
    final initial = await read('initial');
    first = initial;
    await _tap(nodes['gate-name']!);
    await read('name-focused', focused: 'gate-name');
    await _tap(gate.button('Layout'));
    final focused = _fieldIDs.where((id) => nodes[id]!.id == host.focusedNode).singleOrNull;
    final changed = await read('reflowed', focused: focused);
    check('moved-and-resized', _fieldIDs.every((id) {
      final before = initial[id]?.screen, after = changed[id]?.screen;
      return before != null && after != null && after.left > before.left && after.top > before.top && after.width < before.width;
    }), 'both editors move down and right and become narrower');
    await _tap(nodes['gate-code']!);
    await read('code-focused', focused: 'gate-code');
    if (!sawAndroidProvider) {
      gate.log('GATE field-bounds info Android provider not run. Enable an Android accessibility service for native node checks.');
    }
  } finally {
    semantics.dispose();
    FocusManager.instance.primaryFocus?.unfocus();
    await _platform.invokeMethod<void>('fieldKeyboard');
  }
}

Future<void> _largeTitle(SwiftHost host, _Check check) async {
  (SceneNode, Rect) card() {
    final maple = gate.textNode('Maple');
    for (var ancestor = maple.parent; ancestor != null; ancestor = ancestor.parent) {
      if (ancestor.kind == NodeKind.clip) return (maple, _bounds(ancestor));
    }
    throw StateError('Maple has no inset card clip');
  }

  final title = host.scene.nodes.values.where((node) => node.text?.string == 'Library' && node.visibleOpacity > 0)
      .map(_bounds).reduce((a, b) => a.height >= b.height ? a : b);
  final (maple, before) = card();
  final gap = before.top - title.bottom;
  check('empty-header', !gate.shows('Trees') && title.height >= 28 && gap >= -1 && gap <= 9,
    'title=$title card=$before gap=$gap');

  await _tap(gate.button('Header'));
  final (sameMaple, after) = card();
  final heading = _bounds(gate.textNode('Trees'));
  check('visible-header', heading.top >= title.bottom - 1 && heading.bottom <= after.top + 1 &&
    after.top - before.top >= 25 && sameMaple.id == maple.id, 'header=$heading card=$after');

  await _tap(gate.button('Header'));
  final (restoredMaple, restored) = card();
  check('empty-again', !gate.shows('Trees') && restoredMaple.id == maple.id && _matches(restored, before), 'card=$restored');
  await _tap(gate.button('Header'));
}

Future<void> _lazyRows(SwiftHost host, _Check check) async {
  const names = ['A', 'B', 'C'];
  final scroll = host.scene.scrolls.single;
  String identifier(int row, String name) => 'row-$row-${name.toLowerCase()}';
  Iterable<SceneNode> counters() => host.scene.nodes.values.where((node) =>
    node.kind == NodeKind.button && node.accessibility?.identifier?.startsWith('row-') == true);
  bool visible(SceneNode node) => _bounds(scroll).contains(_bounds(node).center) && node.isTouchable;

  // The list adds vertical row insets, while the stack has no spacing.
  double topOf(String name) => _bounds(counters().singleWhere((node) =>
    node.accessibility!.identifier == identifier(0, name))).top;
  final rowHeight = topOf('B') - topOf('A');
  if (rowHeight <= 0) throw StateError('Nonpositive row height: $rowHeight');

  Future<void> jump(double offset) async {
    scroll.jumpVertically!(offset);
    await gate.frame();
    await gate.frame();
  }

  Future<SceneNode> counter(int row, String name, int position) async {
    SceneNode? find() => counters().where((node) => node.accessibility!.identifier == identifier(row, name)).singleOrNull;
    var node = find();
    if (node == null || !visible(node)) {
      await jump((position * names.length + names.indexOf(name)) * rowHeight);
      node = find();
    }
    if (node == null || !visible(node)) throw StateError('${identifier(row, name)} is outside the viewport');
    return node;
  }

  String? label(SceneNode node) {
    if (node.text != null) return node.text!.string;
    for (final child in node.children) {
      final text = label(child);
      if (text != null) return text;
    }
    return null;
  }

  Future<List<String?>> counts(int row, int position) async {
    return [for (final name in names) label(await counter(row, name, position))];
  }

  List<String> visibleRows() {
    final nodes = counters().where(visible).toList()
      ..sort((a, b) => _bounds(a).top.compareTo(_bounds(b).top));
    return [for (final node in nodes) node.accessibility!.identifier!];
  }

  Future<void> edit(String name) async {
    await _tap(gate.button(name));
    // The Swift edit animates for 250 ms. Read the settled frames.
    await wait(320);
    await jump(0);
  }

  const retained = ['A1 1', 'B1 2', 'C1 1'];
  const fresh = ['A2000 0', 'B2000 0', 'C2000 0'];
  var peakRows = 0;
  void sampleMountedRows() {
    peakRows = math.max(peakRows, counters().length);
  }
  Future<void> rows(String step, List<int> expected) async {
    final order = [for (final row in expected) for (final name in names) identifier(row, name)];
    final actual = <String>[];
    while (actual.length < order.length) {
      final visible = visibleRows();
      if (visible.isEmpty) break;
      actual.addAll(visible.take(order.length - actual.length));
      sampleMountedRows();
      if (actual.length < order.length) await jump(actual.length * rowHeight);
    }
    final values = await counts(1, expected.indexOf(1));
    final freshValues = expected.contains(2000) ? await counts(2000, expected.indexOf(2000)) : null;
    check(step, listEquals(actual, order) && listEquals(values, retained) && (freshValues == null || listEquals(freshValues, fresh)),
      'rows=$actual row1=$values${freshValues == null ? '' : ' inserted=$freshValues'}');
    await jump(0);
  }

  for (final button in ['A', 'B', 'B', 'C']) {
    await _tap(await counter(1, button, 1));
  }
  await jump(0);
  await rows('styled-buttons', [0, 1, 2]);
  await edit('Insert');
  await rows('insert', [2000, 0, 1]);
  await edit('Move');
  await rows('move', [1, 2000, 0]);
  await edit('Delete');
  await rows('delete', [1, 0, 2]);
  await _tap(gate.button('Last'));
  final tail = visibleRows();
  sampleMountedRows();
  check('last', tail.any((id) => id.startsWith('row-1999-')) && !tail.any((id) => id.startsWith('row-1-')), 'rows=$tail');
  await _tap(gate.button('First'));
  await rows('return-with-state', [1, 0, 2]);
  check('lazy', peakRows > 0 && peakRows < 150, 'peak mounted counters sampled at both ends=$peakRows of 6000');
}
