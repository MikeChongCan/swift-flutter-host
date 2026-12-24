package io.flutter.embedding.engine.systemchannels;

import io.flutter.plugin.common.JSONMethodCodec;
import io.flutter.plugin.common.MethodChannel;
import java.nio.ByteBuffer;

/**
 * Runs a message of the text input channel at once. In this package because Flutter keeps the handler to itself; Flutter 3.50.1 is pinned, and
 * a version without the handler fails to compile.
 */
public final class DirectTextInput {
  private DirectTextInput() {}

  /** Returns the reply, empty for none. */
  public static byte[] send(TextInputChannel channel, ByteBuffer message) {
    byte[][] reply = {new byte[0]};
    JSONMethodCodec codec = JSONMethodCodec.INSTANCE;
    channel.parsingMethodHandler.onMethodCall(
        codec.decodeMethodCall(message),
        new MethodChannel.Result() {
          @Override
          public void success(Object result) {
            reply[0] = bytes(codec.encodeSuccessEnvelope(result));
          }

          @Override
          public void error(String code, String text, Object details) {
            reply[0] = bytes(codec.encodeErrorEnvelope(code, text, details));
          }

          @Override
          public void notImplemented() {}
        });
    return reply[0];
  }

  private static byte[] bytes(ByteBuffer buffer) {
    buffer.rewind();
    byte[] result = new byte[buffer.remaining()];
    buffer.get(result);
    return result;
  }
}
