import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:swift_host/swift_host.dart';

import 'gate.dart';
import 'verdict.dart';

/// The longest cold start in ms, the first attach and the first frame.
const coldLimitAndroid = 50, coldLimitWindows = 100;

/// Check 2: 100 texts, cold and warm.
Future<void> speed() async {
  final loadBefore = startLoad?.read(), load = startLoad == null ? null : SystemLoad();
  final clock = Stopwatch()..start();
  final host = SwiftHost.attach(gate.native, scene: TestScene.texts.index);
  final attached = clock.elapsedMicroseconds / 1000;
  gate.shown.value = host;
  await gate.frame();
  final cold = host.callTime.elapsedMicroseconds / 1000, loadDuring = load?.read();
  final texts = host.scene.nodes.values.where((node) => node.kind == NodeKind.text), counters = gate.session();
  // A text that could not be measured has no size.
  final sized = texts.where((node) => node.frame.width > 0 && node.frame.height > 0).length;
  gate.check(
    '2a-cold',
    texts.length == 100 && sized == 100 && counters.failedMeasures == 0 && cold <= (Platform.isWindows ? coldLimitWindows : coldLimitAndroid),
    '${cold.toStringAsFixed(1)}ms (attach ${attached.toStringAsFixed(1)}ms) texts=${texts.length} with a size=$sized measures failed=${counters.failedMeasures}',
  );

  if (load != null) gate.log('GATE G0 info 2a load of the PC: from the start of the app to 2a $loadBefore, during 2a $loadDuring');

  if (gate.isTrial) {
    gate.log('GATE G0 info 2b-warm not run: no screen');
    return;
  }
  const warmUp = 120, sample = 600;
  final timings = <FrameTiming>[];
  void collect(List<FrameTiming> some) => timings.addAll(some);
  WidgetsBinding.instance.addTimingsCallback(collect);
  final measuresBefore = gate.session().measures;
  String shown() => host.scene.nodes.values.where((node) => node.kind == NodeKind.text).map((node) => node.text!.string).join('|');
  var unchanged = 0, last = shown();
  for (var index = 0; index < warmUp + sample + 1; index++) {
    WidgetsBinding.instance.scheduleFrameCallback((_) => host.perform(gate.changeText));
    await WidgetsBinding.instance.endOfFrame;
    // Between the frames, so it does not count as their work.
    final now = shown();
    if (now == last) unchanged++;
    last = now;
  }
  // Timings come in groups, about once a second.
  await wait(1500);
  WidgetsBinding.instance.removeTimingsCallback(collect);
  final measured = timings.skip(max(0, timings.length - sample)).toList();
  double ms(Duration time) => time.inMicroseconds / 1000;
  // Work may take 16.67 ms; a gap between two frames is judged by the screen's own rate.
  const budget = 1000 / 60;
  final rate = WidgetsBinding.instance.platformDispatcher.views.first.display.refreshRate, interval = 1000 / (rate > 0 ? rate : 60);
  var late = 0, missed = 0, overBuild = 0, overRaster = 0;
  var maxGap = 0.0;
  for (var index = 0; index < measured.length; index++) {
    final frame = measured[index];
    final gap = index == 0 ? interval : (frame.timestampInMicroseconds(FramePhase.vsyncStart) - measured[index - 1].timestampInMicroseconds(FramePhase.vsyncStart)) / 1000;
    maxGap = max(maxGap, gap);
    final slowBuild = ms(frame.vsyncOverhead) + ms(frame.buildDuration) > budget, slowRaster = ms(frame.rasterDuration) > budget;
    if (slowBuild) overBuild++;
    if (slowRaster) overRaster++;
    if (gap > 1.5 * interval) missed++;
    if (slowBuild || slowRaster || gap > 1.5 * interval) late++;
  }
  String p(double part, Duration Function(FrameTiming) value) {
    final sorted = measured.map(value).toList()..sort();
    return ms(sorted[min(sorted.length - 1, (sorted.length * part).floor())]).toStringAsFixed(1);
  }

  if (measured.length < sample) {
    gate.check('2b-warm', false, 'only ${measured.length} frames');
    return;
  }
  gate.check(
    '2b-warm',
    late == 0 && unchanged == 0 && double.parse(p(0.95, (f) => f.buildDuration)) <= 8,
    'frames without a change=$unchanged late=$late missed=$missed of $sample at ${rate.toStringAsFixed(0)}Hz build p50=${p(0.5, (f) => f.buildDuration)} p95=${p(0.95, (f) => f.buildDuration)} max=${p(1, (f) => f.buildDuration)} '
        'raster p95=${p(0.95, (f) => f.rasterDuration)} max=${p(1, (f) => f.rasterDuration)} total p95=${p(0.95, (f) => f.totalSpan)} measures=${gate.session().measures - measuresBefore} '
        'over budget build+vsync=$overBuild raster=$overRaster max vsync overhead=${p(1, (f) => f.vsyncOverhead)}ms gap=${maxGap.toStringAsFixed(1)}ms',
  );
}

