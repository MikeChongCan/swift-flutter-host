import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/services.dart' hide Size;
import 'package:flutter/widgets.dart' hide Size;
import 'package:swift_host/swift_host.dart';

import 'missing.dart';
import 'verdict.dart';

enum TestScene { texts, life, deep, fields, look, services, notify, foundation, activities, media, session2, sheet, sheetNoDate, sheetPlain, longList, audioAuthentication, restoration, transfers, fieldBounds, largeTitle, lazyRows, lazyList, rowActions, menuNavigation, maskBounds, backgroundTask, sectionHeader, stressGrid, stressChart, stressMap, stressChat, stressEditor, stressSheets, stressTabs, stressRotation, restorationEntries, outline, stressLinks, picker, semanticsIdle, lateKeyboard, memoryEmpty, memoryList, memoryTitle, memoryMaterial, memoryEdge, memoryLayer, memoryFull, memoryGlass, memoryBottom, memorySheet, memoryLiveSheet, memoryCombined, memoryFlat, memoryControls, timeZones, localData }

typedef StartSourcesNative = Pointer<NativeRecord> Function(Int32, Int32, Double, Int32);
typedef StartSources = Pointer<NativeRecord> Function(int, int, double, int);

final gate = Gate._();

/// Windows: how busy all processors are between two calls, and how much of that is this app.
class SystemLoad {
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _system = _kernel.lookupFunction<Int32 Function(Pointer<Int64>, Pointer<Int64>, Pointer<Int64>), int Function(Pointer<Int64>, Pointer<Int64>, Pointer<Int64>)>('GetSystemTimes');
  static final _process = _kernel
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>),
        int Function(int, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>)
      >('GetProcessTimes');
  final _clock = Stopwatch()..start();
  late final int _idle, _all, _own;
  SystemLoad() {
    final (idle, all, own) = _now();
    _idle = idle;
    _all = all;
    _own = own;
  }

  (int, int, int) _now() {
    // -1 is this process. Kernel time contains the idle time.
    final times = allocate<Int64>(7 * 8);
    try {
      _system(times, times + 1, times + 2);
      _process(-1, times + 3, times + 4, times + 5, times + 6);
      return (times[0], times[1] + times[2], times[5] + times[6]);
    } finally {
      free(times);
    }
  }

  /// Seconds since the start of this object, and the processor time of this app meanwhile.
  double get elapsed => _clock.elapsedMilliseconds / 1000;
  double get ownTime => (_now().$3 - _own) / 1e7;

  String read() {
    final (idle, all, own) = _now();
    final total = all - _all;
    if (total <= 0) return 'not measured';
    return '${(100 * (1 - (idle - _idle) / total)).round()}% (this app ${(100 * (own - _own) / total).round()}%) in ${_clock.elapsedMilliseconds}ms';
  }
}

/// Since the start of the app. Null: not on Windows.
SystemLoad? startLoad;

/// The Swift library, the log, the scene on screen and the count of passed checks.
class Gate {
  Gate._() {
    library.lookupFunction<Void Function(), void Function()>('gate0_setup')();
    final text = _read(_load());
    progress = text.isEmpty ? {'passed': 0, 'total': 0} : jsonDecode(text) as Map<String, dynamic>;
    WidgetsBinding.instance.addPersistentFrameCallback((_) {
      frames++;
      onFrame?.call();
    });
  }

  final NativeLibrary native = NativeLibrary.open('gate0');
  DynamicLibrary get library => native.library;
  late final _load = library.lookupFunction<Pointer<Uint8> Function(), Pointer<Uint8> Function()>('gate0_load');
  late final _report = library.lookupFunction<Pointer<Uint8> Function(), Pointer<Uint8> Function()>('gate0_report');
  late final _store = library.lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('gate0_store');
  late final changeText = library.lookupFunction<SessionCallNative, SessionCall>('gate0_change_text');
  late final nothing = library.lookupFunction<SessionCallNative, SessionCall>('gate0_nothing');
  late final disturb = library.lookupFunction<SessionCallNative, SessionCall>('gate0_disturb');
  late final clearFields = library.lookupFunction<SessionCallNative, SessionCall>('gate0_clear_fields');
  late final stressSample = library.lookupFunction<Int32 Function(Int32), int Function(int)>('gate0_stress_sample');
  late final moveUndo = library.lookupFunction<Void Function(), void Function()>('gate0_move_undo');
  late final defaultsCost = library.lookupFunction<Int64 Function(Int32), int Function(int)>('gate0_defaults_cost');
  late final defaults = library.lookupFunction<Void Function(Int32), void Function(int)>('gate0_defaults');
  late final _startSources = library.lookupFunction<StartSourcesNative, StartSources>('gate0_start_sources');
  late final _wakeLater = library
      .lookupFunction<Pointer<NativeRecord> Function(Int32, Double), Pointer<NativeRecord> Function(int, double)>('gate0_wake_later');
  static const _channel = MethodChannel('gate0');

