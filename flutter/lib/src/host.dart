import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, visibleForTesting;
import 'package:flutter/services.dart' hide Size;
import 'package:flutter/widgets.dart' hide Size;

import 'image.dart';
import 'native.dart';
import 'scene.dart';
import 'services.dart';
import 'text.dart';

/// What Swift may be told about a node (Session.Event).
enum HostEvent { primary, submit, focusGained, focusLost, pressed, setBool, setDouble, scrolled, scrollPhase, accessibilityAction }

/// Flutter's binding, with two changes: Swift's step runs in the frame before widgets are built, and messages for the input method go
/// there by a direct call.
class SwiftHostBinding extends WidgetsFlutterBinding {
  SwiftHostBinding._();
  static SwiftHost? host;
  static NativeLibrary? library;
  static bool _isCreated = false;

  static void ensureInitialized() {
    if (_isCreated) return;
    // `debugBindingType` is always null in a release build, and a second binding would silently replace the first.
    WidgetsBinding? other;
    try {
      other = WidgetsBinding.instance;
    } catch (_) {
      // There is none yet.
    }
    if (other != null) throw SwiftHostException('call SwiftHostBinding.ensureInitialized() before runApp');
    SwiftHostBinding._();
    _isCreated = true;
  }

  /// Widget tests have a binding of their own. Without this one no frame calls Swift, and text input goes Flutter's way.
  @visibleForTesting
  static void acceptTestBinding() => _isCreated = true;

  /// After all tickers, so scroll offsets are final; before the build, so real widgets appear in the same frame (plan, rule 7).
  @override
  void drawFrame() {
    host?._frame();
    super.drawFrame();
  }

  @override
  BinaryMessenger createBinaryMessenger() => _DirectTextMessenger(super.createBinaryMessenger());
}

/// Flutter posts messages to Android's main looper. A key that Android handles before the post is made on the old text (plan, rule 21).
class _DirectTextMessenger extends BinaryMessenger {
  _DirectTextMessenger(this._flutter);
  final BinaryMessenger _flutter;
  bool _isInEdit = false;
  Future<void> _lastKey = Future.value();

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (channel == SystemChannels.textInput.name && message != null) {
      final reply = SwiftHostBinding.library?.sendTextInput(message, isInEdit: _isInEdit);
      if (reply != null) return Future.value(reply.lengthInBytes == 0 ? null : reply);
    }
    return _flutter.send(channel, message);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {
    if (handler == null) {
      _flutter.setMessageHandler(channel, null);
    } else if (channel == SystemChannels.textInput.name) {
      _flutter.setMessageHandler(channel, (message) {
        final before = _isInEdit;
        _isInEdit = true;
        try {
          return handler(message);
        } finally {
          _isInEdit = before;
        }
      });
    } else if (channel == SystemChannels.keyEvent.name && defaultTargetPlatform == TargetPlatform.android) {
      _flutter.setMessageHandler(channel, (message) => _key(handler, message));
    } else {
      _flutter.setMessageHandler(channel, handler);
    }
  }

  /// Android turns a key that Dart does not use into an edit when it gets the answer. It can get several answers in one turn of the main
  /// looper, so each one waits until Android has done the edit of the key before and has what Dart wrote in it.
  Future<ByteData?> _key(MessageHandler handler, ByteData? message) async {
    final before = _lastKey, done = Completer<void>();
    _lastKey = done.future;
    try {
      final answer = await handler(message);
      await before;
      SwiftHostBinding.library?.flushTextInput();
      return answer;
    } finally {
      // The answer is posted to the looper after this function; what is posted a turn later comes behind it.
      Timer.run(() => Timer.run(done.complete));
    }
  }

  @override
  // ignore: deprecated_member_use
  Future<void> handlePlatformMessage(String channel, ByteData? data, PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _flutter.handlePlatformMessage(channel, data, callback);
}

/// The value Swift gives the focused field.
typedef FieldWrite = void Function(String text, int selectionStart, int selectionEnd, {required bool fromApp});

/// Connects this isolate to the Swift library's view graph. One per isolate.
class SwiftHost extends ChangeNotifier with WidgetsBindingObserver {
  SwiftHost._(this.native, ImageCatalog images) : scene = Scene(images: images) {
    scene.onImageError = _imageFailed;
  }

  final NativeLibrary native;
  final Scene scene;
  final fieldWriters = <int, FieldWrite>{};
  int session = 0;

  /// The time spent in calls to Swift and in applying their results, and the second part alone.
  final callTime = Stopwatch(), applyTime = Stopwatch();

  late final RawReceivePort _port;
  late final NativeCallable<MeasureNative> _measure;
  Timer? _timer;
  double _timerDue = double.infinity;
  int _phase = 0, _sequence = 0;
  bool _isCalling = false, _isApplying = false, _isClosed = false;
  final _waiting = Queue<void Function()>();

