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
  test('a write from inside an edit waits, and a key of a real keyboard comes after it', () async {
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
    SystemChannels.keyEvent.setMessageHandler((_) async => library.events.add('key'));
    await _fromAndroid(SystemChannels.keyEvent.name, SystemChannels.keyEvent.codec.encodeMessage(const {}));
    expect(library.events, ['TextInput.setEditingState later', 'edited', 'TextInput.show', 'flush', 'key']);
  });
}
