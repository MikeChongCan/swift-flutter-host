import 'dart:convert';
import 'dart:ffi';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'host.dart';
import 'native.dart';
import 'services.dart';
import 'view.dart';

/// Entry point for a Flutter module embedded with SwiftScreenActivity.
/// Only the isolate and library survive between presentations.
void runSwiftScreen(String library) {
  SwiftHostBinding.ensureInitialized();
  final native = NativeLibrary.open(library);
  final attach = native.library.lookupFunction<
    Pointer<NativeRecord> Function(Pointer<AttachInfo>, Pointer<Uint8>, Int32),
    Pointer<NativeRecord> Function(Pointer<AttachInfo>, Pointer<Uint8>, int)
  >('swift_screen_attach');
  final presenter = SwiftScreenPresenter(native, (info, start) {
    final bytes = utf8.encode(start);
    final data = allocate<Uint8>(bytes.length);
    try {
      data.asTypedList(bytes.length).setAll(0, bytes);
      return attach(info, data, bytes.length);
    } finally {
      free(data);
    }
  });
  presenter.channel.setMethodCallHandler(presenter.handle);
}

/// The activity token guards both directions across rapid close / reopen and
/// configuration changes. Android owns restoration. Never replay an old result.
class SwiftScreenPresenter {
  SwiftScreenPresenter(this.native, this.attach);
  final NativeLibrary native;
  final Pointer<NativeRecord> Function(Pointer<AttachInfo>, String) attach;
  final channel = const MethodChannel('dev.swift_host/screen');
  SwiftHost? _host;
  String? _owner;

  Future<Object?> handle(MethodCall call) async {
    final args = call.arguments as Map;
    final owner = args['owner'] as String;
    if (call.method == 'open') {
      _close();
      final start = args['json'] as String;
      _owner = owner;
      // A scene can send a change from its first onAppear, inside attach.
      final SwiftHost host;
      try {
        host = _host = SwiftHost.attach(
          native,
          attachScreen: (info) => attach(info, start),
          screenReply: (json, finished) => ScreenMessage(() => _reply(owner, finished ? 'result' : 'change', json)),
        );
      } catch (_) {
        _owner = null;
        rethrow;
      }
      runApp(SwiftView(host, key: ObjectKey(host)));
      return host.session;
    }
    if (_owner != owner) return null;
    switch (call.method) {
      case 'update':
        _host!.updateScreen(args['json'] as String);
        return null;
      case 'close':
        return _close();
      default:
        throw MissingPluginException();
    }
  }

  Future<void> _reply(String owner, String method, String json) async {
    if (_owner != owner) return;
    try {
      await channel.invokeMethod<void>(method, {'owner': owner, 'json': json});
    } on MissingPluginException {
      // The activity can detach while the reply is in flight.
      if (_owner == owner) rethrow;
    }
  }

  int? _close() {
    final host = _host;
    if (host == null) return null;
    _host = null;
    _owner = null;
    host.close();
    runApp(const SizedBox.shrink());
    return host.debugMetrics.ffiBytes;
  }
}