  /// Checks the threads and shows a scene of the library. Throws if Swift cannot run here. `images`: what `Image("name")` finds.
  static SwiftHost attach(NativeLibrary native, {int scene = 0, ImageCatalog images = ImageCatalog.empty}) {
    SwiftHostBinding.ensureInitialized();
    final threads = native.checkThreads();
    if (threads != 3) {
      throw SwiftHostException(
        'Swift needs the process\'s main thread and Flutter\'s UI thread to be the same (check $threads, not 3). Use a Flutter version with '
        'merged threads and do not turn them off.',
      );
    }
    // One view graph per isolate: a new one ends the one before.
    SwiftHostBinding.host?.close();
    final host = SwiftHost._(native, images);
    host._attach(scene);
    return host;
  }

  void _attach(int scene) {
    final binding = WidgetsBinding.instance;
    _port = RawReceivePort((Object? _) => drain());
    _measure = NativeCallable<MeasureNative>.isolateLocal(measureText, exceptionalReturn: 2);
    _phase = _phaseOf(binding.lifecycleState);
    final view = binding.platformDispatcher.views.first, info = allocate<AttachInfo>(sizeOf<AttachInfo>());
    final list = this.scene.images.encode(), images = allocate<Uint8>(list.length);
    images.asTypedList(list.length).setAll(0, list);
    this.scene.pixelRatio = view.devicePixelRatio;
    info.ref
      ..abiVersion = abiVersion
      ..scene = scene
      ..post = NativeApi.postCObject.cast()
      ..port = _port.sendPort.nativePort
      ..measure = _measure.nativeFunction
      ..width = view.physicalSize.width / view.devicePixelRatio
      ..height = view.physicalSize.height / view.devicePixelRatio
      ..pixelRatio = view.devicePixelRatio
      ..time = native.monotonicTime()
      ..phase = _phase
      ..engine = binding.platformDispatcher.engineId ?? 0
      ..images = images
      ..imagesLength = list.length;
    try {
      _call(() => native.attach(info));
    } catch (_) {
      _isClosed = true;
      _timer?.cancel();
      // Swift has attached, but its first scene cannot be shown.
      if (session != 0) native.detach(session);
      _port.close();
      _measure.close();
      this.scene.dispose();
      rethrow;
    } finally {
      free(info);
      free(images);
    }
    // Only now it is known that the library has this version of the interface.
    SwiftHostBinding.library = native;
    SwiftHostBinding.host = this;
    binding.addObserver(this);
    binding.scheduleFrame();
  }

  /// Ends the session. Swift stops first; only then may the functions it had go away.
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    native.detach(session);
    if (SwiftHostBinding.host == this) SwiftHostBinding.host = null;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _port.close();
    _measure.close();
    scene.dispose();
  }

  void _show() {
    scene.changed();
    notifyListeners();
  }

  void _imageFailed(String name, Object error) {
    native.log('error: the picture $name cannot be loaded: $error');
    _report('image $name');
  }

  /// What this package cannot show or do, for the banner. Each name once.
  void _report(String name) {
    if (_isClosed || scene.reports.contains(name)) return;
    scene.reports.add(name);
    _show();
  }

  Future<void> _perform(ServiceRequest request) async {
    try {
      if (await request.perform()) return;
      if (!scene.reports.contains(request.name)) native.log('unsupported ${request.name} on ${defaultTargetPlatform.name}');
      _report(request.name);
    } catch (error) {
      native.log('error: ${request.name}: $error');
    }
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }

  // MARK: Calls

  /// Every call to Swift goes through here. What Flutter reports while a batch is applied waits until it is (plan, rule 10).
  void _call(Pointer<NativeRecord> Function() body) {
    if (_isClosed) return;
    if (_isCalling || _isApplying) {
      _waiting.add(() => _call(body));
      return;
    }
    _isCalling = true;
    callTime.start();
    final Pointer<NativeRecord> record;
    try {
      record = body();
    } finally {
      _isCalling = false;
      callTime.stop();
    }
    if (record == nullptr) throw SwiftHostException('The Swift library refused to attach: no scene, or another version of the interface');
    _isApplying = true;
    callTime.start();
    applyTime.start();
    try {
      _apply(record.ref);
    } finally {
      _isApplying = false;
      callTime.stop();
      applyTime.stop();
    }
    while (_waiting.isNotEmpty && !_isCalling && !_isApplying) {
      _waiting.removeFirst()();
    }
  }

  void _apply(NativeRecord record) {
    if (session == 0) session = record.session;
    if (record.session != session) {
      // Another engine's session has replaced this one. Nothing happened in Swift.
      native.log('session $session has ended, ${record.session} is there now');
      close();
      return;
    }
    // Everything first: a listener may end this session or attach another, and Swift uses the memory again.
    final batch = record.batchLength > 0 ? Uint8List.fromList(record.batch.asTypedList(record.batchLength)) : null;
    final text = record.flags & 2 != 0 ? decodeText(record.text.asTypedList(record.textLength)) : null;
    final node = record.textNode, start = record.selectionStart, end = record.selectionEnd, isFromApp = record.textOrigin == 1;
    if (record.flags & 1 != 0) WidgetsBinding.instance.scheduleFrame();
    _arm(record.deadline);
    if (batch != null) {
      scene.apply(batch);
      _show();
      final requests = [...scene.services];
      scene.services.clear();
      requests.forEach(_perform);
    }
    if (text != null && !_isClosed) fieldWriters[node]?.call(text, start, end, fromApp: isFromApp);
  }

