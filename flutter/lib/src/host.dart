import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, visibleForTesting;
import 'package:flutter/services.dart' hide Size;
import 'package:flutter/widgets.dart';

import 'image.dart';
import 'native.dart';
import 'scene.dart';
import 'services.dart';
import 'system_gestures.dart';
import 'text.dart';
import 'transfer.dart';

/// What Swift may be told about a node (Session.Event).
enum HostEvent {
  primary, submit, focusGained, focusLost, pressed, setBool, setDouble, scrolled, scrollPhase, accessibilityAction, displayCorner, localDrop, hover,
  pointerSample, stylusPose,
}

/// A snapshot of Dart-held resources. The shared counts are for this isolate.
/// Flutter text and image caches, GPU caches and buffers borrowed from Swift
/// have lifetimes outside the host's accounting.
/// FFI bytes are allocator requests from the package. They exclude allocator
/// overhead, callback trampolines and app calls to [allocate] and [free].
typedef SwiftHostMetrics = ({
  int sceneNodes,
  int textLayouts,
  int sharedTextLayouts,
  int semanticsNodes,
  int images,
  int ffiBuffers,
  int ffiBytes,
  int sharedFfiBuffers,
  int sharedFfiBytes,
  int pictures,
});

/// Flutter's binding, with two changes: Swift's step runs in the frame before widgets are built, and messages for the input method go
/// there by a direct call.
class SwiftHostBinding extends WidgetsFlutterBinding {
  SwiftHostBinding._() { _startListening(); }
  static SwiftHost? host;
  static NativeLibrary? library;
  static bool _isCreated = false;
  static _StartupLinks? _startup;

  static void _startListening() {
    if (_startup != null || defaultTargetPlatform != TargetPlatform.android) return;
    final links = _startup = _StartupLinks();
    WidgetsBinding.instance.addObserver(links);
  }

  static _StartupLinks? _takeLinks() {
    final links = _startup;
    if (links != null) WidgetsBinding.instance.removeObserver(links);
    _startup = null;
    return links;
  }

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
  static void acceptTestBinding() {
    _isCreated = true;
    _takeLinks();
    _startListening();
  }

  /// After all tickers, so scroll offsets are final; before the build, so real widgets appear in the same frame (plan, rule 7).
  @override
  void drawFrame() {
    host?._frame();
    super.drawFrame();
    if (sendFramesToEngine) host?.frameSubmitted();
  }

  @override
  BinaryMessenger createBinaryMessenger() => _DirectTextMessenger(super.createBinaryMessenger());
}

// Android can push a new URI while main() still awaits assets or native setup.
// Leave the route available to an embedding's own router until a standalone
// SwiftView takes ownership. An embedded SwiftView discards the buffer.
class _StartupLinks with WidgetsBindingObserver {
  final links = <String>[];

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    if (routeInformation.uri.hasScheme) links.add(routeInformation.uri.toString());
    return false;
  }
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

typedef _Metrics = ({
  Size size,
  double pixelRatio,
  double fontScale,
  EdgeInsets container,
  EdgeInsets keyboard,
  bool isDark,
  bool isRtl,
  double? displayCorner,
});

void _writeMetrics(NativeViewMetrics target, _Metrics metrics) {
  void edges(NativeInsets output, EdgeInsets value) {
    output
      ..top = value.top
      ..left = value.left
      ..bottom = value.bottom
      ..right = value.right;
  }
  target
    ..width = metrics.size.width
    ..height = metrics.size.height
    ..pixelRatio = metrics.pixelRatio
    ..fontScale = metrics.fontScale
    ..isDark = metrics.isDark ? 1 : 0
    ..isRtl = metrics.isRtl ? 1 : 0;
  edges(target.container, metrics.container);
  edges(target.keyboard, metrics.keyboard);
}

/// WorkManager entry point for a process without a live Swift UI session.
@pragma('vm:entry-point')
void swiftBackgroundMain(List<String> arguments) {
  SwiftHostBinding.ensureInitialized();
  final native = NativeLibrary.open(arguments[0]);
  final setup = native.library.lookupFunction<Void Function(), void Function()>(arguments[1]);
  SwiftHost.attachBackground(native, setup, int.parse(arguments[2]));
}

