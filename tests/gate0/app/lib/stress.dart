part of 'phone_probes.dart';

// Set by the linked Flutter tests. On a phone the rotating pane uses
// host.updateView, so the same tablet proposals work on a smaller screen.
Future<void> Function(Size?)? stressWindowSize;
void Function(String, bool, Object)? stressResult;

Future<void> _stress(String name, TestScene scene, Future<void> Function(SwiftHost, _Check) body) async {
  gate.result.value = '';
  var passed = 0, total = 0;
  void check(String step, bool ok, Object details) {
    total++;
    if (ok) passed++;
    gate.log('GATE $name $step ${ok ? "PASS" : "FAIL"} $details');
    stressResult?.call(step, ok, details);
  }

  final opening = Stopwatch()..start();
  final frame = Stopwatch();
  final micros = <int>[];
  var peak = 0, last = 0;
  final attributeLimit = switch (scene) {
    TestScene.stressLinks => 12000,
    TestScene.stressGrid => 5000,
    TestScene.stressMap || TestScene.stressChat => 4000,
    TestScene.stressSheets || TestScene.stressTabs => 2400,
    TestScene.stressChart || TestScene.stressEditor || TestScene.stressRotation => 600,
    _ => throw ArgumentError.value(scene),
  };
  final previous = gate.onFrame;
  try {
    final host = await gate.show(scene);
    opening.stop();
    final first = gate.stressSample(0);
    peak = first;
    final witnesses = gate.stressSample(1);
    gate.log('GATE $name info mounted ${opening.elapsedMilliseconds}ms attributes=$first');
    host.onFrameStart = () => frame..reset()..start();
    gate.onFrame = () {
      if (!frame.isRunning) return;
      frame.stop();
      micros.add(frame.elapsedMicroseconds);
      last = gate.stressSample(0);
      peak = math.max(peak, last);
    };
    await body(host, check);
    await gate.frame();
    host.onFrameStart = null;
    check('reports', host.scene.reports.isEmpty, host.scene.reports);
    check('attributes', first > 0 && last > 0 && witnesses == 7 && peak <= attributeLimit,
        'first=$first peak=$peak last=$last limit=$attributeLimit witnesses=$witnesses');
    micros.sort();
    if (micros.isEmpty) {
      check('frames', false, 'No completed frame');
    } else {
      final p95 = micros[(micros.length * .95).ceil() - 1];
      check('frames', p95 <= 250000 && micros.last <= 1500000,
          '${micros.length} UI frames us median=${micros[micros.length ~/ 2]} p95=$p95 max=${micros.last}');
    }
    // Keep the populated page available for external GL sampling after the
    // last interaction. No timer in widget tests and no extra synthetic work.
    if (stressResult == null) {
      gate.log('GATE $name info holding 10s');
      await wait(10000);
    }
  } catch (error, stack) {
    check('run', false, '$error ${stack.toString().split("\n").first}');
  } finally {
    gate.onFrame = previous;
    gate.close();
    await gate.frame();
    await gate.frame();
    final attributes = gate.stressSample(0);
    final retained = gate.stressSample(1);
    check('released', attributes == 0 && retained == 0, 'attributes=$attributes retained=$retained (graph=1 storage=2 page=4)');
    if (scene == TestScene.stressLinks) {
      final kept = [for (var key = 3; key <= 7; key++) gate.stressSample(key)];
      check('detached', kept.every((n) => n == 0), 'observers,subscriptions,owners,retired,pages=$kept');
    }
    gate.log('GATE $name DONE $passed/$total');
  }
}
