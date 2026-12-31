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

  /** Messages from Dart in their order. They wait for the end of the edit that caused them. */
  private static final ArrayDeque<Waiting> waiting = new ArrayDeque<>();

  private static boolean isFlushing;

  private static final class Waiting {
    final long engine;
    final ByteBuffer message;

    /** Null until it is sent, and if the engine has gone. */
    byte[] reply;

    Waiting(long engine, ByteBuffer message) {
      this.engine = engine;
      this.message = message;
    }
  }

  static native void register();

  @Keep
  static void session(long number) {
    FlutterEngine engine = number < 0 ? null : FlutterEngine.engineForId(number);
    SwiftHostPlugin plugin = engine == null ? null : (SwiftHostPlugin) engine.getPlugins().get(SwiftHostPlugin.class);
    if (number >= 0 && plugin == null) throw new IllegalStateException("No Swift host for engine " + number);
    waiting.clear();
    SwiftHostPlugin.select(plugin);
  }

  static native void engineEnded(long engine);

  /**
   * Called by the library. Null: this engine has gone. {@code isInEdit}: Android's text plugin is telling Dart about an edit right now. It
   * notes the edit after Dart has answered, so a change from inside would be mixed with it. The message waits at the front of the looper's
   * queue: after this edit and before the next key of the input method.
   */
  @Keep
  static byte[] send(long number, ByteBuffer message, boolean isInEdit) {
    if (FlutterEngine.engineForId(number) == null) return null;
    // A message from inside one that has waited: that one ends first, and the others keep their places.
    if (isInEdit || isFlushing) {
      ByteBuffer copy = ByteBuffer.allocateDirect(message.remaining());
      copy.put(message).rewind();
      if (waiting.isEmpty() && !isFlushing) handler.postAtFrontOfQueue(TextChannel::flush);
      waiting.add(new Waiting(number, copy));
      return DirectTextInput.success();
    }
    // Behind those that wait, and before what Dart answers to one of them.
    Waiting last = new Waiting(number, message);
    waiting.add(last);
    try {
      flush();
    } finally {
      // Its memory belongs to the caller: it may not stay after an error.
      waiting.remove(last);
    }
    return last.reply;
  }

  /** Called by the library before Android handles a key of a real keyboard, which does not wait in the looper's queue. */
  @Keep
  static void flush() {
    if (isFlushing) return;
    isFlushing = true;
    try {
      for (Waiting next = waiting.poll(); next != null; next = waiting.poll()) {
        FlutterEngine engine = FlutterEngine.engineForId(next.engine);
        if (engine != null) {
          next.reply = DirectTextInput.send(engine.getTextInputChannel(), next.message, SwiftHostPlugin.keyboard(next.engine));
        }
      }
    } finally {
      isFlushing = false;
      // Only after an error that ended the loop.
      if (!waiting.isEmpty()) handler.postAtFrontOfQueue(TextChannel::flush);
    }
  }
}
