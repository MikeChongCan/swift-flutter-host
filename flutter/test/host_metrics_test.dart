import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/native.dart' show NativeInsets;
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  late FakeLibrary library;
  late SwiftHost host;
  late List<bool> advertised;

  setUp(() {
    SwiftHostBinding.acceptTestBinding();
    library = FakeLibrary(null);
    advertised = [];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') advertised.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  });

  void attach() {
    host = SwiftHost.attach(library);
    addTearDown(host.close);
  }

  testWidgets('full screen display corners distinguish square, rounded and unavailable', (tester) async {
    attach();
    const size = Size(400, 800);
    void update(BorderRadius? corners, [Size bounds = size]) {
      host.updateView(MediaQueryData(size: size, displayCornerRadii: corners), Offset.zero & bounds, TextDirection.ltr);
      host.frame();
    }
    update(BorderRadius.zero);
    update(BorderRadius.circular(64));
    update(BorderRadius.circular(64));
    update(BorderRadius.circular(64), const Size(300, 600));
    expect(library.events.where((e) => e.startsWith('displayCorner')), [
      'displayCorner 0 0.0', 'displayCorner 0 64.0', 'displayCorner 0 -1.0',
    ]);
  });

  testWidgets('the view supplies its own metrics and clips each exclusion separately', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 2;
    tester.view.viewPadding = const FakeViewPadding(top: 60, left: 10, bottom: 40, right: 20);
    addTearDown(tester.view.reset);
    EdgeInsets edges(NativeInsets e) => EdgeInsets.fromLTRB(e.left, e.top, e.right, e.bottom);
    late Size size;
    late EdgeInsets container, keyboard;
    late double scale;
    late int dark, rtl;
    library.onMetrics = (metrics) {
      size = Size(metrics.width, metrics.height);
      container = edges(metrics.container);
      keyboard = edges(metrics.keyboard);
      scale = metrics.fontScale;
      dark = metrics.isDark;
      rtl = metrics.isRtl;
    };
    attach();
    expect(size, const Size(400, 600));
    expect(container, const EdgeInsets.fromLTRB(5, 30, 10, 20));
    const query = MediaQueryData(
      size: Size(400, 600),
      devicePixelRatio: 2,
      padding: EdgeInsets.fromLTRB(5, 30, 10, 20),
      viewPadding: EdgeInsets.fromLTRB(5, 30, 10, 20),
      textScaler: TextScaler.linear(1.5),
      platformBrightness: Brightness.dark,
    );
    Future<void> show(Widget child, {MediaQueryData data = query}) async {
      await tester.pumpWidget(MediaQuery(
        data: data,
        child: Directionality(textDirection: TextDirection.rtl, child: child),
      ));
      host.frame();
    }

    await show(SwiftView(host));
    expect(container, query.viewPadding);
    expect(scale, 1.5);
    expect((dark, rtl), (1, 1));
    final style = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
    ).value;
    expect(style.statusBarIconBrightness, Brightness.light);
    expect(style.systemNavigationBarIconBrightness, isNull);
    expect(style.systemNavigationBarColor, isNull);
    await show(SafeArea(child: SwiftView(host)));
    expect(container, EdgeInsets.zero);
    expect(size, const Size(385, 550));
    await show(Center(child: SizedBox(width: 100, height: 80, child: SwiftView(host))));
    expect(size, const Size(100, 80));
    expect(container, EdgeInsets.zero);
    final withKeyboard = query.copyWith(viewInsets: const EdgeInsets.only(bottom: 180));
    await show(Column(children: [
      const SizedBox(height: 18),
      Expanded(child: SwiftView(host)),
    ]), data: withKeyboard);
    expect(container, const EdgeInsets.fromLTRB(5, 12, 10, 20));
    expect(keyboard, const EdgeInsets.only(bottom: 180));
    await show(Column(children: [
      const SizedBox(height: 50),
      Expanded(child: SwiftView(host)),
      const SizedBox(height: 100),
    ]), data: withKeyboard);
    expect(container, const EdgeInsets.fromLTRB(5, 0, 10, 0));
    expect(keyboard, const EdgeInsets.only(bottom: 80));
    await show(SwiftView(host), data: query.copyWith(platformBrightness: Brightness.light));
    expect(keyboard, EdgeInsets.zero);
    expect(dark, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a RawView reports new bounds and keyboard without phantom side insets', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    attach();
    await tester.pumpWidget(RawView(view: tester.view, child: SwiftView(host)), wrapWithView: false);
    tester.view.physicalSize = const Size(1200, 600);
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    await tester.pump();
    late List<double> metrics;
    library.onMetrics = (m) => metrics = [m.width, m.container.right, m.keyboard.right, m.keyboard.bottom];
    host.frame();
    expect(metrics, [1200, 0, 0, 180]);
  });

  testWidgets('a bare SwiftView advertises changes before a press and releases back at the root', (tester) async {
    attach();
    await tester.pumpWidget(SwiftView(host));
    expect(advertised, [false]);
    library.canGoBack = true;
    host.drain();
    expect(advertised, [false, true]);
    expect(library.events, isEmpty);
    expect(await host.didPopRoute(), isTrue);
    expect(library.events, ['back 1']);
    expect(advertised, [false, true, false]);
    expect(await host.didPopRoute(), isFalse);
    expect(library.events, ['back 1']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('predictive back follows each edge, cancels, commits once and yields at root', (tester) async {
    attach();
    await tester.pumpWidget(SwiftView(host));
    PredictiveBackEvent swipe(int edge, double value) => PredictiveBackEvent.fromMap({
      'touchOffset': [edge == 0 ? 1.0 : 399.0, 75.0], 'swipeEdge': edge, 'progress': value,
    });
    expect(host.handleStartBackGesture(swipe(0, 0)), isFalse);
    library.canGoBack = true;
    host.drain();
    expect(host.handleStartBackGesture(PredictiveBackEvent.fromMap({'swipeEdge': 0, 'progress': 0})), isFalse);
    expect(host.handleStartBackGesture(swipe(1, 0)), isTrue);
    host.handleUpdateBackGestureProgress(swipe(1, 0.3));
    host.handleCancelBackGesture();
    host.handleCommitBackGesture();
    expect(host.canGoBack, isTrue);
    expect(host.handleStartBackGesture(swipe(0, 0.1)), isTrue);
    host.handleCommitBackGesture();
    host.handleCommitBackGesture();
    expect(host.canGoBack, isFalse);
    expect(library.events, [
      'preview 0.0 0.0 1.0', 'preview 1.0 0.3 1.0', 'preview 2.0 0.0 0.0',
      'preview 0.0 0.1 0.0', 'preview 3.0 0.0 0.0',
    ]);
    expect(advertised, [false, true, false]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('replacing a bare SwiftView keeps Back with the live view', (tester) async {
    attach();
    await tester.pumpWidget(SwiftView(host, key: const ValueKey(1)));
    library.canGoBack = true;
    host.drain();
    await tester.pumpWidget(SwiftView(host, key: const ValueKey(2)));
    expect(advertised, [false, true]);
    expect(await host.didPopRoute(), isTrue);
    expect(library.events, ['back 1']);
    library.canGoBack = true;
    host.drain();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(advertised, [false, true, false, true, false]);
    expect(await host.didPopRoute(), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('minimizing an active Windows scene visits inactive exactly once even when hidden is the first event', (tester) async {
    attach();
    expect(library.attachedPhase, 0);
    for (final losesFocusFirst in [false, true]) {
      library.events.clear();
      if (losesFocusFirst) host.didChangeAppLifecycleState(AppLifecycleState.inactive);
      host.didChangeAppLifecycleState(AppLifecycleState.hidden);
      host.didChangeAppLifecycleState(AppLifecycleState.inactive);
      host.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(library.events, ['phase 1 1', 'phase 1 2', 'phase 1 1', 'phase 1 0']);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Android keeps its original phase sequence when hidden arrives first', (tester) async {
    attach();
    expect(library.attachedPhase, 0);
    for (final state in [
      AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached,
      AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed,
    ]) {
      host.didChangeAppLifecycleState(state);
    }
    expect(library.events, ['phase 1 2', 'phase 1 1', 'phase 1 0']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('leaving the activity cancels Back and ignores a late commit after resume', (tester) async {
    attach();
    await tester.pumpWidget(SwiftView(host));
    host.didChangeAppLifecycleState(AppLifecycleState.resumed);
    library.canGoBack = true;
    host.drain();
    library.events.clear();
    final swipe = PredictiveBackEvent.fromMap({'touchOffset': [2.0, 50.0], 'swipeEdge': 0, 'progress': 0.35});
    expect(host.handleStartBackGesture(swipe), isTrue);
    for (final state in [
      AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached,
      AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed,
    ]) {
      host.didChangeAppLifecycleState(state);
    }
    host.handleCommitBackGesture();
    expect(host.canGoBack, isTrue);
    expect(library.events, [
      'preview 0.0 0.35 0.0', 'preview 2.0 0.0 0.0',
      'phase 1 1', 'phase 1 2', 'phase 1 1', 'phase 1 0',
    ]);
    expect(await host.didPopRoute(), isTrue);
    expect(host.canGoBack, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the status icons follow the visible Swift bar', (tester) async {
    attach();
    await tester.pumpWidget(SwiftView(host));
    Brightness? icons() {
      final style = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      ).value;
      // A standalone host can draw its own dark navigation bar below a light view.
      expect(style.systemNavigationBarColor, isNull);
      expect(style.systemNavigationBarIconBrightness, isNull);
      expect(style.systemNavigationBarContrastEnforced, isNull);
      return style.statusBarIconBrightness;
    }
    expect(icons(), Brightness.dark);
    final writer = Writer();
    writer
      ..node(1, 2, [0, 0, 800, 44], () => writer.u32(0xFF000000))
      ..children(0, [1]);
    library.batch(writer.batch());
    host.drain();
    await tester.pump();
    expect(icons(), Brightness.light);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('an embedded SwiftView yields to its route at the Swift root', (tester) async {
    attach();
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(WidgetsApp(
      navigatorKey: key,
      color: const Color(0xFFFFFFFF),
      home: const SizedBox(),
      pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
        settings: settings,
        pageBuilder: (context, _, _) => builder(context),
      ),
    ));
    final navigator = key.currentState!;
    final route = PageRouteBuilder<void>(pageBuilder: (_, _, _) => SwiftView(host));
    navigator.push(route);
    await tester.pumpAndSettle();
    expect(route.popDisposition, RoutePopDisposition.pop);
    library.canGoBack = true;
    host.drain();
    await tester.pump();
    expect(route.popDisposition, RoutePopDisposition.doNotPop);
    expect(await host.didPopRoute(), isFalse);
    await navigator.maybePop();
    expect(library.events, ['back 1']);
    await tester.pump();
    expect(route.isCurrent, isTrue);
    expect(route.popDisposition, RoutePopDisposition.pop);
    await navigator.maybePop();
    await tester.pumpAndSettle();
    expect(route.isCurrent, isFalse);
    expect(library.events, ['back 1']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