/// Check 5: 500 levels.
Future<void> deep() async {
  final clock = Stopwatch()..start();
  await gate.show(TestScene.deep);
  final first = clock.elapsedMilliseconds;
  var levels = 0;
  for (SceneNode? node = gate.shows('bottom 0') ? gate.textNode('bottom 0') : null; node != null; node = node.parent) {
    levels++;
  }
  gate.press('deeper');
  await gate.frame();
  gate.check('5-deep', gate.shows('bottom 1') && levels > 500, 'first=${first}ms nodes above the text=$levels');
}

/// Check 3, Windows: a session exists before dispatch needs one. Early, because dispatch opens it itself sooner or later.
Future<void> waitChain() async {
  await gate.show(TestScene.life);
  await wait(1000);
  final time = await Gate.waitChainTime();
  gate.check('3h-no-first-wait-chain', time < 50, '${time.toStringAsFixed(1)}ms');
}

/// Only with GATE_ONLY=prepared, before the first use of `gate`: the first wait chain session is opened 2 s late, and the first attach must
/// wait for it. When it returns, the first wait chain session has been opened. Windows loses a session, or crashes when it is closed, if two
/// threads open their first one at the same time.
Future<void> prepared() async {
  final isLate = await Gate.delayPreparation(), clock = Stopwatch()..start();
  final library = DynamicLibrary.open('gate0.dll')..lookupFunction<Void Function(), void Function()>('gate0_setup')();
  SwiftHost.attach(NativeLibrary(library), scene: TestScene.life.index).close();
  final attached = clock.elapsedMicroseconds / 1000, time = await Gate.waitChainTime();
  gate.check(
    '3i-wait-chain-before-attach',
    isLate && attached > 1500 && time < 50,
    '${time.toStringAsFixed(1)}ms (attach ${attached.toStringAsFixed(1)}ms, preparation 2000ms late=$isLate)',
  );
}

/// Check 3: idle CPU, then all sources while the app is visible and idle.
Future<void> idleAndSources() async {
  await gate.show(TestScene.life);
  await wait(1000);
  final before = gate.frames, cpu = await gate.cpuTime();
  await wait(20000);
  final percent = (await gate.cpuTime() - cpu) / 20 * 100;
  gate.check('3a-idle-cpu', percent < 1 && gate.frames == before, '${percent.toStringAsFixed(2)}% frames=${gate.frames - before}');
  final frames = gate.frames;
  gate.startSources(100, 0.2);
  await wait(21000);
  final (isPassed, text) = gate.readSources(100);
  gate.check('3b-sources-idle', isPassed && gate.frames == frames, '$text frames=${gate.frames - frames}');
}

