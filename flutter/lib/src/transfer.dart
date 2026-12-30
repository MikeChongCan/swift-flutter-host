import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kDebugMode;
import 'package:flutter/gestures.dart' show kLongPressTimeout, kTouchSlop;
import 'package:flutter/services.dart';

import 'host.dart';
import 'scene.dart';

/// Flutter tracks the pointer up to Android's handoff. After a successful
/// startDragAndDrop Android cancels the pointer and owns the rest of the drag.
class TransferController {
  TransferController(this._host);

  static const channel = MethodChannel('dev.swift_host/transfers');
  final SwiftHost _host;
  Scene get _scene => _host.scene;
  Offset origin = Offset.zero;
  int _serial = 0;
  String? _token;
  Offset _start = Offset.zero;
  SceneNode? _source, _reserved, _springTarget;
  Timer? _spring;
  Offset _position = Offset.zero;
  bool _pending = false;
  Map<String, dynamic>? _offer;
  bool _moved = false, _starting = false, _handedOff = false, _cancelled = false;
  Duration _longPressTimeout = kLongPressTimeout;
  Duration get longPressTimeout => _longPressTimeout;

  void attach() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      channel.setMethodCallHandler(receive);
      if (Platform.isAndroid) unawaited(_ready());
    }
  }

  Future<void> _ready() async {
    try {
      await channel.invokeMethod<void>('ready');
    } catch (error) {
      _host.native.log('error: receiving Android transfers: $error');
    }
  }

  void close() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      channel.setMethodCallHandler(null);
    }
    _clear();
  }

  void hide() {
    _host.setSpokenDragSource(null);
    _clear();
  }

  void _clear() {
    _spring?.cancel();
    _springTarget = null;
    _source = _reserved = null;
    _pending = false;
    _token = null;
    _scene.localDrag.value = null;
    _offer = null;
    _moved = _starting = _handedOff = _cancelled = false;
  }

  bool _send(int phase, [SceneNode? node, Offset point = Offset.zero, String? data]) =>
      _host.transferEvent(phase, node?.id ?? 0, point, data ?? _token!);

  bool begin(SceneNode source, Offset point, {bool spoken = false}) {
    if (_scene.spokenDragSource != null) end(Offset.zero, cancelled: true);
    if (_token != null) return false;
    final local = source.localPoint(point);
    if (local == null) return false;
    _source = source;
    _start = point;
    _token = '${_host.session}-${++_serial}';
    final accepted = _send(0, source, local);
    if (kDebugMode && Platform.isAndroid) _host.native.log('Android drag lift accepted=$accepted');
    if (!accepted) {
      _clear();
      return false;
    }
    if (spoken) {
      _host.setSpokenDragSource(source.id);
    } else {
      _scene.localDrag.value = (point, null, source);
    }
    return true;
  }

  SceneNode? _target(Offset point) => _scene.transferAt(point, source: false, matches: (node) => _send(9, node));

  bool _hover(Offset point) {
    final source = _source;
    if (source != null) {
      final local = source.localPoint(point);
      if (local != null) _send(7, source, local);
    }
    final node = _target(point);
    final local = node?.localPoint(point);
    final accepted = _send(1, local == null ? null : node, local ?? Offset.zero);
    _scene.localDrag.value = (point, accepted ? node : null, _handedOff ? null : source);
    _position = point;
    _trackSpring(source == null || (point - _start).distance > kTouchSlop ? _scene.buttonAt(point) : null);
    return accepted;
  }

  // A button opens once per visit. Swift checks the current policy at the deadline.
  void _trackSpring(SceneNode? button) {
    if (identical(button, _springTarget)) return;
    _spring?.cancel();
    _springTarget = button;
    if (button == null || button.kind != NodeKind.button || !_scene.canFocus(button)) return;
    _spring = Timer(const Duration(milliseconds: 650), () {
      if (_token != null && identical(_scene.buttonAt(_position), button) && _scene.canFocus(button)) {
        _send(10, button);
      }
    });
  }

  void move(Offset point) {
    if (_source == null || _handedOff) return;
    _hover(point);
    if ((point - _start).distance > kTouchSlop) {
      _moved = true;
      unawaited(_startGlobal());
    }
  }

  bool _drop(Offset point, [String? envelope]) {
    final node = _target(point);
    final local = node?.localPoint(point);
    final current = !_pending || (_reserved != null && identical(node, _reserved));
    final accepted = current && local != null && _send(envelope == null ? 2 : 6, node, local, envelope);
    if (kDebugMode && Platform.isAndroid) _host.native.log('Android drag drop accepted=$accepted');
    if (!accepted && _token != null) _send(3);
    _clear();
    return accepted;
  }

  void end(Offset point, {required bool cancelled}) {
    if (_source == null || _handedOff) return;
    _host.setSpokenDragSource(null);
    _trackSpring(null);
    if (cancelled && _starting) {
      _cancelled = true;
      return;
    }
    if (cancelled) {
      _send(3);
      _clear();
    } else {
      _drop(point);
    }
  }

  Future<bool> offer(String encoded) async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    final offer = jsonDecode(encoded) as Map<String, dynamic>;
    if (_token != null && offer['token'] == _token && _source != null) {
      _offer = offer;
      await _startGlobal();
    }
    return true;
  }

  Future<void> _startGlobal() async {
    final source = _source, token = _token, offer = _offer;
    if (source == null || offer == null || !_moved || _starting || _handedOff) return;
    _offer = null;
    _starting = true;
    try {
      final shadow = await _scene.dragImage(source);
      if (_token != token || _cancelled) return;
      final ok = await channel.invokeMethod<bool>('begin', {...offer, 'preview': shadow});
      if (_token != token) return;
      if (ok == true) {
        _handedOff = true;
        _scene.localDrag.value = null;
        if (kDebugMode && Platform.isAndroid) _host.native.log('Android drag handed off');
      } else {
        _host.native.log('Android declined the drag. Only local targets are available.');
      }
    } catch (error) {
      if (_token == token) _host.native.log('error: Android drag: $error');
    } finally {
      if (_token == token) {
        _starting = false;
        if (_cancelled && !_handedOff) end(Offset.zero, cancelled: true);
      }
    }
  }

  Future<bool> receive(MethodCall call) async {
    if (call.method == 'longPressTimeout') {
      final milliseconds = call.arguments;
      if (milliseconds is! int || milliseconds < 0) return false;
      _longPressTimeout = Duration(milliseconds: milliseconds);
      if (kDebugMode && Platform.isAndroid) _host.native.log('Android drag hold ${milliseconds}ms');
      return true;
    }
    final args = call.arguments as Map;
    final token = args['token'] as String?;
    if (token == null || token.isEmpty) return false;
    if (call.method == 'share') {
      return _host.transferEvent(8, 0, Offset.zero, jsonEncode(args));
    }
    if (call.method == 'start') {
      if (_token != null || !_scene.hasDropTargets) return false;
      _token = token;
      _handedOff = true;
      if (_send(5, null, Offset.zero, jsonEncode(args))) return true;
      _clear();
      return false;
    }
    if (token != _token) return false;
    Offset point() => Offset((args['x'] as num).toDouble(), (args['y'] as num).toDouble()) / _scene.pixelRatio - origin;
    switch (call.method) {
      case 'hover':
        return _hover(point());
      case 'leave':
        _trackSpring(null);
        _send(1);
        _scene.localDrag.value = null;
        return true;
      case 'pending':
        _trackSpring(null);
        _pending = true;
        _reserved = _target(point());
        return _reserved != null;
      case 'drop':
        return _drop(point(), _source == null ? jsonEncode(args) : null);
      case 'end':
        _send(args['accepted'] == true && _source != null ? 4 : 3);
        _clear();
        return true;
      default:
        throw MissingPluginException('Unknown transfer method ${call.method}');
    }
  }
}
