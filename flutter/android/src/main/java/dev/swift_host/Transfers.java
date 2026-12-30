package dev.swift_host;

import android.app.Activity;
import android.content.ClipData;
import android.content.Context;
import android.content.Intent;
import android.database.ContentObserver;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Point;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;
import android.view.DragAndDropPermissions;
import android.view.DragEvent;
import android.view.View;
import android.view.ViewConfiguration;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;
import java.io.IOException;
import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** One channel per Flutter engine. The activity is owned by the selected session.
 * Swift receives all events through Dart on its UI thread. */
final class Transfers implements View.OnDragListener, PluginRegistry.NewIntentListener {
  private static final String TAG = "SwiftHost";
  private static final String LONG_PRESS_TIMEOUT = "long_press_timeout";
  private static final ExecutorService files = Executors.newSingleThreadExecutor();
  private static final Handler main = new Handler(Looper.getMainLooper());
  private final MethodChannel channel;
  private final Context context;
  private ActivityPluginBinding owner;
  private View view;
  private String source;
  private Drag drag;
  private boolean ready;
  private int session;
  private final ArrayDeque<Map<String, Object>> shares = new ArrayDeque<>();
  private final ContentObserver dragTiming = new ContentObserver(main) {
    @Override public void onChange(boolean selfChange) {
      if (ready) sendDragTiming();
    }
  };

  private static final class Drag {
    final String token;
    final boolean local;
    boolean accepts, dropping;
    int next, answered;

    Drag(String token, boolean local) { this.token = token; this.local = local; }

    Map<String, Object> message(DragEvent event) {
      Map<String, Object> args = new HashMap<>();
      args.put("token", token);
      if (event != null) {
        args.put("x", (double)event.getX());
        args.put("y", (double)event.getY());
      }
      return args;
    }

    void leave() {
      accepts = false;
      answered = ++next;
    }

    void answer(int number, boolean accepted) {
      if (number > answered && !dropping) {
        answered = number;
        accepts = accepted;
      }
    }
  }

  Transfers(FlutterPluginBinding binding) {
    context = binding.getApplicationContext();
    channel = new MethodChannel(binding.getBinaryMessenger(), "dev.swift_host/transfers");
    channel.setMethodCallHandler((call, result) -> {
      switch (call.method) {
        case "ready":
          if (!ready) {
            context.getContentResolver().registerContentObserver(
                Settings.Secure.getUriFor(LONG_PRESS_TIMEOUT), false, dragTiming);
          }
          ready = true;
          sendDragTiming();
          sendShares();
          result.success(null);
          break;
        case "begin":
          try {
            if (view == null || drag != null || source != null) { result.success(false); return; }
            ClipData clip = TransferItems.export(context, call.argument("items"));
            byte[] bytes = call.argument("preview");
            Bitmap bitmap = bytes == null ? null : BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
            if (bitmap == null) { result.success(false); return; }
            source = call.argument("token");
            boolean started = view.startDragAndDrop(clip, new Shadow(bitmap), source,
                View.DRAG_FLAG_GLOBAL | View.DRAG_FLAG_GLOBAL_URI_READ);
            if (!started) source = null;
            result.success(started);
          } catch (IOException | RuntimeException error) {
            source = null;
            result.error("drag", error.getMessage(), null);
          }
          break;
        default: result.notImplemented();
      }
    });
  }

  private void sendDragTiming() {
    // Read the changed value even if the app's ViewConfiguration cache has not updated yet.
    int timeout = Settings.Secure.getInt(context.getContentResolver(), LONG_PRESS_TIMEOUT,
        ViewConfiguration.getLongPressTimeout());
    channel.invokeMethod("longPressTimeout", timeout);
  }

  private static final class Shadow extends View.DragShadowBuilder {
    private final Bitmap bitmap;
    Shadow(Bitmap bitmap) { this.bitmap = bitmap; }
    @Override public void onProvideShadowMetrics(Point size, Point touch) {
      size.set(bitmap.getWidth(), bitmap.getHeight());
      int lift = Math.round(8 * bitmap.getDensity() / 160f);
      touch.set(size.x / 2, Math.max(0, size.y - lift));
    }
    @Override public void onDrawShadow(Canvas canvas) { canvas.drawBitmap(bitmap, 0, 0, null); }
  }

