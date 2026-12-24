package dev.swift_host;

import android.os.Handler;
import android.os.Looper;
import androidx.annotation.Keep;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.systemchannels.DirectTextInput;
import java.nio.ByteBuffer;
import java.util.ArrayDeque;

/** What the Swift library calls and offers. Main thread only. Kept: a release build removes what only native code calls. */
@Keep
final class TextChannel {
  private TextChannel() {}

  private static final Handler handler = new Handler(Looper.getMainLooper());

  /** Messages from Dart that wait for the end of the edit that caused them, in their order. */
  private static final ArrayDeque<Waiting> waiting = new ArrayDeque<>();

  private static boolean isFlushing;

  private static final class Waiting {
    final long engine;
    final ByteBuffer message;

    Waiting(long engine, ByteBuffer message) {
      this.engine = engine;
      this.message = message;
    }
  }

  static native void register();

  static native void engineEnded(long engine);

  /**
   * Called by the library. Null: this engine has gone. {@code isInEdit}: Android's text plugin is telling Dart about an edit right now. It
   * notes the edit after Dart has answered, so a change from inside would be mixed with it. The message waits at the front of the looper's
   * queue: after this edit and before the next key of the input method.
   */
  @Keep
  static byte[] send(long number, ByteBuffer message, boolean isInEdit) {
    FlutterEngine engine = FlutterEngine.engineForId(number);
    if (engine == null) return null;
    // A message from inside one that has waited: that one ends first, and the others keep their places.
    if (isInEdit || isFlushing) {
      ByteBuffer copy = ByteBuffer.allocateDirect(message.remaining());
      copy.put(message).rewind();
      if (waiting.isEmpty() && !isFlushing) handler.postAtFrontOfQueue(TextChannel::flush);
      waiting.add(new Waiting(number, copy));
      return DirectTextInput.success();
    }
    flush();
    return DirectTextInput.send(engine.getTextInputChannel(), message);
  }

  /** Called by the library before a key of a real keyboard, which does not wait in the looper's queue. */
  @Keep
  static void flush() {
    if (isFlushing) return;
    isFlushing = true;
    try {
      for (Waiting next = waiting.poll(); next != null; next = waiting.poll()) {
        FlutterEngine engine = FlutterEngine.engineForId(next.engine);
        if (engine != null) DirectTextInput.send(engine.getTextInputChannel(), next.message);
      }
    } finally {
      isFlushing = false;
    }
  }
}
