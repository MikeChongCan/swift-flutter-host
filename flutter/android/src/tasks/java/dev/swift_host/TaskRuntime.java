package dev.swift_host;

import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import androidx.concurrent.futures.CallbackToFutureAdapter.Completer;
import androidx.work.ListenableWorker.Result;
import io.flutter.FlutterInjector;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.dart.DartExecutor;
import io.flutter.plugin.common.MethodChannel;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Map;

/** The main looper owns engine selection and the lifetime of every WorkManager
 * attempt. The Swift scheduler lives across engines. Only the engine created
 * here may be retired here. */
final class TaskRuntime {
  private static final String TAG = "SwiftHost";
  private static final Handler main = new Handler(Looper.getMainLooper());
  private static final Map<Long, Attempt> attempts = new LinkedHashMap<>();
  private static final Map<Long, Runnable> expiring = new LinkedHashMap<>();
  private static long sequence;
  private static long selected = -1;
  private static FlutterEngine workerEngine;
  private static boolean closing;
  private static final Runnable reconcile = TaskRuntime::reconcile;
  private static final Runnable startupTimeout = () -> failedStartup("Dart worker did not attach", null);

  private TaskRuntime() {}

  private static final class Attempt {
    final long token = ++sequence;
    final BackgroundTaskWorker worker;
    final Completer<Result> reply;
    final String identifier;
    final boolean processing;
    final Runnable timeout = () -> finish(this, Result.failure(), true);
    boolean delivered;

    Attempt(BackgroundTaskWorker worker, Completer<Result> reply) {
      this.worker = worker;
      this.reply = reply;
      identifier = worker.getInputData().getString("identifier");
      processing = worker.getInputData().getBoolean("processing", false);
    }
  }

  static void start(BackgroundTaskWorker worker, Completer<Result> reply) {
    Attempt job = new Attempt(worker, reply);
    if (job.identifier == null || job.identifier.isEmpty() || worker.isStopped()) {
      reply.set(Result.failure());
      return;
    }
    attempts.put(job.token, job);
    reply.addCancellationListener(() -> finish(job, Result.failure(), true), main::post);
    schedule();
  }

  static void stop(BackgroundTaskWorker worker) {
    main.post(() -> {
      for (Attempt job : new ArrayList<>(attempts.values())) {
        if (job.worker == worker) finish(job, Result.failure(), true);
      }
    });
  }

  static void complete(long token, boolean success) {
    main.post(() -> finish(attempts.get(token), success ? Result.success() : Result.failure(), false));
  }

  static void expired(long token) {
    main.post(() -> {
      Runnable fallback = expiring.remove(token);
      if (fallback != null) main.removeCallbacks(fallback);
      schedule();
    });
  }

  private static void finish(Attempt job, Result result, boolean stop) {
    if (job == null || attempts.remove(job.token) == null) return;
    main.removeCallbacks(job.timeout);
    if (stop && job.delivered) {
      Runnable fallback = () -> {
        Log.w(TAG, "BGTaskScheduler expiration handler did not return");
        expiring.remove(job.token);
        schedule();
      };
      expiring.put(job.token, fallback);
      main.postDelayed(fallback, 2000);
      BackgroundTasks.event(job.token, null, false);
    }
    job.reply.set(result);
    schedule();
  }

  /** Called by the plugin during sf_select_engine. Defer delivery until the
   * whole Dart attach, including Swift delegate registration, has returned. */
  static void select(long engine) {
    selected = engine;
    if (workerEngine != null || !attempts.isEmpty() || !expiring.isEmpty()) schedule();
  }

  static boolean canAttach(long engine) {
    return Looper.myLooper() == Looper.getMainLooper() && !closing && workerEngine != null
        && workerEngine.getEngineId() == engine && selected < 0 && (!attempts.isEmpty() || !expiring.isEmpty());
  }

  private static void schedule() {
    main.removeCallbacks(reconcile);
    main.post(reconcile);
  }

  private static void reconcile() {
    if (attempts.isEmpty() && expiring.isEmpty()) {
      retire();
      return;
    }
    if (selected < 0) {
      if (workerEngine == null && !attempts.isEmpty()) {
        boot(attempts.values().iterator().next().worker.getApplicationContext());
      }
      return;
    }
    if (workerEngine != null) {
      main.removeCallbacks(startupTimeout);
      if (workerEngine.getEngineId() != selected) retire();
      else if (closing) return;
    }
    for (Attempt job : new ArrayList<>(attempts.values())) {
      if (job.worker.isStopped()) {
        finish(job, Result.failure(), true);
      } else if (!job.delivered) {
        if (BackgroundTasks.event(job.token, job.identifier.getBytes(StandardCharsets.UTF_8), job.processing)) {
          job.delivered = true;
          main.postDelayed(job.timeout, job.processing ? 540000 : 30000);
        } else {
          Log.e(TAG, "BGTaskScheduler has no matching launch registration");
          finish(job, Result.failure(), false);
        }
      }
    }
  }

  private static void boot(Context context) {
    try {
      Bundle meta = context.getPackageManager().getApplicationInfo(
          context.getPackageName(), PackageManager.GET_META_DATA).metaData;
      String library = meta.getString("dev.swift_host.library");
      String setup = meta.getString("dev.swift_host.backgroundSetup", "app_setup");
      int scene = meta.getInt("dev.swift_host.backgroundScene", 0);
      // No Activity, view, or third-party UI plugin is needed.
      workerEngine = new FlutterEngine(context, null, false);
      workerEngine.getPlugins().add(new SwiftHostPlugin());
      String bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath();
      DartExecutor.DartEntrypoint entry = new DartExecutor.DartEntrypoint(
          bundle, "package:swift_host/src/host.dart", "swiftBackgroundMain");
      main.postDelayed(startupTimeout, 15000);
      workerEngine.getDartExecutor().executeDartEntrypoint(entry, Arrays.asList(library, setup, Integer.toString(scene)));
    } catch (Exception | LinkageError error) {
      failedStartup("Cannot launch the background Dart isolate", error);
    }
  }

  private static void failedStartup(String reason, Throwable error) {
    Log.e(TAG, reason, error);
    for (Attempt job : new ArrayList<>(attempts.values())) {
      // Retry a transient bootstrap failure only before delivering the handler.
      boolean retry = !job.delivered && job.worker.getRunAttemptCount() < 2;
      finish(job, retry ? Result.retry() : Result.failure(), true);
    }
    retire();
  }

  private static void retire() {
    FlutterEngine engine = workerEngine;
    if (engine == null || closing) return;
    closing = true;
    main.removeCallbacks(startupTimeout);
    Runnable destroy = () -> {
      if (workerEngine != engine) return;
      engine.destroy();
      workerEngine = null;
      closing = false;
      schedule();
    };
    if (engine.getEngineId() != selected) {
      main.post(destroy);
      return;
    }
    // Dart closes its own port and detaches its own Swift session first.
    main.postDelayed(destroy, 2000);
    MethodChannel channel = new MethodChannel(engine.getDartExecutor(), "dev.swift_host/tasks");
    channel.invokeMethod("shutdown", null, new MethodChannel.Result() {
      private void done() { main.removeCallbacks(destroy); main.post(destroy); }
      @Override public void success(Object value) { done(); }
      @Override public void error(String code, String message, Object details) { done(); }
      @Override public void notImplemented() { done(); }
    });
  }
}