  /// Kept by Swift across restarts.
  late final Map<String, dynamic> progress;
  final shown = ValueNotifier<SwiftHost?>(null);
  final result = ValueNotifier<String>('Gate 0 runs. Please do not touch.');

  /// Frames so far, and what to do after each one.
  int frames = 0;
  void Function()? onFrame;

  SwiftHost get host => shown.value!;

  void checkPackageBundle() {
    final included = library.providesSymbol('gate0_umbrella');
    final matches = included ? library.lookupFunction<Int32 Function(), int Function()>('gate0_umbrella')() : 0;
    final ok = matches == 2;
    final details = included ? 'translations=$matches/2' : 'requires the archive consumer APK';
    log('GATE package-bundle translations ${ok ? "PASS" : "FAIL"} $details');
    log('GATE package-bundle DONE ${ok ? 1 : 0}/1');
  }

  // MARK: Log

  /// With GATE_WAIT each line ends with the time and the processor time that this app has used, both since the start of this isolate.
  void log(String line) {
    final load = waitMode == null ? null : startLoad;
    native.log(load == null ? line : '$line [at ${load.elapsed.toStringAsFixed(1)}s, own CPU ${load.ownTime.toStringAsFixed(1)}s]');
  }

  void check(String name, bool isPassed, Object value) {
    progress['total'] = (progress['total'] as int) + 1;
    if (isPassed) progress['passed'] = (progress['passed'] as int) + 1;
    log('GATE G0 $name ${isPassed ? 'PASS' : 'FAIL'} $value');
    save();
  }

  /// Runs one part. An exception is a FAIL of this part and never stops the rest: one run gives all answers.
  Future<void> guard(String name, Future<void> Function() part) async {
    try {
      await part();
    } catch (error, stack) {
      check(name, false, 'exception: ${'$error'.split('\n').take(3).join(' ')} ${'$stack'.split('\n').take(5).join(' ')}');
    }
  }

  void done() {
    final line = 'GATE G0 DONE ${progress['passed']}/${progress['total']}';
    log(line);
    result.value = line;
    progress['next'] = 'nothing';
    save();
    if (Platform.isWindows) Timer(const Duration(seconds: 1), () => exit(isGood(passed: progress['passed'] as int, total: progress['total'] as int) ? 0 : 1));
  }

  void save() {
    final bytes = utf8.encode(jsonEncode(progress)), text = allocate<Uint8>(bytes.length + 1);
    text.asTypedList(bytes.length + 1)
      ..setAll(0, bytes)
      ..[bytes.length] = 0;
    _store(text);
    free(text);
  }

  String _read(Pointer<Uint8> text) {
    var length = 0;
    while ((text + length).value != 0) {
      length++;
    }
    return utf8.decode(text.asTypedList(length));
  }

  // MARK: Swift

  Map<String, dynamic> report() => jsonDecode(_read(_report())) as Map<String, dynamic>;

  PumpStats pump() => native.pumpStats();
  SessionStats session() => native.sessionStats();

  /// Shows a scene in a new session and waits until it is painted.
  Future<SwiftHost> show(TestScene scene, {ImageCatalog images = ImageCatalog.empty, SceneProfile? profile}) async {
    close();
    final host = SwiftHost.attach(native, scene: scene.index, images: images);
    host.scene.profile = profile;
    shown.value = host;
    await frame();
    await frame();
    return host;
  }

  void close() {
    final host = shown.value;
    shown.value = null;
    host?.close();
  }

  Future<void> frame() {
    // A trial run without a screen gets no frames from the system. It cannot judge speed or what happens between frames.
    if (isTrial) {
      WidgetsBinding.instance.scheduleWarmUpFrame();
    } else {
      WidgetsBinding.instance.scheduleFrame();
    }
    return WidgetsBinding.instance.endOfFrame;
  }

