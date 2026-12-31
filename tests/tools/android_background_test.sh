#!/bin/sh
# Run the worker and the main-looper coordinator on a JVM. Advance the looper
# explicitly to test the races between WorkManager, Dart and activity teardown.
set -eu
cd "$(dirname "$0")/../.."
src=flutter/android/src/tasks/java/dev/swift_host
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
{
cat <<'JAVA'
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.Executor;

final class WorkerTest {
  static int checked;
  static void check(boolean ok, String label) {
    if (!ok) throw new AssertionError(label);
    checked++;
  }

  static final class Looper {
    static final Looper main = new Looper();
    static Looper getMainLooper() { return main; }
    static Looper myLooper() { return main; }
  }
  static final class Handler {
    static final Deque<Runnable> ready = new ArrayDeque<>();
    static final Map<Runnable, Long> later = new LinkedHashMap<>();
    Handler(Looper looper) {}
    boolean post(Runnable action) { ready.add(action); return true; }
    void postDelayed(Runnable action, long ms) { later.put(action, ms); }
    void removeCallbacks(Runnable action) { ready.removeIf(v -> v == action); later.remove(action); }
    static void run() {
      int left = 100;
      while (!ready.isEmpty() && --left > 0) ready.remove().run();
      if (!ready.isEmpty()) throw new AssertionError("spinning main queue");
    }
    static void advance(long ms) {
      for (var event : new ArrayList<>(later.entrySet())) {
        if (event.getValue() == ms) {
          later.remove(event.getKey());
          ready.add(event.getKey());
        }
      }
      run();
    }
  }

  enum Result { OK, FAILED, RETRY;
    static Result success() { return OK; }
    static Result failure() { return FAILED; }
    static Result retry() { return RETRY; }
  }
  interface ListenableFuture<R> {}
  static final class Completer<R> implements ListenableFuture<R> {
    R result;
    Runnable cancel;
    void addCancellationListener(Runnable r, Executor executor) { cancel = () -> executor.execute(r); }
    boolean set(R value) {
      if (result != null) throw new AssertionError("duplicate completion");
      result = value;
      return true;
    }
  }
  static final class CallbackToFutureAdapter {
    interface Attach<R> { String attach(Completer<R> reply); }
    static <R> ListenableFuture<R> getFuture(Attach<R> start) {
      Completer<R> reply = new Completer<>();
      start.attach(reply);
      return reply;
    }
  }
  @interface Keep {}
  @interface NonNull {}
  static final class WorkerParameters {
    String identifier;
    boolean processing, stopped;
    int attempts;
    String getString(String key) { return identifier; }
    boolean getBoolean(String key, boolean fallback) { return processing; }
  }
  abstract static class ListenableWorker {
    final WorkerParameters params;
    ListenableWorker(Context context, WorkerParameters params) { this.params = params; }
    WorkerParameters getInputData() { return params; }
    boolean isStopped() { return params.stopped; }
    int getRunAttemptCount() { return params.attempts; }
    Context getApplicationContext() { return new Context(); }
    String getId() { return "id"; }
    abstract ListenableFuture<Result> startWork();
    abstract void onStopped();
  }
  static class Context {
    Context getPackageManager() { return this; }
    Context getApplicationInfo(String name, int flags) { return this; }
    String getPackageName() { return "test"; }
    Bundle metaData = new Bundle();
  }
  static class PackageManager { static int GET_META_DATA; }
  static class Bundle {
    String getString(String key) { return "test"; }
    String getString(String key, String fallback) { return fallback; }
    int getInt(String key, int fallback) { return fallback; }
  }
  static class SwiftHostPlugin {}
  static class Log {
    static void w(String tag, String message) { warnings++; }
    static void e(String tag, String message) {}
    static void e(String tag, String message, Throwable error) {}
  }
  static int warnings, boots, destroys, shutdowns;
  static long worker;
  static boolean shutdownReplies = true;
  static class FlutterEngine {
    final long id = ++boots;
    FlutterEngine(Context context, Object args, boolean plugins) { worker = id; }
    long getEngineId() { return id; }
    FlutterEngine getPlugins() { return this; }
    void add(SwiftHostPlugin plugin) {}
    DartExecutor getDartExecutor() { return new DartExecutor(); }
    void destroy() { destroys++; }
  }
  static class FlutterInjector {
    static FlutterInjector instance() { return new FlutterInjector(); }
    FlutterInjector flutterLoader() { return this; }
    String findAppBundlePath() { return "bundle"; }
  }
  static class DartExecutor {
    record DartEntrypoint(String bundle, String library, String method) {}
    void executeDartEntrypoint(DartEntrypoint entry, List<String> args) {
      check(entry.method().equals("swiftBackgroundMain") && args.equals(List.of("test", "app_setup", "0")), "entry point");
    }
  }
  static class MethodChannel {
    interface Result {
      void success(Object value);
      void error(String code, String message, Object details);
      void notImplemented();
    }
    MethodChannel(DartExecutor executor, String name) {}
    void invokeMethod(String name, Object args, Result reply) {
      check(name.equals("shutdown"), "shutdown command");
      shutdowns++;
      if (shutdownReplies) {
        TaskRuntime.select(-1);
        reply.success(null);
      }
    }
  }
  static final List<Long> expired = new ArrayList<>();
  static final Map<Long,String> calls = new LinkedHashMap<>();
  static class BackgroundTasks {
    static boolean event(long token, byte[] bytes, boolean processing) {
      if (bytes == null) { expired.add(token); return true; }
      String key = new String(bytes, StandardCharsets.UTF_8);
      if (key.equals("missing")) return false;
      if (calls.put(token, key + (processing ? "-process" : "")) != null) throw new AssertionError("duplicate launch");
      return true;
    }
  }
JAVA
sed -n '/^@Keep public final class BackgroundTaskWorker/,$p' "$src/BackgroundTaskWorker.java" | sed 's/public final class/public static final class/'
sed -n '/^final class TaskRuntime/,$p' "$src/TaskRuntime.java" | sed 's/^final class TaskRuntime/static final class TaskRuntime/'
cat <<'JAVA'
  static BackgroundTaskWorker make(String id, boolean processing) {
    WorkerParameters params = new WorkerParameters();
    params.identifier = id;
    params.processing = processing;
    return new BackgroundTaskWorker(new Context(), params);
  }
  static Completer<Result> start(BackgroundTaskWorker job) {
    var reply = (Completer<Result>)job.startWork();
    Handler.run();
    return reply;
  }
  static long token(String name) {
    return calls.entrySet().stream().filter(e -> e.getValue().equals(name)).mapToLong(Map.Entry::getKey).max().orElseThrow();
  }

  public static void main(String[] args) {
    check(start(make("", false)).result == Result.FAILED && boots == 0, "empty request");
    var stopped = make("stopped", false);
    stopped.params.stopped = true;
    check(start(stopped).result == Result.FAILED && calls.isEmpty(), "stop before start");

    TaskRuntime.select(100);
    var first = start(make("refresh", false));
    check(boots == 0 && calls.size() == 1 && first.result == null, "reuse foreground");
    check(Handler.later.containsValue(30000L), "refresh deadline");
    TaskRuntime.select(-1);
    TaskRuntime.select(101);
    Handler.run();
    check(calls.size() == 1 && boots == 0, "no second launch on activity replacement");
    TaskRuntime.complete(token("refresh"), true);
    TaskRuntime.complete(token("refresh"), false);
    Handler.run();
    check(first.result == Result.OK && Handler.later.isEmpty(), "complete exactly once");
    check(start(make("missing", false)).result == Result.FAILED, "missing registration");

    TaskRuntime.select(-1);
    var next = start(make("work", true));
    var other = start(make("工", false));
    check(boots == 1 && calls.size() == 1 && TaskRuntime.canAttach(worker) && !TaskRuntime.canAttach(worker+1), "cold claim");
    TaskRuntime.select(worker);
    check(calls.size() == 1, "no work before Dart attach returns");
    Handler.run();
    check(calls.size() == 3 && Handler.later.containsValue(540000L), "both kinds of work");
    long work = token("work-process");
    next.cancel.run();
    Handler.run();
    check(next.result == Result.FAILED && expired.equals(List.of(work)) && other.result == null, "cancel only one");
    TaskRuntime.complete(token("工"), false);
    Handler.run();
    check(other.result == Result.FAILED && destroys == 0 && shutdowns == 0, "wait for expiration handler");
    TaskRuntime.expired(work);
    Handler.run();
    check(shutdowns == 1 && destroys == 1 && Handler.later.isEmpty(), "retire worker after handler");

    var race = start(make("launch", false));
    TaskRuntime.select(200);
    check(!TaskRuntime.canAttach(worker), "foreground wins before setup");
    Handler.run();
    check(boots == 2 && destroys == 2 && shutdowns == 1 && calls.size() == 4, "destroy only startup engine");
    Handler.advance(30000);
    check(race.result == Result.FAILED && expired.contains(token("launch")), "time limit expires running handler");
    Handler.advance(2000);
    check(Handler.later.isEmpty() && warnings == 1, "expiration fallback");

    var cancel = make("stop", false);
    var cancelled = start(cancel);
    long old = token("stop");
    cancel.onStopped();
    cancel.onStopped();
    Handler.run();
    check(Collections.frequency(expired, old) == 1 && cancelled.result == Result.FAILED, "WorkManager stop once");
    TaskRuntime.expired(old);
    var retry = start(make("stop", false));
    TaskRuntime.complete(old, true);
    Handler.run();
    check(token("stop") != old && retry.result == null, "stale completion");
    TaskRuntime.complete(token("stop"), true);
    Handler.run();

    TaskRuntime.select(-1);
    var stalled = start(make("startup", false));
    Handler.advance(15000);
    check(stalled.result == Result.RETRY && destroys == 3, "startup timeout can retry");
    var limit = make("last", false);
    limit.params.attempts = 2;
    var last = start(limit);
    Handler.advance(15000);
    check(last.result == Result.FAILED && destroys == 4, "startup retries bounded");

    var finalJob = start(make("worker", true));
    TaskRuntime.select(worker);
    Handler.run();
    shutdownReplies = false;
    TaskRuntime.complete(token("worker-process"), true);
    Handler.run();
    check(finalJob.result == Result.OK && destroys == 4, "wait for worker to detach");
    Handler.advance(2000);
    check(destroys == 5 && Handler.later.isEmpty(), "shutdown fallback");
    System.out.println("Background tasks " + checked + "/" + checked);
  }
}
JAVA
} > "$dir/WorkerTest.java"
javac -encoding UTF-8 -d "$dir" "$dir/WorkerTest.java"
java -cp "$dir" WorkerTest
