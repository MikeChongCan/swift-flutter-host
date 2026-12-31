package dev.swift_host;

import android.view.View;
import android.view.ViewTreeObserver;
import android.view.inputmethod.InputMethodManager;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import io.flutter.embedding.android.FlutterView;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.systemchannels.DirectTextInput;
import io.flutter.plugin.common.MethodCall;
import java.util.function.Predicate;
import org.json.JSONArray;

/** One editor's request in the selected engine. All callbacks are on the main looper. */
final class Keyboard implements Predicate<MethodCall>, ViewTreeObserver.OnWindowFocusChangeListener {
  private final FlutterEngine engine;
  private View window;
  private int client = -1;
  private boolean clientAttached, wanted, pending;
  private Runnable queued;

  Keyboard(FlutterEngine engine) { this.engine = engine; }

  void attach(View decor) {
    window = decor;
    decor.getViewTreeObserver().addOnWindowFocusChangeListener(this);
    schedule();
  }

  void detach() {
    onWindowFocusChanged(false);
    window.getViewTreeObserver().removeOnWindowFocusChangeListener(this);
    window = null;
    clientAttached = false;
  }

  void clear() {
    client = -1;
    clientAttached = false;
    cancel();
  }

  private void cancel() {
    wanted = pending = false;
    cancelPost();
  }

  private void cancelPost() {
    if (queued == null) return;
    window.removeCallbacks(queued);
    queued = null;
  }

  /** At the head of the text channel, in order with client changes. Only a show can wait. */
  @Override public boolean test(MethodCall call) {
    switch (call.method) {
      case "TextInput.setClient":
        // A new FlutterView asks Dart to resend an existing connection after rotation.
        int next = call.arguments instanceof JSONArray args ? args.optInt(0, -1) : -1;
        if (next != client) cancel();
        client = next;
        clientAttached = window != null && next != -1;
        schedule();
        break;
      case "TextInput.clearClient":
      case "TextInput.setPlatformViewClient":
        clear();
        break;
      case "TextInput.hide":
        cancel();
        break;
      case "TextInput.show":
        if (client == -1) break;
        wanted = true;
        if (clientAttached && window.hasWindowFocus() && window.findFocus() instanceof FlutterView view &&
            view.getAttachedFlutterEngine() == engine && view.getContext().getSystemService(InputMethodManager.class).isActive(view)) {
          cancelPost();
          pending = false;
          break;
        }
        pending = true;
        schedule();
        return true;
    }
    return false;
  }

  @Override public void onWindowFocusChanged(boolean focused) {
    if (focused) {
      schedule();
    } else {
      cancelPost();
      if (wanted && !pending) {
        // Back can dismiss the IME without closing the Flutter connection.
        // Sample before the covering window changes our insets.
        WindowInsetsCompat insets = ViewCompat.getRootWindowInsets(window);
        wanted = pending = insets != null && insets.isVisible(WindowInsetsCompat.Type.ime());
      }
    }
  }

  private void schedule() {
    if (!pending || queued != null || !clientAttached || !window.hasWindowFocus()) return;
    // Android finishes serving the focused view after the window focus callbacks.
    queued = new Runnable() {
      @Override public void run() {
        // A detached decor view cannot always remove its old looper post.
        if (queued != this) return;
        queued = null;
        if (!window.hasWindowFocus()) return;
        pending = false;
        DirectTextInput.show(engine.getTextInputChannel());
      }
    };
    window.post(queued);
  }
}