/// Connects this isolate to the Swift library's view graph. One per isolate.
class SwiftHost extends ChangeNotifier with WidgetsBindingObserver {
  SwiftHost._(this.native, ImageCatalog images, {bool background = false, ScreenReply? screenReply})
      : _background = background, scene = Scene(images: images, screenReply: screenReply) {
    scene.onImageError = _imageFailed;
    scene.onProjectionError = scene.onNumericTextError = scene.onDrawingError = _reportRenderingIssue;
  }

  final NativeLibrary native;
  final bool _background;
  static const _tasks = MethodChannel('dev.swift_host/tasks');
  final Scene scene;
  late final transfers = TransferController(this);
  late final systemGestures = SystemGestureExclusions((message) {
    if (_isClosed || scene.reports.contains(message)) return;
    scene.reports.add(message);
    _reportRenderingIssue(message);
  });
  final fieldWriters = <int, FieldWrite>{};
  int? focusedNode;
  bool _listeningForKeys = false;
  int session = 0;

  /// The time spent in calls to Swift and in applying their results, and the second part alone.
  final callTime = Stopwatch(), applyTime = Stopwatch();

  final _buffers = NativeBuffers();

  /// Samples resources without triggering layout, image loads or semantics.
  /// Available in release builds. Scene nodes include the synthetic root.
  /// Text layouts include cached rows and glyphs. Image and picture counts
  /// refer to live Dart handles, and semantics to assembled SwiftView trees.
  /// Flutter-owned paint recordings outside retained host layers are excluded.
  SwiftHostMetrics get debugMetrics {
    final live = scene.liveResources();
    return (
      sceneNodes: scene.nodes.length,
      textLayouts: live.paragraphs.length,
      sharedTextLayouts: sharedMeasureLayouts,
      semanticsNodes: live.semantics.length,
      images: live.images.length + live.dragImages,
      ffiBuffers: _buffers.count,
      ffiBytes: _buffers.bytes,
      sharedFfiBuffers: libraryBuffers.count,
      sharedFfiBytes: libraryBuffers.bytes,
      pictures: live.pictures.length + live.dragPictures,
    );
  }

  late final RawReceivePort _port;
  late final NativeCallable<MeasureNative> _measure;
  late final Pointer<NativeViewMetrics> _frameMetrics;
  late _Metrics _metrics;
  double? _sentDisplayCorner;
  bool _hasView = false, _canGoBack = false;
  bool _previewingBack = false;
  final _standaloneViews = <Object>{};
  _StartupLinks? _startup;
  bool get _standalone => _standaloneViews.isNotEmpty;
  bool get canGoBack => _canGoBack;
  Timer? _timer;
  double _timerDue = double.infinity;
  int _phase = 0, _sequence = 0;
  bool _isCalling = false, _isApplying = false, _isClosed = false;
  final _waiting = Queue<void Function()>();

  /// Checks the threads and shows a scene of the library. Throws if Swift cannot run here. `images`: what `Image("name")` finds.
  static SwiftHost attach(
    NativeLibrary native, {
    int scene = 0,
    ImageCatalog images = ImageCatalog.empty,
    ScreenReply? screenReply,
    Pointer<NativeRecord> Function(Pointer<AttachInfo>)? attachScreen,
  }) {
    SwiftHostBinding.ensureInitialized();
    _checkThreads(native);
    // One view graph per isolate: a new one ends the one before.
    SwiftHostBinding.host?.close();
    final host = SwiftHost._(native, images, screenReply: screenReply);
    host._attach(scene, attachScreen: attachScreen);
    return host;
  }

  @visibleForTesting
  static SwiftHost? attachBackground(NativeLibrary native, void Function() setup, int scene) {
    _checkThreads(native);
    // The foreground engine can win while the cold isolate starts up. Do not
    // run setup, close a session or yield to the event loop before the claim.
    final engine = WidgetsBinding.instance.platformDispatcher.engineId ?? 0;
    if (SwiftHostBinding.host != null || !native.backgroundAvailable(engine)) return null;
    setup();
    final host = SwiftHost._(native, ImageCatalog.empty, background: true);
    host._attach(scene);
    return host;
  }

