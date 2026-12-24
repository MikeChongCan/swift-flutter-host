package dev.swift_host;

import androidx.annotation.Keep;
import io.flutter.embedding.engine.systemchannels.DirectTextInput;
import io.flutter.embedding.engine.systemchannels.TextInputChannel;
import java.nio.ByteBuffer;

/** What the Swift library calls and offers. Main thread only. Kept: a release build removes what only native code calls. */
@Keep
final class TextChannel {
  private TextChannel() {}

  /** The channel of the engine that is attached. */
  static TextInputChannel channel;

  static native void register();

  static native void detach(int session);

  /** Called by the library. Null: there is no engine. */
  @Keep
  static byte[] send(ByteBuffer message) {
    return channel == null ? null : DirectTextInput.send(channel, message);
  }
}
