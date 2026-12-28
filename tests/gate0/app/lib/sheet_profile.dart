import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:swift_host/swift_host.dart';

import 'gate.dart';

const sheetProfiles = {'sheet': TestScene.sheet, 'sheet-no-date': TestScene.sheetNoDate, 'sheet-plain': TestScene.sheetPlain};

/// Release timings arrive in batches. Match the engine frame number, not
/// the time at which the callback happened to run. Log only after the motion.
Future<void> profileSheet(TestScene scene) async {
  final host = await gate.show(scene);
  final binding = WidgetsBinding.instance;
  final timings = <int, FrameTiming>{};
  void collect(List<FrameTiming> batch) {
    for (final frame in batch) {
      timings[frame.frameNumber] = frame;
    }
  }

  binding.addTimingsCallback(collect);
  try {
    await wait(1200);
    for (var run = 1; run <= 3; run++) {
      final frames = <({int number, int vsync, int native, int apply, int text, int count, double? y})>[];
      final measurements = measureTimes = <(int, int)>[];
      var calls = host.callTime.elapsedMicroseconds, applied = host.applyTime.elapsedMicroseconds;
      var measured = 0;
      gate.onFrame = () {
        final now = host.callTime.elapsedMicroseconds, end = host.applyTime.elapsedMicroseconds;
        final apply = end - applied;
        var text = 0;
        for (var i = measured; i < measurements.length; i++) {
          text += measurements[i].$2 - measurements[i].$1;
        }
        frames.add((
          number: binding.platformDispatcher.frameData.frameNumber,
          vsync: binding.currentSystemFrameTimeStamp.inMicroseconds,
          native: now - calls - apply,
          apply: apply,
          text: text,
          count: measurements.length - measured,
          y: host.scene.singleSheet?.offsetY,
        ));
        calls = now;
        applied = end;
        measured = measurements.length;
      };
      // Use the same primary action each time, without keyboard or adb input latency.
      final button = gate.button('Bake bread');
      binding.scheduleFrameCallback((_) => host.send(HostEvent.primary, button.id));
      await wait(850);
      gate.onFrame = null;
      measureTimes = null;
      await wait(1250);
      final moving = frames.where((f) => (f.y ?? 0) > 0).length;
      var matched = 0;
      for (var i = 0; i < frames.length; i++) {
        final f = frames[i], t = timings[frames[i].number];
        final gap = i == 0 ? 0 : f.vsync - frames[i - 1].vsync;
        if (t != null) matched++;
        gate.log('GATE G0 info sheet ${scene.name} run=$run i=$i frame=${f.number} vsync=${f.vsync} gap=$gap y=${f.y?.toStringAsFixed(2)} '
            'native=${f.native} text=${f.text} n=${f.count} apply=${f.apply} overhead=${t?.vsyncOverhead.inMicroseconds} '
            'build=${t?.buildDuration.inMicroseconds} raster=${t?.rasterDuration.inMicroseconds} span=${t?.totalSpan.inMicroseconds}');
      }
      final open = moving > 1 && host.scene.singleSheet?.offsetY == 0 && host.handleBack();
      await wait(850);
      gate.check('sheet-$run', open && !host.scene.hasSheets && matched == frames.length, 'moving=$moving matched=$matched/${frames.length}');
      if (host.scene.hasSheets) break;
    }
  } finally {
    binding.removeTimingsCallback(collect);
    gate.onFrame = null;
    measureTimes = null;
  }
}