  void attach(ActivityPluginBinding binding) {
    owner = binding;
    binding.addOnNewIntentListener(this);
    Activity activity = binding.getActivity();
    activity.getWindow().getDecorView().post(() -> {
      if (owner != binding) return;
      view = activity.findViewById(FlutterActivity.FLUTTER_VIEW_ID);
      if (view != null) view.setOnDragListener(this);
      SceneState state = SwiftHostPlugin.activeScene();
      Intent intent = activity.getIntent();
      if (state != null && !state.receivedShare && intent != null &&
          (intent.getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0) onNewIntent(intent);
    });
  }

  void detach(ActivityPluginBinding binding) {
    if (owner != binding) return;
    if (source != null && view != null) view.cancelDragAndDrop();
    if (drag != null && !drag.dropping) end(drag, false);
    if (view != null) view.setOnDragListener(null);
    binding.removeOnNewIntentListener(this);
    view = null;
    owner = null;
    source = null;
  }

  void endSession() {
    session++;
    if (ready) context.getContentResolver().unregisterContentObserver(dragTiming);
    ready = false;
    shares.clear();
    drag = null;
  }

  void dispose() {
    endSession();
    channel.setMethodCallHandler(null);
  }

  @Override public boolean onNewIntent(Intent intent) {
    String action = intent.getAction();
    if (!Intent.ACTION_SEND.equals(action) && !Intent.ACTION_SEND_MULTIPLE.equals(action)) return false;
    if (owner == null) return false;
    // Receiving shares is opt-in. An explicit Intent alone must not turn an
    // exported launcher into a reader for arbitrary content providers.
    Activity activity = owner.getActivity();
    Intent query = new Intent(action).setType(intent.getType()).setPackage(context.getPackageName());
    boolean registered = context.getPackageManager().queryIntentActivities(query,
        android.content.pm.PackageManager.MATCH_DEFAULT_ONLY).stream().anyMatch(
        match -> activity.getComponentName().getClassName().equals(match.activityInfo.name));
    if (!registered) return false;
    try {
      TransferItems items = TransferItems.fromIntent(intent);
      SceneState state = SwiftHostPlugin.activeScene();
      if (state != null) state.receivedShare = true;
      int generation = session;
      files.execute(() -> {
        try {
          Map<String, Object> args = new HashMap<>();
          args.put("token", UUID.randomUUID().toString());
          args.put("items", items.read(context));
          if (items.subject != null) args.put("subject", items.subject);
          main.post(() -> {
            if (session != generation) { Log.w(TAG, "Share ended with its Swift session"); return; }
            shares.add(args);
            sendShares();
          });
        } catch (Exception error) { Log.e(TAG, "Could not read shared content", error); }
      });
      return true;
    } catch (IOException | RuntimeException error) {
      Log.e(TAG, "Invalid share", error);
      return false;
    }
  }

  private void sendShares() {
    while (ready && !shares.isEmpty()) channel.invokeMethod("share", shares.remove());
  }

  private void end(Drag current, boolean accepted) {
    if (current != drag) return;
    Map<String, Object> args = current.message(null);
    args.put("accepted", accepted);
    channel.invokeMethod("end", args);
    drag = null;
    source = null;
  }

  @Override public boolean onDrag(View v, DragEvent event) {
    if (owner == null || v != view) return false;
    if (event.getAction() == DragEvent.ACTION_DRAG_STARTED) {
      if (drag != null || !ready) return false;
      boolean local = source != null && source.equals(event.getLocalState());
      Drag current = new Drag(local ? source : UUID.randomUUID().toString(), local);
      if (!local) {
        List<Map<String, String>> types = TransferItems.offered(event.getClipDescription());
        if (types.isEmpty()) return false;
        Map<String, Object> args = current.message(null);
        args.put("items", types);
        channel.invokeMethod("start", args);
      }
      drag = current;
      return true;
    }
    Drag current = drag;
    if (current == null || current.dropping) return false;
    switch (event.getAction()) {
      case DragEvent.ACTION_DRAG_LOCATION:
        int number = ++current.next;
        channel.invokeMethod("hover", current.message(event), new MethodChannel.Result() {
          @Override public void success(Object result) { current.answer(number, Boolean.TRUE.equals(result)); }
          @Override public void error(String code, String message, Object details) { current.answer(number, false); }
          @Override public void notImplemented() { current.answer(number, false); }
        });
        return true;
      case DragEvent.ACTION_DRAG_EXITED:
        current.leave();
        channel.invokeMethod("leave", current.message(null));
        return true;
      case DragEvent.ACTION_DROP:
        if (!current.accepts) return false;
        Map<String, Object> args = current.message(event);
        if (current.local) {
          channel.invokeMethod("drop", args);
          drag = null;
          source = null;
          return true;
        }
        try {
          TransferItems incoming = TransferItems.fromClip(event.getClipData());
          DragAndDropPermissions access = owner.getActivity().requestDragAndDropPermissions(event);
          current.dropping = true;
          channel.invokeMethod("pending", args);
          files.execute(() -> {
            try {
              List<Map<String, String>> items = incoming.read(context);
              main.post(() -> {
                if (drag != current) return;
                args.put("items", items);
                channel.invokeMethod("drop", args);
                drag = null;
              });
            } catch (Exception error) {
              Log.e(TAG, "Could not read drop", error);
              main.post(() -> end(current, false));
            } finally {
              if (access != null) access.release();
            }
          });
          return true;
        } catch (IOException | RuntimeException error) {
          Log.e(TAG, "Invalid drop", error);
          return false;
        }
      case DragEvent.ACTION_DRAG_ENDED:
        end(current, event.getResult());
        return true;
      default: return true;
    }
  }
}