  final bool isTrial = Platform.environment['GATE_TRIAL'] == '1';

  void startSources(int count, double interval) {
    _sinceSources = Stopwatch()..start();
    _loadSinceSources = Platform.isWindows ? SystemLoad() : null;
    host.perform((session) => _startSources(session, count, interval, _port));
  }

  Stopwatch _sinceSources = Stopwatch();
  SystemLoad? _loadSinceSources;

  void wakeLater(double delay) => host.perform((session) => _wakeLater(session, delay));

  /// Did all five kinds bring `count` results, each at most 250 ms late?
  (bool, String) readSources(int count) {
    final sources = report()['sources'] as Map<String, dynamic>, parts = <String>[];
    var isPassed = true;
    for (final name in const ['queue', 'task', 'timer', 'publisher', 'http']) {
      if (name == 'http' && _port == 0) {
        // GATE_HTTP=0: a run without web requests. It says nothing about them.
        parts.add('http=off');
        continue;
      }
      final source = sources[name] as Map<String, dynamic>? ?? const {'count': 0, 'late': 0.0, 'errors': 0};
      final late = (source['late'] as num) * 1000;
      if (source['count'] != count || source['errors'] != 0 || late > 250) isPassed = false;
      parts.add('$name=${source['count']}/$count,${late.toStringAsFixed(1)}ms${source['errors'] == 0 ? '' : ',errors=${source['errors']}'}');
    }
    return (isPassed, parts.join(' '));
  }

  /// GATE_WAIT looks for lost answers on a busy computer, not for late ones. (A debug run without it counts them once too, after its hot restarts.) `each`: every new session may take 30 s. `end`: the usual times,
  /// so work of many sessions piles up. Both count at the end what has come of all that was asked for.
  final String? waitMode = Platform.environment['GATE_WAIT'];
  bool get waitsLong => waitMode == 'each';

  /// As readSources, but only the number counts, and the last one may take 30 seconds.
  /// To find out who was slow it also says which of the results came last in time (1 to `count`), the longest time in which this isolate,
  /// the main thread, did not run although it wanted to, and on Windows the load of the computer.
  Future<(bool, String)> awaitSources(int count) async {
    final clock = Stopwatch()..start();
    // The caller has waited 1400 ms since the start.
    var turn = 0, pause = max(0, _sinceSources.elapsedMilliseconds - 1400);
    bool isComplete() {
      final sources = report()['sources'] as Map<String, dynamic>;
      return ['queue', 'task', 'timer', 'publisher', if (_port != 0) 'http'].every((name) => (sources[name] as Map?)?['count'] == count && sources[name]['errors'] == 0);
    }

    while (!isComplete() && clock.elapsedMilliseconds < 30000) {
      turn = clock.elapsedMilliseconds;
      await wait(50);
      pause = max(pause, clock.elapsedMilliseconds - turn - 50);
    }
    final sources = report()['sources'] as Map<String, dynamic>, worst = sources.entries.map((e) => '${e.key} #${e.value['worst']}').join(' ');
    return (isComplete(), '${readSources(count).$2} after ${_sinceSources.elapsedMilliseconds}ms (latest: $worst; worker thread for http ${((sources['http']?['worker'] as num? ?? 0) * 1000).round()}ms late; main thread away ${pause}ms; load ${_loadSinceSources?.read()})');
  }

  /// Did everything of all sessions come, and once? Waits 30 seconds for it, and then a little for a second answer.
  Future<void> checkLedger() async {
    final clock = Stopwatch()..start();
    Map<String, dynamic> ledger() => report()['ledger'] as Map<String, dynamic>;
    bool isComplete() => ledger().values.every((part) => part['asked'] == part['came']);
    while (!isComplete() && clock.elapsedMilliseconds < 30000) {
      await wait(50);
    }
    final took = clock.elapsedMilliseconds, isLate = !isComplete();
    if (isLate) {
      log('GATE G0 info 4f missing after ${took}ms: ${(report()['missing'] as List).join('; ')}');
      await dump('missing');
    }
    await wait(3000);
    final parts = ledger();
    check(
      '4f-nothing-lost',
      !isLate && isNothingLost(parts, ['queue', 'task', if (_port != 0) 'http']),
      '${parts.entries.map((e) => '${e.key}: asked ${e.value['asked']} came ${e.value['came']} twice ${e.value['twice']} errors ${e.value['errors']}').join(', ')}; the last one ${took}ms after the last restart',
    );
    if (isLate && waitMode != null) await _watchMissing(clock);
  }