  /// Calls Swift when its next run loop timer is due. An earlier timer that is armed stays.
  void _arm(double deadline) {
    if (deadline < 0) {
      _timer?.cancel();
      _timer = null;
      _timerDue = double.infinity;
      return;
    }
    final due = native.monotonicTime() + deadline;
    if (_timer != null && (due - _timerDue).abs() < 0.0005) return;
    _timer?.cancel();
    _timerDue = due;
    _timer = Timer(Duration(microseconds: (deadline * 1e6).ceil()), () {
      _timer = null;
      _timerDue = double.infinity;
      _call(() => native.timers(session));
    });
  }

  /// For tests that look at a start.
  VoidCallback? onFrameStart;

  /// Tests have a binding of their own, which does not call it.
  @visibleForTesting
  void frame() => _frame();

  void _frame() {
    onFrameStart?.call();
    final view = WidgetsBinding.instance.platformDispatcher.views.first, ratio = view.devicePixelRatio;
    var time = WidgetsBinding.instance.currentSystemFrameTimeStamp.inMicroseconds / 1e6;
    // Flutter's first frame has no vsync and so no timestamp.
    final now = native.monotonicTime();
    if (now - time > 0.1) time = now;
    scene.pixelRatio = ratio;
    void step() => _call(() => native.frame(session, time, view.physicalSize.width / ratio, view.physicalSize.height / ratio, ratio));
    final hasMoved = _sendScrolls();
    step();
    _anchorScrolls(step);
    // Often no batch comes, because the same rows are only somewhere else.
    if (hasMoved && !_isClosed) _show();
  }

  void drain() => _call(() => native.drain(session));

  /// A function of the app's own library that returns a record (`callFromDart` in Swift).
  void perform(SessionCall function) => _call(() => function(session));

  void send(HostEvent event, int node, [double a = 0, double b = 0, double c = 0]) =>
      _call(() => native.event(session, node, event.index + 1, a, b, c, nullptr, 0));

  final _moved = <SceneNode>{}, _phases = <SceneNode, int>{};

  /// Flutter has moved the content of a scroll view. Swift hears it at the start of the next frame, once for all touches until then.
  void scrolled(SceneNode node, Offset offset) {
    node.scrollOffset = offset;
    _moved.add(node);
    WidgetsBinding.instance.scheduleFrame();
  }

  /// The same for what the content does (Session.Event.scrollPhase). It can change during Flutter's layout, when Swift must not be called.
  void scrollPhase(SceneNode node, int phase) {
    if (phase == 0 && !node.isMoving && !_phases.containsKey(node)) return;
    node.isMoving = phase != 0;
    _phases[node] = phase;
    WidgetsBinding.instance.scheduleFrame();
  }

  void _sendOffset(SceneNode node) => send(HostEvent.scrolled, node.id, node.scrollOffset.dx, node.scrollOffset.dy, node.scrollRequest.toDouble());

  /// Before Swift's step, so that it lays out the rows that this frame shows. Returns whether something has moved.
  bool _sendScrolls() {
    bool isInScene(SceneNode node) => identical(scene.nodes[node.id], node);
    final moved = _moved.where(isInScene).toList(), phases = {..._phases}..removeWhere((node, _) => !isInScene(node));
    _moved.clear();
    _phases.clear();
    moved.forEach(_sendOffset);
    phases.forEach((node, phase) => send(HostEvent.scrollPhase, node.id, phase.toDouble()));
    return moved.isNotEmpty;
  }

  /// Scroll views that do not start at the top. Rows get their sizes when they are laid out, so the end of the content can move once more.
  void _anchorScrolls(void Function() step) {
    for (var pass = 0; pass < 3; pass++) {
      final moved = scene.scrolls.where((node) => node.anchor()).toList();
      if (moved.isEmpty) break;
      moved.forEach(_sendOffset);
      step();
    }
    for (final node in scene.scrolls) {
      if (node.hasScrollSizes) node.isAnchored = true;
    }
  }

  void sendEdit(int node, TextEditingValue value) {
    final bytes = utf8.encode(value.text), selection = value.selection;
    _call(() {
      final text = allocate<Uint8>(bytes.length);
      text.asTypedList(bytes.length).setAll(0, bytes);
      try {
        return native.edit(session, node, ++_sequence, text, bytes.length, selection.start, selection.end, value.composing.isValid && !value.composing.isCollapsed ? 1 : 0);
      } finally {
        free(text);
      }
    });
  }

  // MARK: Lifecycle

  static int _phaseOf(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.inactive => 1,
    AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached => 2,
    AppLifecycleState.resumed || null => 0,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      close();
      return;
    }
    final phase = _phaseOf(state);
    if (phase == _phase) return;
    _phase = phase;
    _call(() => native.phase(session, phase));
  }
}
