import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:swift_host/swift_host.dart';

import 'gate.dart';

/// Runs through the Swift graph, wire batches, Flutter layout and the real touch arena on a phone.
Future<void> checkLongList() async {
  final binding = WidgetsBinding.instance;
  var passed = 0, total = 0, frames = 0, peakRows = 0, peakNodes = 0;
  String? missing;
  var sample = true;
  void check(String name, bool ok, Object value) {
    total++;
    if (ok) passed++;
    gate.log('GATE G3 $name ${ok ? 'PASS' : 'FAIL'} $value');
  }

  Rect bounds(SceneNode node) =>
      MatrixUtils.transformRect(node.toScene, Offset.zero & node.frame.size);

  Future<String?> residentMemory() async {
    final info = await File('/proc/self/status').readAsString();
    return RegExp(
      r'^VmRSS:\s*(\d+)',
      multiLine: true,
    ).firstMatch(info)?.group(1);
  }

  Rect viewport(SceneNode scroll) {
    final view = binding.platformDispatcher.views.first;
    final ratio = view.devicePixelRatio;
    return bounds(scroll).intersect(
      Rect.fromLTRB(
        0,
        view.padding.top / ratio,
        view.physicalSize.width / ratio,
        (view.physicalSize.height - view.padding.bottom) / ratio,
      ),
    );
  }

  Map<int, SceneNode> rows(SwiftHost host) {
    final result = <int, SceneNode>{};
    for (final node in host.scene.nodes.values) {
      final text = node.text?.string;
      if (text == null || !text.startsWith('Row ')) continue;
      final id = int.tryParse(text.substring(4));
      if (id == null) continue;
      var row = node.parent;
      while (row != null && row.gesture == null) {
        row = row.parent;
      }
      if (row != null) result[id] = row;
    }
    return result;
  }

  gate.onFrame = () {
    final host = gate.shown.value;
    final scroll = host?.scene.scrolls.singleOrNull;
    if (!sample || host == null || scroll == null) return;
    final current = rows(host);
    peakRows = math.max(peakRows, current.length);
    peakNodes = math.max(peakNodes, host.scene.nodes.length);
    final clip = viewport(scroll);
    final visible =
        current.values
            .map(bounds)
            .where((rect) => rect.bottom > clip.top && rect.top < clip.bottom)
            .toList()
          ..sort((a, b) => a.top.compareTo(b.top));
    frames++;
    var covered = clip.top;
    for (final row in visible) {
      if (row.top > covered + 1) break;
      covered = math.max(covered, row.bottom);
    }
    if (covered < clip.bottom - 1) {
      missing ??=
          'frame=$frames offset=${scroll.scrollOffset.dy} covered=$covered bottom=${clip.bottom}';
    }
  };

  final watch = Stopwatch()..start();
  var pointer = 0;
  Future<void> drag(Offset from, Offset to, {bool hold = false}) async {
    pointer++;
    binding.handlePointerEvent(
      PointerDownEvent(
        pointer: pointer,
        position: from,
        timeStamp: watch.elapsed,
      ),
    );
    if (hold) await wait(600);
    var previous = from;
    for (var step = 1; step <= 6; step++) {
      final position = Offset.lerp(from, to, step / 6)!;
      binding.handlePointerEvent(
        PointerMoveEvent(
          pointer: pointer,
          position: position,
          delta: position - previous,
          timeStamp: watch.elapsed,
        ),
      );
      previous = position;
      await gate.frame();
    }
    binding.handlePointerEvent(
      PointerUpEvent(pointer: pointer, position: to, timeStamp: watch.elapsed),
    );
    await gate.frame();
  }

  try {
    final host = await gate.show(TestScene.longList);
    final scroll = host.scene.scrolls.single;
    double? drift(int id, double anchor) {
      final node = rows(host)[id];
      if (node == null) return null;
      final row = bounds(node), clip = viewport(scroll);
      return row.top + row.height * anchor - (clip.top + clip.height * anchor);
    }

    Future<void> checkAnchor(String button, int id, double anchor) async {
      gate.press(button);
      await gate.frame();
      final first = drift(id, anchor);
      await gate.frame();
      final next = drift(id, anchor);
      check(
        'scrollTo-${button.toLowerCase()}',
        first != null &&
            next != null &&
            first.abs() <= 1 &&
            (first - next).abs() <= 1,
        'first-error=$first next-error=$next',
      );
    }

    await checkAnchor('End', 9999, 1);
    await checkAnchor('Top', 0, 0);
    gate.press('Anchor');
    await gate.frame();
    final rowTop = bounds(rows(host)[7841]!).top;
    scroll.jumpVertically!(scroll.scrollOffset.dy - 2);
    await gate.frame();
    final movement = bounds(rows(host)[7841]!).top - rowTop;
    check(
      'backward-continuity',
      (movement - 2).abs() <= 1,
      'expected=2 actual=$movement',
    );
    await checkAnchor('Center', 7841, 0.5);

    final clip = viewport(scroll);
    final beforeDrag = scroll.scrollOffset.dy;
    await drag(
      clip.center + const Offset(0, 125),
      clip.center - const Offset(0, 125),
    );
    await wait(850);
    check(
      'touch-scroll',
      scroll.scrollOffset.dy > beforeDrag + 125,
      'before=$beforeDrag after=${scroll.scrollOffset.dy}',
    );

    final memory = <int, String?>{};
    for (var jump = 1; jump <= 160; jump++) {
      scroll.jumpVertically!(jump * 1100);
      await gate.frame();
      if (jump % 40 == 0) memory[jump] = await residentMemory();
    }
    check(
      'frame-coverage',
      frames >= 160 && missing == null,
      'frames=$frames ${missing ?? 'fully covered'}',
    );
    check(
      'live-rows',
      peakRows < 40 && peakNodes < 2500,
      'rows=$peakRows nodes=$peakNodes',
    );
    gate.log('GATE G3 info rss-kb-by-jump=$memory');

    sample = false;
    gate.press('Center');
    await gate.frame();
    final source = bounds(rows(host)[7841]!);
    final view = binding.platformDispatcher.views.first;
    final rightInset = math.max(
      22.0,
      view.systemGestureInsets.right / view.devicePixelRatio + 1,
    );
    await drag(
      Offset(source.right - rightInset, source.center.dy),
      Offset(source.left + 2, source.center.dy),
    );
    check('swipe', gate.shows('Flagged 7841'), 'row=7841');

    final target = bounds(rows(host)[7842]!);
    await drag(
      source.center,
      Offset(source.center.dx, target.center.dy + 4),
      hold: true,
    );
    final order = rows(host).entries.toList()
      ..sort((a, b) => bounds(a.value).top.compareTo(bounds(b.value).top));
    final index = order.indexWhere((row) => row.key == 7841);
    check(
      'reorder',
      gate.shows('Moved 7841 to 7843') &&
          index > 0 &&
          order[index - 1].key == 7842,
      'row=7841 index=$index',
    );
  } catch (error) {
    check('run', false, error);
  } finally {
    gate.onFrame = null;
    final result = 'GATE G3 DONE $passed/$total';
    gate.log(result);
    gate.result.value = result;
  }
}
