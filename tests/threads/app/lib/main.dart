// Gate 0, check 1: OS main thread = Dart UI thread = Swift main thread. Runs by itself and logs with the tag GATE.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart' hide Size;
import 'package:flutter/widgets.dart' hide Size;

final _c = DynamicLibrary.process();
final _malloc = _c.lookupFunction<Pointer<Uint8> Function(Size), Pointer<Uint8> Function(int)>('malloc');
final _free = _c.lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('free');
final _gettid = _c.lookupFunction<Int32 Function(), int Function()>('gettid');
final _log = DynamicLibrary.open('liblog.so').lookupFunction<
    Int32 Function(Int32, Pointer<Uint8>, Pointer<Uint8>),
    int Function(int, Pointer<Uint8>, Pointer<Uint8>)>('__android_log_write');

Pointer<Uint8> _string(String s) {
  final bytes = utf8.encode(s), p = _malloc(bytes.length + 1);
  p.asTypedList(bytes.length + 1)
    ..setAll(0, bytes)
    ..[bytes.length] = 0;
  return p;
}

final lines = ValueNotifier<List<String>>([]);
var _passed = 0, _total = 0;

/// Written to the log at once: the next step may end the process.
void log(String line) {
  final tag = _string('GATE'), text = _string(line);
  _log(4, tag, text);
  _free(tag);
  _free(text);
  lines.value = [...lines.value, line];
}

bool check(String name, bool ok, Object value) {
  _total++;
  if (ok) _passed++;
  log('GATE G0 $name ${ok ? 'PASS' : 'FAIL'} $value');
  return ok;
}

double _measure(double x) => x * 2;

Future<void> run() async {
  final os = pid; // on Linux and Android the main thread has the id of the process
  final dart = _gettid();
  final host = (await const MethodChannel('threads').invokeMapMethod<String, Object>('ids'))!;
  log('GATE G0 info device=${host['model']} sdk=${host['sdk']} dart=${Platform.version.split(' ').first} '
      'pid=$os looper=${host['mainLooper']} dartUI=$dart');
  final same = check('1a-dart-ui-is-os-main', os == dart && host['mainLooper'] == os && _gettid() == os, dart);
  if (same) {
    final swift = DynamicLibrary.open('libthreads.so');
    int id(String name) => swift.lookupFunction<Int64 Function(), int Function()>(name)();
    void act(String name) => swift.lookupFunction<Void Function(), void Function()>(name)();
    check('1b-swift-call', id('threads_swift_call') == os, id('threads_swift_call'));
    final isMain = swift.lookupFunction<Int32 Function(), int Function()>('threads_is_main_thread')();
    check('1c-Thread.isMainThread', isMain == 1, isMain);
    act('threads_queue');
    log('GATE G0 info next: drain the main queue');
    act('threads_drain');
    check('1d-main-queue-block', id('threads_queue_thread') == os, id('threads_queue_thread'));
    for (var i = 0; i < 10 && id('threads_task_thread') == 0; i++) {
      act('threads_drain');
    }
    check('1e-main-actor-task', id('threads_task_thread') == os, id('threads_task_thread'));
    log('GATE G0 info next: MainActor.assumeIsolated');
    check('1f-assume-main-actor', id('threads_assume_main_actor') == os, id('threads_assume_main_actor'));
    log('GATE G0 info next: Swift calls Dart inside a call from Dart');
    final callback = NativeCallable<Double Function(Double)>.isolateLocal(_measure, exceptionalReturn: -1.0);
    final answer = swift.lookupFunction<Double Function(Pointer<NativeFunction<Double Function(Double)>>),
        double Function(Pointer<NativeFunction<Double Function(Double)>>)>('threads_measure')(callback.nativeFunction);
    callback.close();
    check('1g-sync-callback', answer == 41, answer);
  } else {
    log('GATE G0 info the threads differ: Swift is not loaded');
  }
  log('GATE G0 DONE $_passed/$_total');
}

void main() {
  runApp(Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: const Color(0xFFFFFFFF),
      child: SafeArea(
        child: ValueListenableBuilder(
          valueListenable: lines,
          builder: (_, value, _) => ListView(
            padding: const EdgeInsets.all(12),
            children: [
              for (final line in value)
                Text(line, style: TextStyle(fontSize: 13, color: Color(line.contains(' FAIL ') ? 0xFFCC0000 : 0xFF000000))),
            ],
          ),
        ),
      ),
    ),
  ));
  WidgetsBinding.instance.addPostFrameCallback((_) => run().catchError((Object e) => log('GATE G0 error $e')));
}
