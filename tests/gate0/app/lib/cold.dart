import 'dart:ui';

import 'package:swift_host/swift_host.dart';

import 'gate.dart';

// Where the time of a cold start goes. Each kind needs its own start of the app: `--es cold <kind>`, or COLD=<kind> on Windows.
// plain: Flutter alone measures the same 100 texts. That is the floor.
// swift: check 2a, in parts.
// font:  Flutter has measured one other text before, as after the first frame of any app; then as `swift`.
// small: a small scene of Swift was shown before; then as `swift`.

/// The texts of the scene (Cell.words in Swift).
String _words(int number) {
  const words = ['amber', 'birch', 'cobalt', 'delta', 'ember', 'fjord', 'grove', 'harbor'];
  return '${words[number % 8]} ${words[number ~/ 8 % 8]} $number';
}

/// As WireText.layout and measureText do it.
void _measure(String text) {
  final builder = ParagraphBuilder(ParagraphStyle(textAlign: TextAlign.left))
    ..pushStyle(TextStyle(color: const Color(0xFF000000), fontSize: 11, fontWeight: FontWeight.w400, fontStyle: FontStyle.normal))
    ..addText(text);
  final paragraph = builder.build()..layout(const ParagraphConstraints(width: double.infinity));
  paragraph
    ..longestLine
    ..height
    ..alphabeticBaseline
    ..getLineMetricsAt(0)
    ..dispose();
}

String _ms(num microseconds) => (microseconds / 1000).toStringAsFixed(2);

/// "first 20.10 second 0.50 the other 98 together 12.00 p50 0.10 max 0.60"
String _describe(List<int> times) {
  if (times.length < 3) return '$times';
  final rest = times.sublist(2)..sort();
  return 'first ${_ms(times[0])} second ${_ms(times[1])} other ${rest.length} together ${_ms(rest.reduce((a, b) => a + b))} '
      'p50 ${_ms(rest[rest.length ~/ 2])} max ${_ms(rest.last)}';
}

List<int> _plain(Iterable<int> numbers) {
  final clock = Stopwatch()..start(), times = <int>[];
  for (final number in numbers) {
    final start = clock.elapsedMicroseconds;
    _measure(_words(number));
    times.add(clock.elapsedMicroseconds - start);
  }
  return times;
}

/// After the first frame of the app, and before anything of the gate has been touched.
Future<void> cold(String kind) async {
  final lines = <String>[];
  if (kind == 'plain') {
    lines
      ..add('100 texts: ${_describe(_plain(Iterable.generate(100)))}')
      ..add('the same again: ${_describe(_plain(Iterable.generate(100)))}')
      ..add('100 new ones: ${_describe(_plain(Iterable.generate(100, (index) => index + 1000)))}');
  } else {
    if (kind == 'font') lines.add('one text by Flutter: ${_ms(_plain([5000]).single)}');
    if (kind == 'small') await _scene(TestScene.life, lines);
    await _scene(TestScene.texts, lines);
    // In a process that has done all this before: what comes with every new scene.
    await _scene(TestScene.texts, lines);
  }
  for (final line in lines) {
    gate.log('GATE G0 info cold $kind ${kDebug ? '(debug build) ' : ''}ms: $line');
  }
  gate.log('GATE G0 info cold $kind done');
}

const kDebug = !bool.fromEnvironment('dart.vm.product');

Future<void> _scene(TestScene scene, List<String> lines) async {
  gate.close();
  final times = measureTimes = <(int, int)>[];
  final clock = measureClock, start = clock.elapsedMicroseconds;
  final host = SwiftHost.attach(gate.native, scene: scene.index);
  final attached = clock.elapsedMicroseconds, before = host.callTime.elapsedMicroseconds, applied = host.applyTime.elapsedMicroseconds;
  gate.shown.value = host;
  int? frameStart;
  host.onFrameStart = () => frameStart ??= clock.elapsedMicroseconds;
  await gate.frame();
  host.onFrameStart = null;
  measureTimes = null;
  final inFrame = host.callTime.elapsedMicroseconds - before, apply = host.applyTime.elapsedMicroseconds - applied;
  final texts = [for (final (from, to) in times) to - from], measured = texts.fold(0, (a, b) => a + b);
  final first = times.isEmpty ? 0 : times.first.$1 - (frameStart ?? times.first.$1);
  lines.add(
    '${scene.name}: attach ${_ms(attached - start)}, frame ${_ms(inFrame)} = views before the first text ${_ms(first)} + texts ${_ms(measured)} '
    '+ rest of Swift ${_ms(inFrame - first - measured - apply)} + apply in Dart ${_ms(apply)}; ${texts.length} texts: ${_describe(texts)}',
  );
}