  static void _checkThreads(NativeLibrary native) {
    final threads = native.checkThreads();
    if (threads != 3) {
      throw SwiftHostException(
        'Swift needs the process\'s main thread and Flutter\'s UI thread to be the same (check $threads, not 3). Use a Flutter version with '
        'merged threads and do not turn them off.',
      );
    }
  }

  void _attach(int scene, {Pointer<NativeRecord> Function(Pointer<AttachInfo>)? attachScreen}) {
    final binding = WidgetsBinding.instance;
    _port = RawReceivePort((Object? _) => drain());
    _measure = NativeCallable<MeasureNative>.isolateLocal(measureText, exceptionalReturn: 2);
    _phase = _background ? 2 : _phaseOf(binding.lifecycleState);
    final info = _buffers.reserve<AttachInfo>(sizeOf<AttachInfo>());
    _frameMetrics = _buffers.reserve<NativeViewMetrics>(sizeOf<NativeViewMetrics>());
    if (_background) {
      _metrics = (
        size: Size.zero, pixelRatio: 1, fontScale: 1, container: EdgeInsets.zero,
        keyboard: EdgeInsets.zero, isDark: false, isRtl: platformDirection == TextDirection.rtl, displayCorner: null,
      );
    } else {
      _useWindow();
    }
    this.scene.textDirection = platformDirection;
    _writeMetrics(info.ref.metrics, _metrics);
    final list = this.scene.images.encode(), images = _buffers.reserve<Uint8>(list.length);
    images.asTypedList(list.length).setAll(0, list);
    this.scene.pixelRatio = _metrics.pixelRatio;
    info.ref
      ..abiVersion = abiVersion
      ..scene = scene
      ..post = NativeApi.postCObject.cast()
      ..port = _port.sendPort.nativePort
      ..measure = _measure.nativeFunction
      ..time = native.monotonicTime()
      ..phase = _background ? 3 : _phase
      ..engine = binding.platformDispatcher.engineId ?? 0
      ..images = images
      ..imagesLength = list.length;
    try {
      _call(() => attachScreen == null ? native.attach(info) : attachScreen(info));
    } catch (_) {
      _isClosed = true;
      _timer?.cancel();
      // Swift has attached, but its first scene cannot be shown.
      if (session != 0) native.detach(session);
      _port.close();
      _measure.close();
      _buffers.release(_frameMetrics, sizeOf<NativeViewMetrics>());
      this.scene.dispose();
      rethrow;
    } finally {
      _buffers.release(info, sizeOf<AttachInfo>());
      _buffers.release(images, list.length);
    }
    // Only now it is known that the library has this version of the interface.
    SwiftHostBinding.library = native;
    SwiftHostBinding.host = this;
    _startup = SwiftHostBinding._takeLinks();
    if (_background) {
      _tasks.setMethodCallHandler((call) async {
        if (call.method != 'shutdown') throw MissingPluginException();
        close();
        return null;
      });
      didChangeLocales(binding.platformDispatcher.locales);
      return;
    }
    transfers.attach();
    systemGestures.attach();
    systemGestures.setActive(_phase == 0);
    binding.addObserver(this);
    didChangeLocales(binding.platformDispatcher.locales);
    final initial = binding.platformDispatcher.defaultRouteName;
    if (defaultTargetPlatform != TargetPlatform.android && Uri.tryParse(initial)?.hasScheme == true) openURL(initial);
    binding.scheduleFrame();
  }

