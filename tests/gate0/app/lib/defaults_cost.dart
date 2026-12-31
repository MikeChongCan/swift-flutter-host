import 'dart:async';

import 'package:flutter/widgets.dart';

String defaultsStatistics(List<int> nanos) {
  final t = nanos.toList()..sort();
  final mid = t.length ~/ 2;
  String ms(num ns) => (ns / 1000000).toStringAsFixed(3);
  final median = (t[(t.length - 1) ~/ 2] + t[mid]) / 2;
  return 'median=${ms(median)} p95=${ms(t[(t.length * 95 + 99) ~/ 100 - 1])} max=${ms(t.last)} ms';
}

int missedVsyncs(List<int> micros, double hz) {
  var missed = 0;
  for (var i = 1; i < micros.length; i++) {
    final periods = ((micros[i] - micros[i - 1]) * hz / 1000000).round();
    if (periods > 1) missed += periods - 1;
  }
  return missed;
}

/// Only Swift setter time goes into the distribution. The interval count
/// also covers scheduling and painting the visible value, including its last change.
Future<void> profileDefaults(int Function(int) measure, void Function(String) log, void Function(int) show) async {
  var passed = 0;
  void report(String name, List<int> nanos, String detail) {
    final bytes = measure(0);
    final ok = bytes > 0 && nanos.every((sample) => sample > 0);
    if (ok) passed++;
    log('GATE defaults-cost $name ${ok ? 'PASS' : 'FAIL'} n=${nanos.length} ${defaultsStatistics(nanos)} bytes=$bytes$detail');
  }

  for (final size in [5, 200]) {
    if (measure(-size) <= 0) {
      log('GATE defaults-cost keys-$size FAIL preparation');
      log('GATE defaults-cost DONE $passed/3');
      return;
    }
    report('keys-$size', List.generate(200, (i) => measure(i + 1)), '');
  }

  final binding = WidgetsBinding.instance;
  final rate = binding.platformDispatcher.views.first.display.refreshRate;
  final hz = rate > 0 ? rate : 60.0;
  final ticks = <int>[], nanos = <int>[];
  final done = Completer<void>();
  void frame(Duration _) {
    ticks.add(binding.currentSystemFrameTimeStamp.inMicroseconds);
    if (nanos.length == 60) {
      done.complete();
      return;
    }
    nanos.add(measure(201 + nanos.length));
    show(nanos.length);
    binding.scheduleFrameCallback(frame);
  }

  binding.scheduleFrameCallback(frame);
  await done.future;
  report('slider', nanos, ' missed=${missedVsyncs(ticks, hz)} hz=${hz.toStringAsFixed(2)} keys=200');
  log('GATE defaults-cost DONE $passed/3');
}
