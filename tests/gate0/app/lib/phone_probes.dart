import 'dart:math' as math;
import 'dart:ui' show Tristate;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:swift_host/swift_host.dart';

import 'gate.dart';

final phoneProbes = <String, Future<void> Function()>{
  'field-bounds': () => _run('field-bounds', TestScene.fieldBounds, _fields),
  'large-title': () => _run('large-title', TestScene.largeTitle, _largeTitle),
  'lazy-rows': () => _run('lazy-rows', TestScene.lazyRows, _lazyRows),
  'lazy-list': () => _run('lazy-list', TestScene.lazyList, _lazyRows),
};

typedef _Check = void Function(String, bool, Object);

Future<void> _run(String name, TestScene scene, Future<void> Function(SwiftHost, _Check) body) async {
  gate.result.value = '';
  var passed = 0, total = 0;
  void check(String step, bool ok, Object details) {
    total++;
    if (ok) passed++;
    gate.log('GATE $name $step ${ok ? 'PASS' : 'FAIL'} $details');
  }

  try {
    await body(await gate.show(scene), check);
  } catch (error) {
    check('run', false, error);
  } finally {
    gate.log('GATE $name DONE $passed/$total');
  }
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

Map<String, _EditorBounds> _semanticsBounds(RenderView view) {
  final root = view.owner?.semanticsOwner?.rootSemanticsNode;
  final fields = <String, _EditorBounds>{};
  void visit(SemanticsNode node, Matrix4 previous, Rect parent) {
    final transform = node.transform == null ? previous : previous.multiplied(node.transform!);
    final rect = MatrixUtils.transformRect(transform, node.rect);
    final data = node.getSemanticsData(), flags = data.flagsCollection;
    if (_fieldIDs.contains(data.identifier) && flags.isTextField && !flags.isHidden) {
      if (fields.containsKey(data.identifier)) throw StateError('duplicate editor ${data.identifier}');
      fields[data.identifier] = (id: node.id, screen: rect, parent: rect.shift(-parent.topLeft),
        focused: flags.isFocused == Tristate.isTrue, secure: flags.isObscured);
    }
    node.visitChildren((child) {
      visit(child, transform, rect);
      return true;
    });
  }
  if (root != null) visit(root, Matrix4.identity(), Rect.zero);
  return fields;
}

Rect _readRect(Object? data) {
  final sides = (data as List).cast<num>();
  return Rect.fromLTRB(sides[0].toDouble(), sides[1].toDouble(), sides[2].toDouble(), sides[3].toDouble());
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
      final native = await _platform.invokeMapMethod<String, dynamic>('fieldAccessibility', [for (final id in _fieldIDs) current[id]!.id]);
      if (native != null) {
        sawAndroidProvider = true;
        final origin = (native['origin'] as List).cast<num>();
        final offset = Offset(origin[0].toDouble(), origin[1].toDouble());
        final actual = (native['fields'] as List).cast<Map>();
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
