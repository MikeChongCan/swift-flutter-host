import 'dart:async';
import 'dart:ui' show channelBuffers;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

/// Android's text plugin as the binding sees it.
class _Library implements NativeLibrary {
  final events = <String>[];

  @override
  ByteData? sendTextInput(ByteData message, {required bool isInEdit}) {
    events.add('${const JSONMethodCodec().decodeMethodCall(message).method}${isInEdit ? ' later' : ''}');
    return const JSONMethodCodec().encodeSuccessEnvelope(null);
  }

  @override
  void Function() get flushTextInput => () => events.add('flush');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _fromAndroid(String channel, ByteData? message) {
  final done = Completer<void>();
  channelBuffers.push(channel, message, (_) => done.complete());
  return done.future;
}

void main() {
  test('a write from inside an edit waits', () async {
    SwiftHostBinding.ensureInitialized();
    final library = SwiftHostBinding.library = _Library();
    const codec = JSONMethodCodec(), channel = SystemChannels.textInput;
    channel.setMethodCallHandler((call) async {
      // The app shortens the text in the call that brings it.
      await channel.invokeMethod<void>('TextInput.setEditingState');
      library.events.add('edited');
    });
    await _fromAndroid(channel.name, codec.encodeMethodCall(const MethodCall('TextInputClient.updateEditingState')));
    await channel.invokeMethod<void>('TextInput.show');
    expect(library.events, ['TextInput.setEditingState later', 'edited', 'TextInput.show']);
  });

  test('the answer to a key goes out when Android has done the edit of the key before', () async {
    SwiftHostBinding.ensureInitialized();
    final library = SwiftHostBinding.library = _Library(), events = library.events;
    // Flutter holds messages back for a microtask after a channel's first handler, and keeps only the last one. Whether Flutter's own handler is
    // there already depends on the machine's speed, so begin without one and let that microtask pass.
    SystemChannels.keyEvent.setMessageHandler(null);
    SystemChannels.keyEvent.setMessageHandler((key) async => events.add('key'));
    await null;
    final done = <Future<void>>[];
    // Both keys come before the first answer. Android makes the edit in a turn of its own after an answer.
    for (final key in [1, 2]) {
      final edit = Completer<void>();
      channelBuffers.push(SystemChannels.keyEvent.name, SystemChannels.keyEvent.codec.encodeMessage(const {}), (_) {
        events.add('answer $key');
        Timer.run(() {
          events.add('edit $key');
          edit.complete();
        });
      });
      done.add(edit.future);
    }
    await Future.wait(done);
    expect(events, ['key', 'key', 'flush', 'answer 1', 'edit 1', 'flush', 'answer 2', 'edit 2']);
  });
}
