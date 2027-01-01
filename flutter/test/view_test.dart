import 'dart:typed_data';

import 'package:flutter/services.dart' show LogicalKeyboardKey, TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

class _NoFiles implements AssetBundle {
  const _NoFiles();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('no files');
}

void _children(Writer writer, List<int> ids) {
  writer
    ..op(4, 0)
    ..i32(ids.length);
  ids.forEach(writer.i32);
}

/// `caret`: the selection that Swift gives each field, -1 for none.
Uint8List _fields(List<int> ids, {int caret = -1, int minor = 0}) {
  final writer = Writer();
  for (final id in ids) {
    _field(writer, id, caret: caret);
    writer.op(3, id);
    for (final value in [0.0, 50.0 * id, 200.0, 40.0]) {
      writer.f32(value);
    }
  }
  _children(writer, ids);
  return writer.batch(minor: minor);
}

void _field(Writer writer, int id, {int caret = -1, String? prompt, int color = 0, bool create = true}) {
  if (create) writer.op(1, id);
  writer
    ..op(2, id)
    ..u8(3)
    ..u8(1)
    ..string(prompt == null ? 'text $id' : '')
    ..i32(caret)
    ..i32(caret)
    ..string(prompt ?? '')
    ..f32(16)
    ..u8(400 & 0xff)
    ..u8(400 >> 8);
  writer
    ..u8(0)
    ..u8(0)
    ..u8(0)
    ..u32(color)
    ..u8(1)
    ..u8(0)
    ..u8(0)
    ..u8(0);
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late FakeLibrary library;
  late SwiftHost host;
  SwiftTextFieldState field(WidgetTester tester, int id) =>
      tester.stateList<SwiftTextFieldState>(find.byType(SwiftTextField)).firstWhere((state) => state.widget.node.id == id);

  Future<void> showBatch(WidgetTester tester, Uint8List batch) async {
    library = FakeLibrary(batch);
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
  }

  testWidgets('a running standalone view follows a platform language and direction change', (tester) async {
    final platform = tester.binding.platformDispatcher;
    void choose(Locale locale) {
      platform.localeTestValue = locale;
      platform.localesTestValue = [locale];
    }

    addTearDown(platform.clearLocaleTestValue);
    addTearDown(platform.clearLocalesTestValue);
    choose(const Locale('en'));
    library = FakeLibrary(_fields([1]));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));
    await tester.pumpAndSettle();
    final editor = field(tester, 1);
    expect(Localizations.localeOf(editor.context), const Locale('en'));
    expect(Directionality.of(editor.context), TextDirection.ltr);

    choose(const Locale('ar'));
    await tester.pumpAndSettle();
    expect(library.locales.last.$2, 'ar');
    expect(field(tester, 1), same(editor));
    expect(Localizations.localeOf(editor.context), const Locale('ar'));
    expect(Directionality.of(editor.context), TextDirection.rtl);

    choose(const Locale('fr'));
    await tester.pumpAndSettle();
    expect(Directionality.of(editor.context), TextDirection.ltr);
    final render = tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;
    await tester.longPressAt(render.localToGlobal(render.getLocalRectForCaret(const TextPosition(offset: 1)).center));
    await tester.pumpAndSettle();
    expect(find.text('Copier'), findsOneWidget);
  });

  testWidgets('a retained engine can lose its activity and receive edits and insets again', (tester) async {
    await showBatch(tester, _fields([1]));
    await tester.pumpWidget(const SizedBox());
    host.didChangeAppLifecycleState(AppLifecycleState.detached);
    host.didChangeAppLifecycleState(AppLifecycleState.resumed);
    double? bottom;
    library.onMetrics = (m) => bottom = m.keyboard.bottom;
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    await tester.enterText(find.byType(EditableText), 'again');
    expect(library.edits, contains((1, 1)));
    expect(library.events, containsAllInOrder(['phase 1 2', 'phase 1 0', 'focusGained 1']));
    host.frame();
    expect(bottom, 240 / tester.view.devicePixelRatio);
  });

  testWidgets('entrances request one signal after the frame is submitted', (tester) async {
    await showBatch(tester, _fields([1]));
    library.reportSubmission = true;
    host.frame();
    expect(library.events.where((e) => e.startsWith('submitted')), isEmpty);
    host.frameSubmitted();
    host.frameSubmitted();
    final signal = library.events.where((e) => e.startsWith('submitted')).single;
    expect(signal, startsWith('submitted 1 0.0 '));
    expect(double.parse(signal.split(' ').last), greaterThan(0));
    library.reportSubmission = true;
    host.frame();
    host.close();
    host.frameSubmitted();
    expect(library.events.where((e) => e.startsWith('submitted')), hasLength(1));
  });

  testWidgets('a late frame retires only the replaced host', (tester) async {
    await showBatch(tester, _fields([1]));
    library.sessionID++; // Another isolate attached to the same Swift library.
    host.onFrameStart = host.drain;
    host.frame();
    expect(library.logs, contains('session 1 has ended, 2 is there now'));
    expect(library.events, contains('detach 1'));
    expect(library.events, isNot(contains('frame')));
    expect(SwiftHostBinding.library, isNull);
  });

  testWidgets('two views reuse the library and field ID, but start separate edit streams', (tester) async {
    library = FakeLibrary(null);
    double? bottom;
    library.onMetrics = (m) => bottom = m.keyboard.bottom;
    for (final session in [1, 2]) {
      library.batch(_fields([1]));
      host = SwiftHost.attach(library);
      addTearDown(host.close);
      library.events.clear();
      expect(library.locales.last.$1, session);
      host.didChangeLocales(const [Locale('fr', 'CA')]);
      expect(library.locales.last, (session, 'fr-CA'));
      await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
      await tester.enterText(find.byType(EditableText), 'new$session');
      await tester.pump();
      expect(library.events, contains('focusGained 1'));
      expect(library.edits.firstWhere((edit) => edit.$1 == session), (session, 1));
      expect(String.fromCharCodes(library.lastEdit), 'new$session');
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pump();
      host.frame();
      expect(bottom, 240 / tester.view.devicePixelRatio);
      tester.view.resetViewInsets();
      await tester.pumpWidget(const SizedBox());
      host.close();
    }
  });

  testWidgets('a search field offers Search and submits once', (tester) async {
    final writer = Writer();
    _field(writer, 1, prompt: 'Find');
    writer
      ..op(3, 1)
      ..f32s([0, 0, 250, 44])
      ..op(8, 1)
      ..u8(0)
      ..i32(0)
      ..i32(1 << 4)
      ..i32(0)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..f32(0)
      ..i32(0);
    _children(writer, [1]);
    await showBatch(tester, writer.batch());
    expect(tester.widget<Text>(find.text('Find')).style!.color, const Color(0xFF909094));
    final update = Writer();
    _field(update, 1, prompt: 'Find', color: 0xFFFFFFFF, create: false);
    library.batch(update.batch());
    host.drain();
    await tester.pump();
    expect(tester.widget<Text>(find.text('Find')).style!.color, const Color(0xFF6D6D6D));
    await tester.showKeyboard(find.byType(EditableText));
    expect(tester.widget<EditableText>(find.byType(EditableText)).textInputAction, TextInputAction.search);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(library.events.where((event) => event == 'submit 1'), hasLength(1));
  });

  testWidgets('the prompt follows Swift primary colors even against the platform appearance', (tester) async {
    final writer = Writer();
    _field(writer, 1, prompt: 'Notes', color: 0xFFFFFFFF);
    writer
      ..op(3, 1)
      ..f32s([0, 0, 250, 44]);
    _children(writer, [1]);
    await showBatch(tester, writer.batch(minor: 1));
    final prompt = find.text('Notes');
    expect(tester.widget<Text>(prompt).style!.color, const Color(0x4DEBEBF5));

    final update = Writer();
    _field(update, 1, prompt: 'Notes', color: 0xFF000000, create: false);
    library.batch(update.batch(minor: 1));
    host.drain();
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(platformBrightness: Brightness.dark),
      child: SwiftView(host),
    ));
    expect(tester.widget<Text>(prompt).style!.color, const Color(0x4D3C3C43));
  });

  testWidgets('a RawView supplies the editor with live metrics through SwiftView', (tester) async {
    final writer = Writer();
    _field(writer, 1, prompt: 'Notes');
    writer
      ..op(3, 1)
      ..f32s([0, 0, 250, 44]);
    _children(writer, [1]);
    library = FakeLibrary(writer.batch(minor: 1));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(RawView(view: tester.view, child: SwiftView(host)), wrapWithView: false);
    expect(find.byType(EditableText), findsOneWidget);
    expect(MediaQuery.of(tester.element(find.byType(EditableText))).size, tester.view.physicalSize / tester.view.devicePixelRatio);
  });

  testWidgets('empty fields keep their prompt on focus and follow appearance and direction', (tester) async {
    final writer = Writer();
    _field(writer, 1, prompt: 'Notes');
    writer.op(3, 1);
    for (final value in [0.0, 50.0, 200.0, 60.0]) {
      writer.f32(value);
    }
    _children(writer, [1]);
    await showBatch(tester, writer.batch());
    final prompt = find.text('Notes');
    expect(tester.widget<Text>(prompt).style!.color, const Color(0x4D3C3C43));
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(platformBrightness: Brightness.dark, textScaler: TextScaler.linear(1.5)),
      child: Directionality(textDirection: TextDirection.rtl, child: SwiftView(host)),
    ));
    final state = field(tester, 1);
    state.focus.requestFocus();
    await tester.pump();
    expect(state.focus.hasFocus, isTrue);
    expect(tester.widget<Text>(prompt).style!.color, const Color(0x4DEBEBF5));
    expect(Directionality.of(tester.element(prompt)), TextDirection.rtl);
    expect(tester.getTopRight(prompt).dx, tester.getTopRight(find.byType(EditableText)).dx);
    state.controller.text = 'A';
    await tester.pump();
    expect(prompt, findsNothing);
    state.controller.clear();
    await tester.pump();
    expect(prompt, findsOneWidget);
  });

  testWidgets('the field positions the editor and caret together on the system baseline', (tester) async {
    await showBatch(tester, _fields([1]));
    final state = field(tester, 1);
    state.focus.requestFocus();
    await tester.pump();
    final editable = tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;
    final ratio = host.scene.pixelRatio;
    final baseline = (16 * 1950 / 2048 * ratio).round() / ratio;
    final top = tester.getTopLeft(find.byType(SwiftTextField)).dy;
    final offset = editable.localToGlobal(Offset.zero).dy - top;
    final editor = tester.widget<EditableText>(find.byType(EditableText));
    final painter = TextPainter(
      text: TextSpan(text: state.controller.text, style: editor.style),
      textDirection: TextDirection.ltr,
      strutStyle: editor.strutStyle,
      maxLines: 1,
    )..layout(maxWidth: editable.size.width);
    expect(offset + painter.computeDistanceToActualBaseline(TextBaseline.alphabetic).round(), closeTo(baseline, 0.001));
    painter.dispose();
    final caret = editable.getLocalRectForCaret(const TextPosition(offset: 1)).shift(Offset(0, offset));
    expect(caret.top, lessThan(baseline));
    expect(caret.bottom, greaterThan(baseline));
  });

  testWidgets('a resolved Swift font is not scaled again in the editor or placeholder', (tester) async {
    await showBatch(tester, _fields([1], minor: 1));
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(textScaler: TextScaler.linear(2)),
      child: SwiftView(host),
    ));
    final editor = tester.widget<EditableText>(find.byType(EditableText));
    expect(editor.style.fontSize, 16);
    expect(editor.textScaler, TextScaler.noScaling);
    field(tester, 1).controller.clear();
    await tester.pump();
    expect(tester.widget<Text>(find.byType(Text)).textScaler, TextScaler.noScaling);
  });

  Future<void> show(WidgetTester tester) async {
    await showBatch(tester, _fields([1, 2]));
    for (final id in [1, 2]) {
      field(tester, id).focus.requestFocus();
      await tester.pump();
    }
    // Flutter puts the caret at the end of a field that has none.
    expect(library.events, ['focusGained 1', 'edit 1 "text 1" 6..6', 'focusLost 1', 'focusGained 2', 'edit 2 "text 2" 6..6']);
    library.events.clear();
  }

  testWidgets('input traits reach the editor and a replacement resets the old hints', (tester) async {
    final writer = Writer();
    _field(writer, 1);
    writer
      ..op(0xa1, 1)
      ..u8(8)
      ..u8(2)
      ..u8(1)
      ..string('oneTimeCode')
      ..op(3, 1)
      ..f32s([0, 0, 250, 44])
      ..children(0, [1]);
    await showBatch(tester, writer.batch(minor: 4));
    EditableText editor() => tester.widget<EditableText>(find.byType(EditableText));
    expect(editor().keyboardType, const TextInputType.numberWithOptions(decimal: true));
    expect(editor().textCapitalization, TextCapitalization.sentences);
    expect(editor().autocorrect, isFalse);
    expect(editor().enableSuggestions, isFalse);
    expect(editor().autofillHints, ['oneTimeCode']);
    final reset = Writer();
    _field(reset, 1, create: false);
    library.batch(reset.batch(minor: 4));
    host.drain();
    await tester.pump();
    expect(editor().keyboardType, TextInputType.text);
    expect(editor().autofillHints, isNull);
    expect(editor().autocorrect, isTrue);
  });

  testWidgets('a preferred scheme and submit label update the existing editor', (tester) async {
    final writer = Writer();
    _field(writer, 1);
    writer
      ..op(0x9c, 0)
      ..u8(2)
      ..op(0x9d, 1)
      ..u8(6)
      ..u8(1)
      ..op(3, 1)
      ..f32s([0, 0, 250, 44])
      ..children(0, [1]);
    await showBatch(tester, writer.batch(minor: 2));
    final editor = tester.widget<EditableText>(find.byType(EditableText));
    expect(editor.keyboardAppearance, Brightness.dark);
    expect(editor.textInputAction, TextInputAction.search);
    expect(host.scene.dark, true);
    library.batch((Writer()..op(0x9c, 0)..u8(0)).batch(minor: 2));
    host.drain();
    await tester.pump();
    expect(host.scene.dark, isNull);
  });

  testWidgets('the focus of a removed field goes to no other field, and its edits go nowhere', (tester) async {
    await show(tester);
    final writer = Writer()..op(5, 2);
    _children(writer, [1]);
    library.batch(writer.batch());
    host.drain();
    field(tester, 2).controller.text = 'typed before the next frame';
    await tester.pump();
    await tester.pump();
    expect(find.byType(SwiftTextField), findsOneWidget);
    expect(field(tester, 1).focus.hasFocus, isFalse);
    expect(library.events, isEmpty);
  });

  group('Windows without WidgetsApp', () {
    final windows = TargetPlatformVariant.only(TargetPlatform.windows);

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    testWidgets('Tab and arrows reach painted buttons in reading order and skip disabled buttons', (tester) async {
      final writer = Writer();
      for (final id in [3, 2, 1]) {
        writer.node(id, 4, [10, id * 50.0, 100, 40], () => writer.u8(id == 2 ? 2 : 3));
      }
      writer.children(0, [3, 2, 1]);
      await showBatch(tester, writer.batch());
      await tester.pump();
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.space);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await press(tester, LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await press(tester, LogicalKeyboardKey.enter);
      expect(library.events, ['primary 1', 'primary 3', 'primary 1']);
    }, variant: windows);

    testWidgets('a Swift shortcut takes precedence over the focused button and Back', (tester) async {
      final writer = Writer();
      writer
        ..node(1, 4, [10, 10, 100, 40], () => writer.u8(3))
        ..children(0, [1])
        ..op(0x9f, 0)
        ..u8(1);
      library = FakeLibrary(writer.batch(minor: 2))..canGoBack = true..handlesKeys = false;
      host = SwiftHost.attach(library);
      addTearDown(host.close);
      await tester.pumpWidget(SwiftView(host));
      await tester.pump();
      await press(tester, LogicalKeyboardKey.tab);
      library.events.clear();
      library.handlesKeys = true;
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.escape);
      expect(library.events, ['key 0 13.0 0.0 1.0 ', 'key 0 13.0 0.0 4.0 ', 'key 0 27.0 0.0 1.0 ', 'key 0 27.0 0.0 4.0 ']);
      library.handlesKeys = false;
      await press(tester, LogicalKeyboardKey.enter);
      expect(library.events, contains('primary 1'));
    }, variant: windows);

    testWidgets('Escape asks Swift to go back only when it can', (tester) async {
      library = FakeLibrary(_fields([1]))..canGoBack = true;
      host = SwiftHost.attach(library);
      addTearDown(host.close);
      await tester.pumpWidget(SwiftView(host));
      await tester.pump();
      await press(tester, LogicalKeyboardKey.escape);
      await press(tester, LogicalKeyboardKey.escape);
      expect(library.events, ['back 1']);
    }, variant: windows);

    testWidgets('Tab reaches editors, where arrows and Ctrl+A edit the value', (tester) async {
      await showBatch(tester, _fields([1, 2], caret: 6));
      field(tester, 1).focus.requestFocus();
      await tester.pump();
      final controller = field(tester, 1).controller;
      controller.selection = const TextSelection.collapsed(offset: 6);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(controller.selection.extentOffset, 5);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await press(tester, LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(controller.selection.textInside(controller.text), 'text 1');
      await press(tester, LogicalKeyboardKey.tab);
      expect(field(tester, 2).focus.hasFocus, isTrue);
    }, variant: windows);
  });

  group('a button', () {
    /// One button of 100 x 40 with red in it.
    Uint8List button(int flags) {
      final writer = Writer();
      writer
        ..node(1, 4, [0, 0, 100, 40], () => writer.u8(flags))
        ..node(2, 2, [0, 0, 100, 40], () => writer.u32(red))
        ..children(1, [2])
        ..children(0, [1]);
      return writer.batch();
    }

    testWidgets('works when the view is the whole app, on white as on iOS', (tester) async {
      library = FakeLibrary(button(3));
      host = SwiftHost.attach(library);
      addTearDown(host.close);
      // As `runApp(SwiftView(host))`: nothing around it says a direction or paints a background.
      await tester.pumpWidget(SwiftView(host));
      expect(tester.takeException(), isNull);
      expect(find.byType(SwiftView), paints..rect(color: const Color(0xFFFFFFFF)));
      await tester.tapAt(const Offset(50, 20));
      expect(library.events, ['primary 1']);
      await tester.pumpWidget(SwiftView(host, background: null));
      expect(find.byType(SwiftView), isNot(paints..rect(color: const Color(0xFFFFFFFF))));
    });

    testWidgets('is dimmed while it is held, and Swift gets the tap', (tester) async {
      // iOS 27.3. Bordered buttons use the plain opacity in light and 0.8 in dark.
      for (final (flags, held) in [(3, 0x33FF0000), (11, 0x66FF0000), (19, 0xBFFF0000), (27, 0xCCFF0000)]) {
        await showBatch(tester, button(flags));
        Future<int> color() async => (await tester.runAsync(() async => (await pixels(host.scene))(50, 20)))!;
        expect(await color(), red);
        final finger = await tester.startGesture(const Offset(50, 20));
        await tester.pump(const Duration(milliseconds: 200));
        expect(await color(), near(held), reason: 'flags $flags');
        expect(library.events, isEmpty);
        await finger.up();
        expect(await color(), red);
        expect(library.events, ['primary 1']);
        library.events.clear();
      }
    });

    testWidgets('with a style of the app tells Swift, and is not dimmed here', (tester) async {
      await showBatch(tester, button(5));
      final finger = await tester.startGesture(const Offset(50, 20));
      await tester.pump(const Duration(milliseconds: 200));
      expect(library.events, ['pressed 1 1.0']);
      expect(await tester.runAsync(() async => (await pixels(host.scene))(50, 20)), red);
      await finger.up();
      expect(library.events, ['pressed 1 1.0', 'pressed 1 0.0', 'primary 1']);
    });

    testWidgets('is let go without a tap when the finger leaves, or the view', (tester) async {
      await showBatch(tester, button(5));
      var finger = await tester.startGesture(const Offset(50, 20));
      await tester.pump(const Duration(milliseconds: 200));
      await finger.moveBy(const Offset(0, 100));
      await tester.pump();
      expect(library.events, ['pressed 1 1.0', 'pressed 1 0.0']);
      await finger.up();
      library.events.clear();
      finger = await tester.startGesture(const Offset(50, 20));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(library.events, ['pressed 1 1.0', 'pressed 1 0.0']);
      await finger.up();
      expect(library.events, hasLength(2));
    });

    testWidgets('that is disabled or removed while it is held gets no tap', (tester) async {
      await showBatch(tester, button(3));
      var finger = await tester.startGesture(const Offset(50, 20));
      await tester.pump(const Duration(milliseconds: 200));
      library.batch((Writer()
            ..op(2, 1)
            ..u8(4)
            ..u8(2))
          .batch());
      host.drain();
      await finger.up();
      await tester.pump();
      library.batch(button(5));
      host.drain();
      finger = await tester.startGesture(const Offset(50, 20));
      await tester.pump(const Duration(milliseconds: 200));
      library.batch((Writer()
            ..op(5, 1)
            ..children(0, []))
          .batch());
      host.drain();
      await finger.up();
      expect(library.events, ['pressed 1 1.0']);
    });
  });

  testWidgets('Swift hears that the focus has left when the view goes', (tester) async {
    await show(tester);
    await tester.pumpWidget(const SizedBox());
    expect(library.events, ['focusLost 2']);
  });

  testWidgets('Swift gets the sizes of the pictures, and a picture that cannot be loaded is reported', (tester) async {
    const catalog = ImageCatalog({'\u{E9}': CatalogImage(size: Size(20, 10), isTemplate: true, files: [(1, 'gone.png')])}, bundle: _NoFiles());
    final writer = Writer()
      ..op(1, 1)
      ..op(2, 1)
      ..u8(8)
      ..string('\u{E9}')
      ..u8(0);
    library = FakeLibrary(writer.batch());
    host = SwiftHost.attach(library, images: catalog);
    addTearDown(host.close);
    expect(library.images, [1, 0, 0, 0, 2, 0, 0, 0, 0xC3, 0xA9, 0, 0, 0xA0, 0x41, 0, 0, 0x20, 0x41, 1]);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    await tester.pump();
    expect(host.scene.reports, ['image \u{E9}']);
    expect(library.logs.single, startsWith('error: the picture \u{E9} cannot be loaded'));
    expect(find.text('1 not supported'), findsOneWidget);
  });

  testWidgets('Swift is detached when its first scene cannot be shown', (_) async {
    final broken = FakeLibrary(_fields([1])..[4] = 9);
    expect(() => SwiftHost.attach(broken), throwsFormatException);
    expect(broken.events, ['detach 1']);
  });

  testWidgets('the first key in a field with a caret reaches Swift', (tester) async {
    await showBatch(tester, _fields([1], caret: 6));
    field(tester, 1).focus.requestFocus();
    await tester.pump();
    library.events.clear();
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: 'text 1x', selection: TextSelection.collapsed(offset: 7)));
    expect(library.events, ['edit 1 "text 1x" 7..7']);
  });

  testWidgets('a debug build shows how much is not supported, and the names after a tap', (tester) async {
    final writer = Writer();
    for (final name in ['blur', 'image']) {
      writer
        ..op(7, 0)
        ..string(name);
    }
    await showBatch(tester, writer.batch());
    expect(find.text('2 not supported'), findsOneWidget);
    await tester.tap(find.byType(UnsupportedBanner));
    await tester.pump();
    expect(find.text('Not supported:\nblur\nimage'), findsOneWidget);
  });

  testWidgets('a text that starts with U+FEFF keeps it, and its selection', (tester) async {
    await showBatch(tester, _fields([1], caret: 6));
    field(tester, 1).focus.requestFocus();
    await tester.pump();
    library.text = (1, '\uFEFF\uFEFFA', 3, 3);
    host.drain();
    final controller = field(tester, 1).controller;
    expect(controller.text.codeUnits, [0xFEFF, 0xFEFF, 0x41]);
    expect(controller.selection, const TextSelection.collapsed(offset: 3));
    library.events.clear();
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: '\uFEFF\uFEFFAB', selection: TextSelection.collapsed(offset: 4)));
    expect(library.lastEdit, [0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF, 0x41, 0x42]);
    expect(library.events.single, endsWith('4..4'));
  });

  group('a field in a container', () {
    /// Container 1 at 100, 100, 200 x 100, with field 2 at 10, 20 in it.
    Uint8List inside({double opacity = 1, double scale = 1, double degrees = 0}) {
      final writer = Writer();
      _field(writer, 2);
      for (final (id, x, y, width, height) in [(1, 100.0, 100.0, 200.0, 100.0), (2, 10.0, 20.0, 100.0, 40.0)]) {
        if (id == 1) {
          writer
            ..op(1, 1)
            ..op(2, 1)
            ..u8(0);
        }
        writer.op(3, id);
        for (final value in [x, y, width, height]) {
          writer.f32(value);
        }
      }
      writer
        ..op(4, 1)
        ..i32(1)
        ..i32(2)
        ..op(6, 1);
      for (final value in [opacity, scale, scale, 0.0, 0.0, 0.0, 0.0, degrees]) {
        writer.f32(value);
      }
      _children(writer, [1]);
      return writer.batch();
    }

    double painted(WidgetTester tester) => tester.widgetList<Opacity>(find.ancestor(of: find.byType(SwiftTextField), matching: find.byType(Opacity))).fold(1, (a, b) => a * b.opacity);

    testWidgets('is not seen and gets no tap when that is transparent', (tester) async {
      await showBatch(tester, inside(opacity: 0));
      expect(painted(tester), 0);
      await tester.tapAt(const Offset(130, 140));
      await tester.pump();
      expect(field(tester, 2).focus.hasFocus, isFalse);
      expect(library.events, isEmpty);
    });

    testWidgets('keeps its state when that becomes transparent', (tester) async {
      await showBatch(tester, inside(opacity: 0.5));
      expect(painted(tester), 0.5);
      final state = field(tester, 2);
      await tester.tapAt(const Offset(130, 140));
      await tester.pump();
      expect(state.focus.hasFocus, isTrue);
      final writer = Writer()..op(6, 1);
      for (final value in [0.0, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0]) {
        writer.f32(value);
      }
      library.batch(writer.batch());
      host.drain();
      await tester.pump();
      expect(field(tester, 2), same(state));
      expect(painted(tester), 0);
    });

    testWidgets('is cut by a clip around it, gets no tap outside of that, and keeps its state', (tester) async {
      await showBatch(tester, inside(opacity: 1));
      final state = field(tester, 2), place = tester.getRect(find.byType(SwiftTextField));
      // The container becomes a clip of the left half.
      final writer = Writer()
        ..op(2, 1)
        ..u8(7)
        ..i32(5);
      final edge = place.width / 2;
      for (final (index, point) in [(0.0, 0.0), (edge, 0.0), (edge, 1000.0), (0.0, 1000.0)].indexed) {
        writer
          ..u8(index == 0 ? 0 : 1)
          ..f32(point.$1)
          ..f32(point.$2);
      }
      writer.u8(4);
      library.batch(writer.batch());
      host.drain();
      await tester.pump();
      expect(field(tester, 2), same(state));
      await tester.tapAt(place.centerRight - const Offset(3, 0));
      await tester.pump();
      expect(state.focus.hasFocus, isFalse);
      await tester.tapAt(host.scene.nodes[1]!.frame.topLeft + host.scene.nodes[2]!.frame.topLeft + const Offset(3, 3));
      await tester.pump();
      expect(state.focus.hasFocus, isTrue);
    });

    testWidgets('is where the painter would draw it', (tester) async {
      await showBatch(tester, inside(scale: 2));
      expect(tester.getRect(find.byType(SwiftTextField)), const Rect.fromLTWH(120, 140, 200, 80));
      await tester.tapAt(const Offset(310, 210));
      await tester.pump();
      expect(field(tester, 2).focus.hasFocus, isTrue);
    });

    testWidgets('turns with it', (tester) async {
      await showBatch(tester, inside(degrees: 90));
      // 10, 20 turned by 90 degrees about 100, 100 is 80, 110.
      expect(tester.getTopLeft(find.byType(SwiftTextField)), within(distance: 0.01, from: const Offset(80, 110)));
    });
  });
}
