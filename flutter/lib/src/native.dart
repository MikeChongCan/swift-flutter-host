import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;

// The C interface of the Swift library: Sources/CHost/include/host.h, version 5.

const abiVersion = 5;

typedef MeasureNative = Int32 Function(Pointer<Uint8>, Int32, Float, Pointer<Float>);
/// A call that has only the number of the session, also those that an app exports itself (`callFromDart` in Swift).
typedef SessionCallNative = Pointer<NativeRecord> Function(Int32);
typedef SessionCall = Pointer<NativeRecord> Function(int);
typedef PostNative = Bool Function(Int64, Pointer<Void>);

final class NativeInsets extends Struct {
  @Double()
  external double top;
  @Double()
  external double left;
  @Double()
  external double bottom;
  @Double()
  external double right;
}

final class NativeViewMetrics extends Struct {
  @Double()
  external double width;
  @Double()
  external double height;
  @Double()
  external double pixelRatio;
  @Double()
  external double fontScale;
  external NativeInsets container;
  external NativeInsets keyboard;
  @Int32()
  external int isDark;
  @Int32()
  external int isRtl;
}

final class AttachInfo extends Struct {
  @Int32()
  external int abiVersion;
  @Int32()
  external int scene;
  external Pointer<NativeFunction<PostNative>> post;
  @Int64()
  external int port;
  external Pointer<NativeFunction<MeasureNative>> measure;
  external NativeViewMetrics metrics;
  @Double()
  external double time;
  @Int32()
  external int phase;
  @Int64()
  external int engine;
  external Pointer<Uint8> images;
  @Int32()
  external int imagesLength;
}

final class NativeRecord extends Struct {
  @Uint32()
  external int flags;
  @Int32()
  external int textNode;
  @Int32()
  external int textOrigin;
  @Int32()
  external int selectionStart;
  @Int32()
  external int selectionEnd;
  @Int32()
  external int textLength;
  @Int32()
  external int batchLength;
  @Int32()
  external int session;
  external Pointer<Uint8> text;
  external Pointer<Uint8> batch;
  @Double()
  external double deadline;
}

final class PumpStats extends Struct {
  @Int32()
  external int state;
  @Int32()
  external int outstanding;
  @Int64()
  external int posted;
  @Int64()
  external int answered;
  @Int64()
  external int failed;
  @Int64()
  external int extra;

  @override
  String toString() => 'state=$state extra=$extra posted=$posted answered=$answered failed=$failed';
}

final class SessionStats extends Struct {
  @Int64()
  external int edits;
  @Int64()
  external int orderErrors;
  @Int64()
  external int refusedEdits;
  @Int64()
  external int suppressedTransforms;
  @Int64()
  external int measures;
  @Int64()
  external int measuresOutsideCall;
  @Int64()
  external int failedMeasures;
  @Int64()
  external int unsupported;

  @override
  String toString() =>
      'edits=$edits order=$orderErrors refused=$refusedEdits suppressed=$suppressedTransforms measures=$measures '
      'outside=$measuresOutsideCall failed=$failedMeasures unsupported=$unsupported';
}

class SwiftHostException implements Exception {
  SwiftHostException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The functions of one Swift library.
class NativeLibrary {
  NativeLibrary(this.library) {
    prepare(library, isNeeded: Platform.isWindows);
  }

  /// A hot restart brings new Dart code to the library that the process has loaded, which can be older than this function.
  /// `isNeeded`: on Windows an app without it can crash (Sources/CHost/pump.c); elsewhere it does nothing.
  @visibleForTesting
  static void prepare(DynamicLibrary library, {required bool isNeeded}) {
    if (library.providesSymbol('sf_prepare')) {
      library.lookupFunction<Void Function(), void Function()>('sf_prepare')();
    } else if (isNeeded) {
      throw SwiftHostException('The loaded Swift library is older than this Dart code. A hot restart cannot replace it: end the app and start it again.');
    }
  }

