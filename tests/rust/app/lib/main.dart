// Gate 1, checks R2 and R3: Rust and Swift in one library. Runs by itself and logs with the tag GATE.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';

import 'package:flutter/services.dart' hide Size;
import 'package:flutter/widgets.dart' hide Size;
import 'package:swift_host/swift_host.dart';

typedef TextCall = Pointer<Uint8> Function(Pointer<Uint8>);
typedef StartNative = Pointer<NativeRecord> Function(Int32, Uint32, Uint32);
typedef Start = Pointer<NativeRecord> Function(int, int, int);

/// Calls on Rust's thread, and the milliseconds between them.
const calls = 100, interval = 10;
final result = ValueNotifier<String>('Gate 1, Rust. Runs by itself.');

Pointer<Uint8> toNative(String text) {
  final bytes = utf8.encode(text), pointer = allocate<Uint8>(bytes.length + 1);
  pointer.asTypedList(bytes.length + 1)
    ..setAll(0, bytes)
    ..[bytes.length] = 0;
  return pointer;
}

String fromNative(Pointer<Uint8> text) {
  var length = 0;
  while ((text + length).value != 0) {
    length++;
  }
  return utf8.decode(text.asTypedList(length));
}

Future<void> run(NativeLibrary native) async {
  final library = native.library;
  var passed = 0, total = 0;
  void judge(Pointer<Uint8> answer) {
    for (final check in jsonDecode(fromNative(answer)) as List<dynamic>) {
      final isPassed = check['isPassed'] as bool;
      total++;
      if (isPassed) passed++;
      native.log('GATE G1 ${check['name']} ${isPassed ? 'PASS' : 'FAIL'} ${check['value']}');
    }
  }

  final info = (await const MethodChannel('rust').invokeMapMethod<String, Object>('info'))!;
  native.log('GATE G1 info device=${info['device']} sdk=${info['sdk']}');
  library.lookupFunction<Void Function(), void Function()>('rust_setup')();
  final host = SwiftHost.attach(native);

  final folder = toNative(info['folder']! as String);
  judge(library.lookupFunction<TextCall, TextCall>('rust_checks')(folder));
  free(folder);

  // Only the pump may bring the work to the main actor: the first frames are over, and nothing asks for another one.
  await Future<void>.delayed(const Duration(seconds: 1));
  final start = library.lookupFunction<StartNative, Start>('rust_start');
  final before = native.pumpStats();
  host.perform((session) => start(session, calls, interval));
  await Future<void>.delayed(const Duration(milliseconds: calls * interval + 2000));
  final after = native.pumpStats();
  native.log('GATE G1 info wakes ${after.answered - before.answered}');
  judge(library.lookupFunction<Pointer<Uint8> Function(Int32), Pointer<Uint8> Function(int)>('rust_arrivals')(calls));

  // 8 checks: a missing one is not a pass.
  if (total != 8) native.log('GATE G1 error $total checks, not 8');
  result.value = 'GATE G1 DONE $passed/$total';
  native.log(result.value);
}

void main() {
  SwiftHostBinding.ensureInitialized();
  runApp(
    ColoredBox(
      color: const Color(0xFFFFFFFF),
      child: Center(
        child: ValueListenableBuilder(
          valueListenable: result,
          builder: (_, value, _) => Text(value, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 16, color: Color(0xFF000000))),
        ),
      ),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    final native = NativeLibrary.open('rustgate');
    try {
      await run(native);
    } catch (error) {
      native.log('GATE G1 error $error');
    }
  });
}