  /// The check has failed. Were the missing ones late or are they lost? The script that runs this ends the load when it sees the first line.
  Future<void> _watchMissing(Stopwatch clock) async {
    log('GATE G0 info 4f end the load now');
    final isLost = await followMissing(missing: () => report()['missing'] as List, log: (line) => log('GATE G0 info 4f $line'), sinceLastRestart: clock);
    if (isLost) await dump('lost');
  }

  // MARK: The local server, on its own thread

  int _port = 0;
  Future<void> startServer() async {
    if (_port != 0 || Platform.environment['GATE_HTTP'] == '0') return;
    final port = ReceivePort();
    await Isolate.spawn(_serve, port.sendPort);
    _port = await port.first as int;
  }

  static Future<void> _serve(SendPort answer) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    answer.send(server.port);
    await for (final request in server) {
      request.response.write('ok');
      await request.response.close();
    }
  }

  // MARK: The platform

  /// CPU time of this process in seconds.
  Future<double> cpuTime() async {
    if (Platform.isWindows) return (await _channel.invokeMethod<double>('cpu'))!;
    final fields = (await File('/proc/self/stat').readAsString()).split(') ').last.split(' ');
    // User and system time, in ticks of 10 ms.
    return (int.parse(fields[11]) + int.parse(fields[12])) / 100;
  }

  /// Windows: how long the first wait chain session of dispatch would hold up all its timers, in milliseconds.
  static Future<bool> delayPreparation() async => (await _channel.invokeMethod<bool>('delay'))!;
  static Future<double> waitChainTime() async => (await _channel.invokeMethod<double>('chain'))!;

  /// Windows, GATE_DUMPS: writes the memory of the app to a file.
  Future<void> dump(String name) async {
    if (!Platform.isWindows) return;
    log('GATE G0 info dump $name: ${await _channel.invokeMethod<bool>('dump', name)}');
  }

  /// Which part of a cold start this start of the app looks at (cold.dart), `look` for the page of Look.swift, null: the checks.
  static Future<String?> cold() async => Platform.isWindows ? Platform.environment['COLD'] : await _channel.invokeMethod<String>('cold');

  Future<String> info() async => await _channel.invokeMethod<String>('info') ?? '';
  Future<void> cover(Duration time, {bool hideWindow = false}) => _channel.invokeMethod(hideWindow ? 'hide' : 'cover', time.inMilliseconds);
  Future<void> zone(String? id) => _channel.invokeMethod<void>('zone', id);
  Future<void> platform(String method) => _channel.invokeMethod(method);

  /// Android: the last two starts and ends of engines, in their real order.
  Future<String> engines() async => (await _channel.invokeMethod<String>('engines'))!;
  Future<Map<String, dynamic>> script(List<Map<String, Object>> steps) async => (await _channel.invokeMapMethod<String, dynamic>('script', steps))!;

  // MARK: The scene

  SceneNode textNode(String text) =>
      host.scene.nodes.values.firstWhere((node) => node.kind == NodeKind.text && node.text!.string == text, orElse: () => throw StateError('no text "$text"'));

  bool shows(String text) => host.scene.nodes.values.any((node) => node.kind == NodeKind.text && node.text!.string == text);

  SceneNode button(String text) {
    SceneNode? node = textNode(text);
    while (node != null && node.kind != NodeKind.button) {
      node = node.parent;
    }
    return node ?? (throw StateError('"$text" is not in a button'));
  }

  void press(String text) => host.send(HostEvent.primary, button(text).id);
}

Future<void> wait(int milliseconds) => Future.delayed(Duration(milliseconds: milliseconds));

class TestView extends StatelessWidget {
  const TestView({super.key});

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: const Color(0xFFFFFFFF),
      child: Stack(
        children: [
          Positioned.fill(child: ValueListenableBuilder(valueListenable: gate.shown, builder: (_, host, _) => host == null ? const SizedBox() : SwiftView(host))),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(40),
              child: ValueListenableBuilder(
                valueListenable: gate.result,
                builder: (_, text, _) => Text(text, style: const TextStyle(fontSize: 16, color: Color(0xFF000000))),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
