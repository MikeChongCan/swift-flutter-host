package dev.swift_host;

import android.app.Activity;
import android.app.ActivityManager;
import android.content.Intent;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import androidx.annotation.Keep;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONArray;
import org.json.JSONObject;

/** Keep the pending request across activity recreation. All state changes run on the main thread. */
@Keep
final class Activities implements PluginRegistry.ActivityResultListener {
  private static final Activities listener = new Activities();
  static final Handler main = new Handler(Looper.getMainLooper());
  static final ExecutorService worker = Executors.newSingleThreadExecutor();
  static ActivityPluginBinding owner;
  static int pending;
  static String action;
  private static final Map<Integer, ProviderRead<JSONArray>> imports = new HashMap<>();

  static void showApp(Activity from) {
    ActivityPluginBinding binding = SwiftHostPlugin.activeActivity();
    if (binding != null) {
      int id = binding.getActivity().getTaskId();
      for (ActivityManager.AppTask task : from.getSystemService(ActivityManager.class).getAppTasks()) {
        if (task.getTaskInfo().id != id) continue;
        task.moveToFront();
        return;
      }
    }
    Intent intent = from.getPackageManager().getLaunchIntentForPackage(from.getPackageName());
    if (intent == null) {
      Log.e("SwiftHost", "No launcher activity");
      return;
    }
    // Exactly what the icon does, so that Android finds the app's task again.
    from.startActivity(intent.setPackage(null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED));
  }

  static void attach(ActivityPluginBinding binding) {
    binding.addActivityResultListener(listener);
    binding.addRequestPermissionsResultListener(CameraOutput.permission);
    if (pending != 0 && owner == null) owner = binding;
  }

  static void detach(ActivityPluginBinding binding) {
    binding.removeActivityResultListener(listener);
    binding.removeRequestPermissionsResultListener(CameraOutput.permission);
    owner = null;
  }

  static void cancelPending() {
    finish(pending, new JSONArray());
    for (Map.Entry<Integer, ProviderRead<JSONArray>> entry : imports.entrySet()) {
      entry.getValue().cancel();
      reply(entry.getKey(), new JSONArray());
    }
    imports.clear();
  }

  static native void result(int id, byte[] values);

  static void finish(int id, JSONArray values) {
    if (id == 0 || pending != id) return;
    if ("camera".equals(action)) CameraOutput.complete(false);
    if ("share".equals(action)) ShareTarget.clear();
    if ("web".equals(action)) WebTab.clear();
    pending = 0;
    owner = null;
    reply(id, values);
  }

  private static void reply(int id, JSONArray values) {
    result(id, values == null ? null : values.toString().getBytes(StandardCharsets.UTF_8));
  }

  static int code(int id) { return 0x6D00 + (id & 255); }

  private static boolean impact(JSONObject options) throws Exception {
    android.content.Context context = SystemServices.context;
    if (context.checkSelfPermission(android.Manifest.permission.VIBRATE) != android.content.pm.PackageManager.PERMISSION_GRANTED)
      return false;
    android.os.Vibrator motor = context.getSystemService(android.os.Vibrator.class);
    if (motor == null || !motor.hasAmplitudeControl()) return false;
    if (android.provider.Settings.System.getInt(context.getContentResolver(),
        android.provider.Settings.System.HAPTIC_FEEDBACK_ENABLED, 1) != 0) {
      JSONArray pulse = options.getJSONArray("pulse");
      android.media.AudioAttributes attributes = new android.media.AudioAttributes.Builder()
          .setUsage(android.media.AudioAttributes.USAGE_ASSISTANCE_SONIFICATION).build();
      motor.vibrate(android.os.VibrationEffect.createOneShot(pulse.getInt(0), pulse.getInt(1)), attributes);
    }
    return true;
  }

  static boolean start(int id, byte[] payload) {
    ActivityPluginBinding binding = SwiftHostPlugin.activeActivity();
    if (binding == null) return false;
    try {
      JSONObject options = new JSONObject(new String(payload, StandardCharsets.UTF_8));
      String command = options.getJSONArray("action").getString(0);
      if ("shortcutTap".equals(command)) {
        Shortcuts.listen(id);
        return true;
      }
      if ("shortcuts".equals(command)) {
        if (!Shortcuts.set(binding.getActivity(), options)) return false;
        result(id, "[]".getBytes(StandardCharsets.UTF_8));
        return true;
      }
      if ("impact".equals(command)) {
        if (!impact(options)) return false;
        result(id, "[]".getBytes(StandardCharsets.UTF_8));
        return true;
      }
      if ("hasCamera".equals(command)) {
        if (!CameraOutput.available(binding.getActivity())) return false;
        result(id, "[]".getBytes(StandardCharsets.UTF_8));
        return true;
      }
      if ("cancelWeb".equals(command)) {
        if (pending == 0 || !"web".equals(action)) return false;
        WebTab.close(new JSONArray());
        result(id, "[]".getBytes(StandardCharsets.UTF_8));
        return true;
      }
      if ("write".equals(command)) {
        // The provider uses the application context. A window can close
        // during the copy. Swift must keep the staged files until it ends.
        worker.execute(() -> {
          JSONArray values = Documents.write(options);
          main.post(() -> reply(id, values));
        });
        return true;
      }
      if (pending != 0) return false;
      action = command;
      owner = binding;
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
    return received(request, status, data, new ProviderRead<>());
  }

  static boolean received(int request, int status, Intent data, ProviderRead<JSONArray> read) {
    int id = pending;
    if (id == 0 || request != code(id)) return false;
    if ("camera".equals(action)) {
      finish(id, CameraOutput.complete(status == Activity.RESULT_OK));
      return true;
    }
    // Even successful choices can return RESULT_CANCELED. Let the chosen-component broadcast arrive.
    if ("share".equals(action)) main.postDelayed(() -> finish(id, new JSONArray()), 400);
    else if (status == Activity.RESULT_OK && data != null && ("open".equals(action) || "folder".equals(action))) {
      String kind = action;
      pending = 0;
      owner = null;
      imports.put(id, read);
      // Request IDs are positive. A negative ID dismisses the dialog without consuming its answer.
      result(-id, null);
      read.start(() -> Documents.read(read, kind, data)).thenAccept(values -> main.post(() -> {
        if (imports.remove(id, read)) reply(id, values);
      }));
    } else if (status == Activity.RESULT_OK && data != null) {
      // Save panels return grants only. Swift will stage the export before asking us to write.
      try { finish(id, Documents.destinations(data)); }
      catch (Exception error) { finish(id, null); }
    } else finish(id, new JSONArray());
    return true;
  }
}