/// Check 3: timers while calls come less than 10 ms apart.
Future<void> steadyInput() async {
  gate.startSources(40, 0.1);
  final clock = Stopwatch()..start();
  // The longest time in which no two calls were 10 ms apart: a timer that waits for a pause must fail in it.
  var calls = 0, longest = 0, last = 0, steadySince = 0, steady = 0;
  while (clock.elapsedMilliseconds < 5000) {
    gate.host.perform(gate.nothing);
    calls++;
    final now = clock.elapsedMicroseconds;
    if (calls > 1) longest = max(longest, now - last);
    if (now - last >= 10000) steadySince = now;
    steady = max(steady, now - steadySince);
    last = now;
    await wait(4);
  }
  final (isPassed, text) = gate.readSources(40);
  gate.check('3c-steady-input', isPassed && steady >= 1000000, '$text calls=$calls longest gap=${(longest / 1000).toStringAsFixed(1)}ms longest steady time=${steady ~/ 1000}ms');
}

/// Check 3: the last tap starts a timer, then nothing happens.
Future<void> tapTimer() async {
  await gate.show(TestScene.life);
  await wait(1000);
  gate.press('tap timer');
  await wait(1500);
  final late = gate.report()['tapTimer'] as num?;
  gate.check('3d-last-tap-timer', late != null && late >= -0.02 && late <= 0.25, late == null ? 'never' : '${(late * 1000).toStringAsFixed(1)}ms late');
}

/// Check 3: the same sources behind another activity; the scene phase saves and changes what is visible.
Future<void> hidden() async {
  if (Platform.isWindows) {
    // The scene starts as the active one, as on a phone.
    await gate.platform('focus');
    for (var i = 0; i < 100 && WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed; i++) {
      await wait(50);
    }
  }
  gate.log('GATE G0 info 3f starts from ${WidgetsBinding.instance.lifecycleState?.name}');
  await gate.show(TestScene.life);
  final states = <AppLifecycleState>[], resumed = Completer<void>();
  final restore = Stopwatch();
  Duration? firstFrame;
  final listener = AppLifecycleListener(
    onShow: Platform.isWindows ? restore.start : null,
    onStateChange: (state) {
      states.add(state);
      if (state == AppLifecycleState.resumed && states.length > 1 && !resumed.isCompleted) resumed.complete();
    },
  );
  gate.startSources(100, 0.2);
  await gate.cover(const Duration(seconds: 23));
  await wait(2000);
  final wasHidden = states.contains(Platform.isWindows ? AppLifecycleState.hidden : AppLifecycleState.paused);
  final saved = gate.report()['savedPhase'];
  final isChanged = gate.host.scene.nodes.values.any((node) => node.text?.string.contains('background') ?? false);
  final frames = gate.frames;
  await wait(19000);
  final (isPassed, text) = gate.readSources(100);
  gate.check('3e-sources-hidden', isPassed && wasHidden && gate.frames == frames, '$text frames=${gate.frames - frames} states=${states.map((s) => s.name).join(',')}');
  String? first;
  String? seen() => gate.host.scene.nodes.values.map((node) => node.text?.string).firstWhere((text) => text?.startsWith('seen') ?? false, orElse: () => null);
  gate.onFrame = () {
    if (Platform.isWindows) {
      gate.onFrame = null;
      if (restore.isRunning) firstFrame = restore.elapsed;
    }
    // Android records the first phase label, even if a frame precedes it.
    first ??= seen();
  };
  try {
    await resumed.future.timeout(const Duration(seconds: 10));
    // The host must ask for this frame itself. Without a screen there is none.
    await wait(200);
  } finally {
    gate.onFrame = null;
    listener.dispose();
  }
  if (gate.isTrial) {
    gate.log('GATE G0 info 3f-phase not run: no screen');
    return;
  }
  // The order of iOS: a scene passes the inactive state on its way out and on its way back, and the app sees each step once.
  // The first frame on the way back is never the one of the background.
  const back = 'seen inactive,background,inactive', all = '$back,active';
  final last = seen();
  gate.check(
    '3f-phase',
    saved == 'background' && isChanged && (first == back || first == all) && last == all &&
        firstFrameOnTime(firstFrame, afterShow: Platform.isWindows),
    'saved=$saved applied while hidden=$isChanged first frame="$first" at the end="$last"'
        '${Platform.isWindows ? ' restore to first frame=${firstFrame?.inMilliseconds}ms' : ''}',
  );
}

enum AnimationStart { idle, minimized, hidden }