  /// `name` without prefix and ending. On Android the plugin has loaded it already, on the main thread.
  factory NativeLibrary.open(String name) {
    if (kDebugMode && Platform.isAndroid) {
      final path = _androidDebugLibraryPath(name);
      if (path != null) {
        final native = NativeLibrary(DynamicLibrary.open(path));
        native.log('SwiftHostDev Dart loaded $path');
        return native;
      }
    }
    return NativeLibrary(DynamicLibrary.open(Platform.isWindows ? '$name.dll' : 'lib$name.so'));
  }

  final DynamicLibrary library;

  late final checkThreads = library.lookupFunction<Int32 Function(), int Function()>('sf_check_threads');
  late final backgroundAvailable = library.lookupFunction<Bool Function(Int64), bool Function(int)>('sf_background_available');
  late final attach = library
      .lookupFunction<Pointer<NativeRecord> Function(Pointer<AttachInfo>), Pointer<NativeRecord> Function(Pointer<AttachInfo>)>('sf_attach');
  late final detach = library.lookupFunction<Void Function(Int32), void Function(int)>('sf_detach');
  late final frame = library.lookupFunction<
    Pointer<NativeRecord> Function(Int32, Double, Pointer<NativeViewMetrics>),
    Pointer<NativeRecord> Function(int, double, Pointer<NativeViewMetrics>)
  >('sf_frame');
  late final back = library.lookupFunction<SessionCallNative, SessionCall>('sf_back');
  late final drain = library.lookupFunction<SessionCallNative, SessionCall>('sf_drain');
  late final timers = library.lookupFunction<SessionCallNative, SessionCall>('sf_timers');
  late final event = library.lookupFunction<
    Pointer<NativeRecord> Function(Int32, Int32, Int32, Double, Double, Double, Pointer<Uint8>, Int32),
    Pointer<NativeRecord> Function(int, int, int, double, double, double, Pointer<Uint8>, int)
  >('sf_event');
  late final edit = library.lookupFunction<
    Pointer<NativeRecord> Function(Int32, Int32, Int64, Pointer<Uint8>, Int32, Int32, Int32, Int32),
    Pointer<NativeRecord> Function(int, int, int, Pointer<Uint8>, int, int, int, int)
  >('sf_edit');
  late final phase = library.lookupFunction<Pointer<NativeRecord> Function(Int32, Int32), Pointer<NativeRecord> Function(int, int)>('sf_phase');
  late final monotonicTime = library.lookupFunction<Double Function(), double Function()>('sf_monotonic_time');
  late final readPumpStats = library.lookupFunction<Void Function(Pointer<PumpStats>), void Function(Pointer<PumpStats>)>('sf_pump_read_stats');
  late final readSessionStats = library
      .lookupFunction<Void Function(Pointer<SessionStats>), void Function(Pointer<SessionStats>)>('sf_read_session_stats');
  late final _log = library.lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('sf_log');
  late final _sendText = library.lookupFunction<
    Int32 Function(Int64, Pointer<Uint8>, Int32, Bool, Pointer<Pointer<Uint8>>),
    int Function(int, Pointer<Uint8>, int, bool, Pointer<Pointer<Uint8>>)
  >('sf_text_channel_send');
  late final flushTextInput = library.lookupFunction<Void Function(), void Function()>('sf_text_channel_flush');

  void log(String line) {
    final bytes = utf8.encode(line), length = bytes.length + 1;
    final text = libraryBuffers.reserve<Uint8>(length);
    try {
      text.asTypedList(length)
        ..setAll(0, bytes)
        ..[bytes.length] = 0;
      _log(text);
    } finally {
      libraryBuffers.release(text, length);
    }
  }