  /// Ends the session. Swift stops first; only then may the functions it had go away.
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    scene.screenReply = null;
    if (_standalone) {
      _standaloneViews.clear();
      _advertiseBack();
    }
    if (_background) {
      _tasks.setMethodCallHandler(null);
    } else {
      transfers.close();
      systemGestures.close();
    }
    native.detach(session);
    if (SwiftHostBinding.host == this) {
      SwiftHostBinding.host = null;
      SwiftHostBinding.library = null;
    }
    if (!_background) WidgetsBinding.instance.removeObserver(this);
    if (_listeningForKeys) FocusManager.instance.removeEarlyKeyEventHandler(_key);
    _timer?.cancel();
    _port.close();
    _measure.close();
    _buffers.release(_frameMetrics, sizeOf<NativeViewMetrics>());
    scene.dispose();
  }

  void _show() {
    scene.changed();
    notifyListeners();
  }

  // Before SwiftView has a layout, the window supplies the initial values.
  TextDirection get platformDirection {
    final language = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return const {'ar', 'fa', 'he', 'ps', 'sd', 'ur'}.contains(language) ? TextDirection.rtl : TextDirection.ltr;
  }

  void _useWindow() {
    final query = MediaQueryData.fromView(WidgetsBinding.instance.platformDispatcher.views.first);
    _metrics = _readMetrics(query, Offset.zero & query.size, platformDirection);
  }

  _Metrics _readMetrics(MediaQueryData query, Rect bounds, TextDirection direction) {
    EdgeInsets overlap(EdgeInsets edges) => EdgeInsets.fromLTRB(
      (edges.left - bounds.left).clamp(0.0, bounds.width),
      (edges.top - bounds.top).clamp(0.0, bounds.height),
      (bounds.right - query.size.width + edges.right).clamp(0.0, bounds.width),
      (bounds.bottom - query.size.height + edges.bottom).clamp(0.0, bounds.height),
    );
    final corners = query.displayCornerRadii;
    return (
      displayCorner: corners == null || bounds != (Offset.zero & query.size)
          ? null
          : math.min(corners.bottomLeft.x, corners.bottomRight.x),
      size: bounds.size,
      pixelRatio: query.devicePixelRatio,
      fontScale: query.textScaler.scale(17) / 17,
      container: overlap(query.viewPadding),
      keyboard: overlap(query.viewInsets),
      isDark: query.platformBrightness == Brightness.dark,
      isRtl: direction == TextDirection.rtl,
    );
  }

  /// A SwiftView can move without a change to the window. Never call Swift in Flutter's paint.
  void updateView(MediaQueryData query, Rect bounds, TextDirection direction) {
    if (_isClosed) return;
    _hasView = true;
    transfers.origin = bounds.topLeft;
    final next = _readMetrics(query, bounds, direction);
    if (_metrics == next) return;
    _metrics = next;
    WidgetsBinding.instance.scheduleFrame();
  }

  /// A route supplies its own PopScope. A bare SwiftView must tell Android itself.
  void setStandaloneView(bool standalone, {Object? owner}) {
    if (_isClosed) return;
    // A replacement can mount before the previous view is disposed.
    final wasStandalone = _standalone;
    final view = owner ?? this;
    if (standalone) {
      _standaloneViews.add(view);
    } else {
      _standaloneViews.remove(view);
    }
    if (!_standalone) handleCancelBackGesture();
    final startup = _startup;
    if (startup != null) {
      _startup = null;
      if (standalone) {
        // setStandaloneView runs during build. Wait until that frame has
        // installed the handlers, before calling into the app.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_isClosed || !_standalone) return;
          final initial = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
          if (Uri.tryParse(initial)?.hasScheme == true) _textEvent(-71, 0, 1, 0, 0, initial);
          for (final link in startup.links) {
            openURL(link);
          }
        });
      }
    }
    if (_standalone != wasStandalone) {
      _advertiseBack();
      _ensureKeyFocus();
    }
  }

  // FocusManager discards even early key events without a primary focus.
  // A bare SwiftView can have window commands and no focusable controls.
  void _ensureKeyFocus() {
    if (_standalone && _listeningForKeys && FocusManager.instance.primaryFocus == null) {
      FocusManager.instance.rootScope.requestFocus();
    }
  }

  void _advertiseBack() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(SystemNavigator.setFrameworkHandlesBack(_standalone && _canGoBack));
    }
  }

  bool handleBack() {
    handleCancelBackGesture();
    return _canGoBack && _call(() => native.back(session));
  }

  // Route-owned views stay with Navigator and PopScope. Buttons, modals and
  // actions without a live preview use the ordinary didPopRoute callback.
  bool _preview(int phase, [PredictiveBackEvent? event]) => _call(() => native.event(
    session, 0, -74, phase.toDouble(), event?.progress ?? 0,
    event?.swipeEdge == SwipeEdge.right ? 1 : 0, nullptr, 0,
  ));

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (!_standalone || !_canGoBack || backEvent.isButtonEvent || _isCalling || _isApplying) return false;
    return _previewingBack = _preview(0, backEvent);
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (_previewingBack) _preview(1, backEvent);
  }

  @override
  void handleCancelBackGesture() {
    if (!_previewingBack) return;
    _previewingBack = false;
    _preview(2);
  }

  @override
  void handleCommitBackGesture() {
    if (!_previewingBack) return;
    _previewingBack = false;
    _preview(3);
  }

  @override
  Future<bool> didPopRoute() async => _standalone && handleBack();

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    final startup = _startup;
    if (startup != null) return startup.didPushRouteInformation(routeInformation);
    return _standalone && openURL(routeInformation.uri.toString());
  }

  /// For an embedding that receives links itself, including a Windows protocol launch.
  bool openURL(String url) {
    if (_isClosed || Uri.tryParse(url)?.hasScheme != true) return false;
    _textEvent(-71, 0, 0, 0, 0, url);
    return true;
  }

  static final _specialKeys = {
    LogicalKeyboardKey.enter: 13,
    LogicalKeyboardKey.numpadEnter: 13,
    LogicalKeyboardKey.escape: 27,
    LogicalKeyboardKey.backspace: 8,
    LogicalKeyboardKey.delete: 127,
    LogicalKeyboardKey.tab: 9,
    LogicalKeyboardKey.space: 32,
    LogicalKeyboardKey.arrowUp: 0xf700,
    LogicalKeyboardKey.arrowDown: 0xf701,
    LogicalKeyboardKey.arrowLeft: 0xf702,
    LogicalKeyboardKey.arrowRight: 0xf703,
    LogicalKeyboardKey.home: 0xf729,
    LogicalKeyboardKey.end: 0xf72b,
    LogicalKeyboardKey.pageUp: 0xf72c,
    LogicalKeyboardKey.pageDown: 0xf72d,
    LogicalKeyboardKey.clear: 0xf739,
  };

  // Use the same command/control mapping for keys and pointer samples.
  int get eventModifiers {
    final keyboard = HardwareKeyboard.instance;
    final apple = defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS;
    return (keyboard.isShiftPressed ? 1 : 0) |
        (keyboard.isAltPressed ? 4 : 0) |
        (keyboard.isControlPressed ? (apple ? 2 : 8) : 0) |
        (keyboard.isMetaPressed ? (apple ? 8 : 2) : 0);
  }

  KeyEventResult _key(KeyEvent event) {
    const ignored = KeyEventResult.ignored;
    if (_isClosed || (!_standalone && focusedNode == null)) return ignored;
    final key = event.logicalKey;
    final scalar = _specialKeys[key] ?? (key.keyLabel.runes.length == 1 ? key.keyLabel.toLowerCase().runes.first : null);
    final modifiers = eventModifiers;
    final phase = event is KeyUpEvent ? 4 : event is KeyRepeatEvent ? 2 : 1;
    // Standalone modifiers (including synthetic releases on a focus change) carry flags only.
    if (scalar == null || event.synthesized) {
      _textEvent(-70, 0, -1, modifiers.toDouble(), phase.toDouble(), '');
      return ignored;
    }
    final handled = _textEvent(-70, focusedNode ?? 0, scalar.toDouble(), modifiers.toDouble(), phase.toDouble(), event.character ?? '');
    return handled ? KeyEventResult.handled : ignored;
  }

  void updateScreen(String json) => _textEvent(-76, 0, 0, 0, 0, json);

  bool transferEvent(int phase, int node, Offset point, String data) =>
      _textEvent(-75, node, phase.toDouble(), point.dx, point.dy, data);

  bool _textEvent(int type, int node, double a, double b, double c, String text) => _call(() {
    final bytes = utf8.encode(text);
    final data = _buffers.reserve<Uint8>(bytes.length);
    try {
      data.asTypedList(bytes.length).setAll(0, bytes);
      return native.event(session, node, type, a, b, c, data, bytes.length);
    } finally {
      _buffers.release(data, bytes.length);
    }
  });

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

  void _reportRenderingIssue(String message) {
    native.log('unsupported $message');
    // Layout errors can surface during painting or semantics.
    scheduleMicrotask(() {
      if (!_isClosed) notifyListeners();
    });
  }

  Future<void> _perform(ServiceRequest request) async {
    try {
      if (await request.perform(this)) return;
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
  bool _call(Pointer<NativeRecord> Function() body) {
    if (_isClosed) return false;
    if (_isCalling || _isApplying) {
      _waiting.add(() => _call(body));
      return false;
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
    // The synchronous answers for back (8), a hardware key (16) and a drag (64).
    final handled = record.ref.flags & (8 | 16 | 64) != 0 && record.ref.session == session;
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
    return handled;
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
    final canGoBack = record.flags & 4 != 0;
    final backChanged = canGoBack != _canGoBack;
    _canGoBack = canGoBack;
    if (backChanged && _standalone) _advertiseBack();
    if (record.flags & 32 != 0) _reportSubmission = true;
    if (!_background && record.flags & 1 != 0) WidgetsBinding.instance.scheduleFrame();
    _arm(record.deadline);
    if (batch != null) {
      scene.apply(batch);
      if (_listeningForKeys != scene.keyHandlers.isNotEmpty) {
        _listeningForKeys = scene.keyHandlers.isNotEmpty;
        if (_listeningForKeys) {
          FocusManager.instance.addEarlyKeyEventHandler(_key);
          _ensureKeyFocus();
        } else {
          FocusManager.instance.removeEarlyKeyEventHandler(_key);
        }
      }
      if (scene.onlySheetMotion && !backChanged) {
        scene.sheetMotion.value++;
      } else {
        // Scene.apply already invalidated any affected reader stops.
        notifyListeners();
      }
      // A listener may have replaced this session while applying the batch.
      if (_isClosed) return;
      final requests = [...scene.services];
      scene.services.clear();
      requests.forEach(_perform);
    } else if (backChanged) {
      notifyListeners();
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

  bool _reportSubmission = false;

  // FrameTiming callbacks arrive in batches, too late to drive an entrance.
  // At submission we know which vsyncs predate the completed UI work.
  @visibleForTesting
  void frameSubmitted() {
    if (_isClosed || _background) return;
    systemGestures.update(scene);
    if (!_reportSubmission) return;
    _reportSubmission = false;
    final rate = WidgetsBinding.instance.platformDispatcher.views.first.display.refreshRate;
    _call(() => native.event(session, 0, -73, native.monotonicTime(), 1 / (rate > 0 ? rate : 60), 0, nullptr, 0));
  }

  void _frame() {
    if (_background) return;
    onFrameStart?.call();
    if (_isClosed) return;
    if (!_hasView) _useWindow();
    var time = WidgetsBinding.instance.currentSystemFrameTimeStamp.inMicroseconds / 1e6;
    // Flutter's first frame has no vsync and so no timestamp.
    final now = native.monotonicTime();
    if (now - time > 0.1) time = now;
    scene.pixelRatio = _metrics.pixelRatio;
    final direction = _metrics.isRtl ? TextDirection.rtl : TextDirection.ltr;
    final directionChanged = scene.textDirection != direction;
    scene.textDirection = direction;
    // Send only changes, before layout. A missing radius is distinct from zero.
    if (_sentDisplayCorner != _metrics.displayCorner) {
      _sentDisplayCorner = _metrics.displayCorner;
      send(HostEvent.displayCorner, 0, _sentDisplayCorner ?? -1);
    }
    // A reply above or during scrolling can close the host and free its metrics.
    void step() => _call(() {
      _writeMetrics(_frameMetrics.ref, _metrics);
      return native.frame(session, time, _frameMetrics);
    });
    final hasMoved = _sendScrolls();
    step();
    _anchorScrolls(step);
    // Often no batch comes, because the same rows are only somewhere else.
    if ((hasMoved || directionChanged) && !_isClosed) _show();
  }

  void drain() => _call(() => native.drain(session));

  /// A function of the app's own library that returns a record (`callFromDart` in Swift).
  void perform(SessionCall function) => _call(() => function(session));

  bool send(HostEvent event, int node, [double a = 0, double b = 0, double c = 0]) =>
      _call(() => native.event(session, node, event.index + 1, a, b, c, nullptr, 0));

  void setSpokenDragSource(int? source) {
    if (scene.spokenDragSource == source) return;
    scene.spokenDragSource = source;
    _show();
  }

  final _moved = <SceneNode>{};
  final _phases = <({SceneNode node, int phase, Offset? offset, int request})>[];
  final _releases = <SceneNode, (int, double, double, double)>{};

  /// A drag can end during layout. Ask Swift where to settle after sending
  /// the last offset, and discard a release superseded by a new request.
  void releaseScroll(SceneNode node, double event, [double target = 0, double velocity = 0]) {
    _releases[node] = (node.scrollRequest, event, target, velocity);
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Flutter has moved the content of a scroll view. Swift hears it at the start of the next frame, once for all touches until then.
  void scrolled(SceneNode node, Offset offset) {
    node.scrollOffset = offset;
    _moved.add(node);
    WidgetsBinding.instance.scheduleFrame();
  }

  /// The same for what the content does (Session.Event.scrollPhase). It can change during Flutter's layout, when Swift must not be called.
  void scrollPhase(SceneNode node, int phase) {
    if (phase == 1 || phase == 2) _releases.remove(node);
    if (phase == 0 && !node.isMoving) return;
    node.isMoving = phase != 0;
    // Coalesce movement only within a phase. A flick can begin and end in
    // one frame, and Swift needs the offset at the start of the drag.
    final offset = _moved.remove(node) ? node.scrollOffset : null;
    _phases.add((node: node, phase: phase, offset: offset, request: node.scrollRequest));
    WidgetsBinding.instance.scheduleFrame();
  }

  void _sendOffset(SceneNode node, [Offset? offset]) {
    final position = offset ?? node.scrollOffset;
    send(HostEvent.scrolled, node.id, position.dx, position.dy, node.scrollRequest.toDouble());
  }

  /// Before Swift's step, so that it lays out the rows that this frame shows. Returns whether something has moved.
  bool _sendScrolls() {
    bool isInScene(SceneNode node) => identical(scene.nodes[node.id], node);
    final moved = _moved.where(isInScene).toList(), phases = _phases.toList();
    _moved.clear();
    _phases.clear();
    var hasMoved = moved.isNotEmpty;
    for (final entry in phases) {
      final node = entry.node;
      if (!isInScene(node) || node.scrollRequest != entry.request) continue;
      if (entry.offset != null) {
        _sendOffset(node, entry.offset);
        hasMoved = true;
      }
      send(HostEvent.scrollPhase, node.id, entry.phase.toDouble());
    }
    moved.forEach(_sendOffset);
    if (_releases.isNotEmpty) {
      final releases = {..._releases};
      _releases.clear();
      releases.forEach((node, release) {
        if (isInScene(node) && node.scrollRequest == release.$1 && node.isTouchable && !scene.isCoveredByModal(node)) {
          send(HostEvent.accessibilityAction, node.id, release.$2, release.$3, release.$4);
        }
      });
    }
    return hasMoved;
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
      final text = _buffers.reserve<Uint8>(bytes.length);
      try {
        text.asTypedList(bytes.length).setAll(0, bytes);
        return native.edit(session, node, ++_sequence, text, bytes.length, selection.start, selection.end, value.composing.isValid && !value.composing.isCollapsed ? 1 : 0);
      } finally {
        _buffers.release(text, bytes.length);
      }
    });
  }

  // MARK: Lifecycle

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (locales == null || locales.isEmpty) return;
    _textEvent(-72, 0, 0, 0, 0, locales.first.toLanguageTag());
  }

  @override
  void didChangeMetrics() {
    if (scene.hasBackGestureRequests) systemGestures.invalidate();
  }

  static int _phaseOf(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.inactive => 1,
    AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached => 2,
    AppLifecycleState.resumed || null => 0,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_background) return;
    // Windows can show and focus the window before Flutter starts listening.
    // If the first notification is hidden, Flutter has no previous state to
    // interpolate from, but the Swift scene attached as active.
    if (defaultTargetPlatform == TargetPlatform.windows && _phase == 0 && state == AppLifecycleState.hidden) {
      _setPhase(1);
    }
    _setPhase(_phaseOf(state));
  }

  void _setPhase(int phase) {
    // A retained engine can have no activity between two views. Engine death
    // disconnects the pump. Only close or replacement ends this graph.
    if (_isClosed || phase == _phase) return;
    if (phase != 0) handleCancelBackGesture();
    _phase = phase;
    if (phase == 2) transfers.hide();
    systemGestures.setActive(phase == 0);
    _call(() => native.phase(session, phase));
  }
}
