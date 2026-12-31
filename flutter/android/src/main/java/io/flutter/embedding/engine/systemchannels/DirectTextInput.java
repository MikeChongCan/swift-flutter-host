package io.flutter.embedding.engine.systemchannels;

import io.flutter.Log;
import io.flutter.plugin.common.JSONMethodCodec;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.nio.ByteBuffer;
import java.util.function.Predicate;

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
  public static byte[] send(TextInputChannel channel, ByteBuffer message, Predicate<MethodCall> defer) {
    MethodCall call;
    try {
      call = JSONMethodCodec.INSTANCE.decodeMethodCall(message);
      if (defer != null && defer.test(call)) return success();
    } catch (RuntimeException error) {
      Log.e("swift_host", "text input", error);
      return bytes(JSONMethodCodec.INSTANCE.encodeErrorEnvelope("error", error.getMessage(), null));
    }
    return invoke(channel, call);
  }

  /** Use the engine's own view, input type and soft keyboard policy on delivery too. */
  public static void show(TextInputChannel channel) {
    invoke(channel, new MethodCall("TextInput.show", null));
  }

  private static byte[] invoke(TextInputChannel channel, MethodCall call) {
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
      channel.parsingMethodHandler.onMethodCall(call, result);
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