  /// The reply, or null if the message must go Flutter's way. `isInEdit`: the input method's edit that Dart handles now must end first.
  ByteData? sendTextInput(ByteData message, {required bool isInEdit}) {
    final length = message.lengthInBytes;
    final text = libraryBuffers.reserve<Uint8>(length);
    try {
      final reply = libraryBuffers.reserve<Pointer<Uint8>>(sizeOf<Pointer<Uint8>>());
      try {
        text.asTypedList(length).setAll(0, Uint8List.sublistView(message));
        final received = _sendText(PlatformDispatcher.instance.engineId ?? 0, text, length, isInEdit, reply);
        if (received < 0) return null;
        return ByteData.sublistView(Uint8List.fromList(received == 0 ? const [] : reply.value.asTypedList(received)));
      } finally {
        libraryBuffers.release(reply, sizeOf<Pointer<Uint8>>());
      }
    } finally {
      libraryBuffers.release(text, length);
    }
  }
}

extension NativeStats on NativeLibrary {
  /// A copy: it stays as it is.
  PumpStats pumpStats() {
    final stats = libraryBuffers.reserve<PumpStats>(sizeOf<PumpStats>());
    try {
      readPumpStats(stats);
      return Struct.create<PumpStats>(_copy(stats, sizeOf<PumpStats>()));
    } finally {
      libraryBuffers.release(stats, sizeOf<PumpStats>());
    }
  }

  /// A copy, as `pumpStats`.
  SessionStats sessionStats() {
    final stats = libraryBuffers.reserve<SessionStats>(sizeOf<SessionStats>());
    try {
      readSessionStats(stats);
      return Struct.create<SessionStats>(_copy(stats, sizeOf<SessionStats>()));
    } finally {
      libraryBuffers.release(stats, sizeOf<SessionStats>());
    }
  }
}

Uint8List _copy(Pointer<NativeType> memory, int length) => Uint8List.fromList(memory.cast<Uint8>().asTypedList(length));

String? _androidDebugLibraryPath(String name) {
  // Java publishes the path after JNI registration. Platform.environment can cache an older snapshot.
  final getenv = _process.lookupFunction<Pointer<Uint8> Function(Pointer<Uint8>), Pointer<Uint8> Function(Pointer<Uint8>)>('getenv');
  final bytes = utf8.encode('SWIFT_HOST_DEBUG_LIBRARY_$name');
  final length = bytes.length + 1, key = libraryBuffers.reserve<Uint8>(length);
  try {
    key.asTypedList(length)
      ..setAll(0, bytes)
      ..[bytes.length] = 0;
    final value = getenv(key);
    if (value == nullptr) return null;
    var end = 0;
    while (value[end] != 0) {
      end++;
    }
    return utf8.decode(value.asTypedList(end));
  } finally {
    libraryBuffers.release(key, length);
  }
}

final _process = Platform.isWindows ? DynamicLibrary.open('ucrtbase.dll') : DynamicLibrary.process();
final _malloc = _process.lookupFunction<Pointer<Void> Function(IntPtr), Pointer<Void> Function(int)>('malloc');
final _free = _process.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free');

Pointer<T> allocate<T extends NativeType>(int bytes) {
  final memory = _malloc(bytes == 0 ? 1 : bytes);
  if (memory == nullptr) throw StateError('out of memory');
  return memory.cast();
}

void free(Pointer<NativeType> memory) => _free(memory.cast());

/// Package-owned calls know both ends of each allocation. Count them without
/// retaining pointers or looking up arbitrary callers of allocate/free.
class NativeBuffers {
  int _count = 0, _bytes = 0;
  int get count => _count;
  int get bytes => _bytes;

  Pointer<T> reserve<T extends NativeType>(int bytes) {
    final memory = allocate<T>(bytes);
    _count++;
    _bytes += bytes == 0 ? 1 : bytes;
    return memory;
  }

  void release(Pointer<NativeType> memory, int bytes) {
    free(memory);
    _count--;
    _bytes -= bytes == 0 ? 1 : bytes;
  }
}

final libraryBuffers = NativeBuffers();