/// Check 3: an animation after 20 idle seconds, or one requested while the window is out of view.
Future<void> animationAfterIdle({AnimationStart start = AnimationStart.idle}) async {
  final name = switch (start) {
    AnimationStart.idle => '3g-animation-after-idle',
    AnimationStart.minimized => '3j-animation-on-restore',
    AnimationStart.hidden => '3k-animation-on-show',
  };
  if (gate.isTrial) {
    gate.log('GATE G0 info $name not run: no screen');
    return;
  }
  await gate.show(TestScene.life);
  if (start != AnimationStart.idle) {
    // Longer than the animation timeout. No request for a frame can work while hidden.
    await gate.cover(const Duration(seconds: 5), hideWindow: start == AnimationStart.hidden);
    await wait(500);
  } else {
    await wait(20000);
  }
  final hidden = start != AnimationStart.idle;
  if (hidden && WidgetsBinding.instance.lifecycleState != AppLifecycleState.hidden) {
    gate.check(name, false, 'expected hidden, got ${WidgetsBinding.instance.lifecycleState}');
    return;
  }
  final widths = <double>[], clock = Stopwatch(), wall = Stopwatch();
  final bar = gate.host.scene.nodes.values.firstWhere((node) => node.kind == NodeKind.color);
  final shown = Completer<void>();
  final listener = hidden ? AppLifecycleListener(onShow: () {
    clock.start();
    if (!shown.isCompleted) shown.complete();
  }) : null;
  Duration? firstFrame;
  var previous = 0, longest = 0, hiddenFrames = 0;
  gate.onFrame = () {
    if (hidden && !clock.isRunning) hiddenFrames++;
    final now = clock.elapsedMilliseconds;
    firstFrame ??= clock.elapsed;
    longest = max(longest, now - previous);
    previous = now;
    widths.add(bar.frame.width);
  };
  try {
    wall.start();
    gate.press('animate');
    if (hidden) {
      // Only an actual hidden → visible notification starts the visible budget.
      await shown.future.timeout(const Duration(seconds: 10));
    } else {
      clock.start();
    }
    while (widths.isEmpty || widths.last < 200) {
      if (clock.elapsedMilliseconds > 3000) break;
      // The frames must come from the host's own requests.
      await wait(1);
    }
  } finally {
    clock.stop();
    wall.stop();
    gate.onFrame = null;
    listener?.dispose();
  }
  var isSmooth = widths.length > 30, largestStep = 0.0;
  for (var index = 1; index < widths.length; index++) {
    largestStep = max(largestStep, (widths[index] - widths[index - 1]).abs());
    if (widths[index] < widths[index - 1] || widths[index] - widths[index - 1] > 10) isSmooth = false;
  }
  gate.check(
    name,
    isSmooth && widths.first < 110 && widths.last == 200 && hiddenFrames == 0 &&
        firstFrameOnTime(firstFrame, afterShow: hidden),
    'first=${widths.firstOrNull} last=${widths.lastOrNull} frames=${widths.length} in ${clock.elapsedMilliseconds}ms '
        'first frame=${firstFrame?.inMilliseconds}ms longest gap=${longest}ms largest step=${largestStep.toStringAsFixed(1)} '
        'hidden=$hidden hidden frames=$hiddenFrames wall=${wall.elapsedMilliseconds}ms',
  );
}

/// Check 4: 20 times close and attach, with work in flight.
Future<void> closes() async {
  for (var index = 0; index < 20; index++) {
    await gate.show(TestScene.life);
    gate.startSources(10, 0.02);
    gate.host.perform(gate.disturb);
    await wait(index);
    gate.log('GATE G0 info close $index session=${gate.host.session} pump ${gate.pump()} ${gate.report()['sources']}');
  }
  await gate.show(TestScene.life);
  gate.startSources(10, 0.1);
  await wait(1400);
  final (isPassed, text) = gate.waitsLong ? await gate.awaitSources(10) : gate.readSources(10);
  final pump = gate.pump();
  gate.check('4a-closes', isPassed && pump.extra == 0 && pump.failed == 0, '20 times, then $text pump $pump');
}
