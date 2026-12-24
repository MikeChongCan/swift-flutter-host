package io.flutter.embedding.engine.systemchannels;

import io.flutter.Log;
import io.flutter.plugin.common.JSONMethodCodec;
import io.flutter.plugin.common.MethodChannel;
import java.nio.ByteBuffer;

/**
 * Runs a message of the text input channel at once. In this package because Flutter keeps the handler to itself; Flutter 3.50.1 is pinned, and
 * a version without the handler fails to compile.
 */
public final class DirectTextInput {
  private DirectTextInput() {}

  /** The reply to a message that is handled later. */
  public static byte[] success() {
    return bytes(JSONMethodCodec.INSTANCE.encodeSuccessEnvelope(null));
  }

  /** Returns the reply, empty if the plugin does not know the message. Without a view nobody handles it: that is an empty success. */
  public static byte[] send(TextInputChannel channel, ByteBuffer message) {
    JSONMethodCodec codec = JSONMethodCodec.INSTANCE;
    byte[][] reply = {success()};
    MethodChannel.Result result =
        new MethodChannel.Result() {
          @Override
          public void success(Object result) {
            reply[0] = bytes(codec.encodeSuccessEnvelope(result));
          }

          @Override
          public void error(String code, String text, Object details) {
            Log.e("swift_host", "text input: " + text);
            reply[0] = bytes(codec.encodeErrorEnvelope(code, text, details));
          }

          @Override
          public void notImplemented() {
            reply[0] = new byte[0];
          }
        };
    try {
      channel.parsingMethodHandler.onMethodCall(codec.decodeMethodCall(message), result);
    } catch (RuntimeException error) {
      // As Flutter's own channel does.
      Log.e("swift_host", "text input", error);
      result.error("error", error.getMessage(), null);
    }
    return reply[0];
  }

  private static byte[] bytes(ByteBuffer buffer) {
    buffer.rewind();
    byte[] result = new byte[buffer.remaining()];
    buffer.get(result);
    return result;
  }
}
