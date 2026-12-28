package dev.swift_host;

import android.app.Activity;
import android.content.Intent;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import androidx.annotation.Keep;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONArray;
import org.json.JSONObject;

/** Keep the pending request across activity recreation. All state changes run on the main thread. */
@Keep
final class Activities implements PluginRegistry.ActivityResultListener {
  private static final Activities listener = new Activities();
  private static final ArrayList<ActivityPluginBinding> bindings = new ArrayList<>();
  static final Handler main = new Handler(Looper.getMainLooper());
  static final ExecutorService worker = Executors.newSingleThreadExecutor();
  static ActivityPluginBinding owner;
  static int pending;
  static String action;

  static void attach(ActivityPluginBinding binding) {
    bindings.add(binding);
    binding.addActivityResultListener(listener);
    binding.addRequestPermissionsResultListener(CameraOutput.permission);
    if (pending != 0 && owner == null) owner = binding;
  }

  static void detach(ActivityPluginBinding binding, boolean changing) {
    binding.removeActivityResultListener(listener);
    binding.removeRequestPermissionsResultListener(CameraOutput.permission);
    bindings.remove(binding);
    if (binding != owner) return;
    owner = null;
    if (!changing) finish(pending, new JSONArray());
  }

  private static native void result(int id, byte[] values);

  static void finish(int id, JSONArray values) {
    if (id == 0 || pending != id) return;
    if ("camera".equals(action)) CameraOutput.complete(false);
    if ("share".equals(action)) ShareTarget.clear();
    if ("web".equals(action)) WebTab.clear();
    pending = 0;
    owner = null;
    result(id, values == null ? null : values.toString().getBytes(StandardCharsets.UTF_8));
  }

  static int code(int id) { return 0x6D00 + (id & 255); }

  static boolean start(int id, byte[] payload) {
    if (bindings.isEmpty()) return false;
    try {
      JSONObject options = new JSONObject(new String(payload, StandardCharsets.UTF_8));
      String command = options.getJSONArray("action").getString(0);
      if ("hasCamera".equals(command)) {
        if (!CameraOutput.available(bindings.get(bindings.size() - 1).getActivity())) return false;
        result(id, "[]".getBytes(StandardCharsets.UTF_8));
        return true;
      }
      if ("cancelWeb".equals(command)) {
        if (pending == 0 || !"web".equals(action)) return false;
        WebTab.close(new JSONArray());
        result(id, "[]".getBytes(StandardCharsets.UTF_8));
        return true;
      }
      if (pending != 0) return false;
      action = command;
      owner = bindings.get(bindings.size() - 1);
      pending = id;
      switch (action) {
        case "camera":
          CameraOutput.begin(owner.getActivity(), id);
          return true;
        case "web":
          WebTab.launch(owner.getActivity(), id, options);
          return true;
        case "open": case "save": case "folder": case "exportFolder":
          Documents.pick(id, action, options);
          return true;
        case "write":
          worker.execute(() -> Documents.write(id, options));
          return true;
        case "share":
          worker.execute(() -> ShareTarget.prepare(id, options));
          return true;
        default: throw new IllegalArgumentException();
      }
    } catch (Exception error) {
      Log.w("SwiftHost", "Cannot start system activity: " + error.getClass().getSimpleName());
      if (pending != id) return false;
      if ("web".equals(action)) WebTab.clear();
      pending = 0;
      owner = null;
      return false;
    }
  }

  @Override public boolean onActivityResult(int request, int status, Intent data) {
    int id = pending;
    if (id == 0 || request != code(id)) return false;
    if ("camera".equals(action)) {
      finish(id, CameraOutput.complete(status == Activity.RESULT_OK));
      return true;
    }
    // Even successful choices can return RESULT_CANCELED. Let the chosen-component broadcast arrive.
    if ("share".equals(action)) main.postDelayed(() -> finish(id, new JSONArray()), 400);
    else if (status == Activity.RESULT_OK && data != null) {
      String kind = action;
      worker.execute(() -> Documents.read(id, kind, data));
    } else finish(id, new JSONArray());
    return true;
  }
}
