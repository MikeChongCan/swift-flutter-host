#!/bin/sh
# Run the activity, document and media paths on the JVM. Only the Android
# boundaries and the clock interval are substituted. Use real files and threads.
set -eu
cd "$(dirname "$0")/../.."
src=flutter/android/src/main/java/dev/swift_host
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
{
cat <<'JAVA'
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import java.util.function.*;

class Writes {
  static Path input, output;
  static final List<String> replies = new ArrayList<>();
  static final List<Integer> dismissed = new ArrayList<>();
  static class Queue extends ConcurrentLinkedQueue<Runnable> {
    final ExecutorService jobs = Executors.newSingleThreadExecutor();
    boolean live;
    void execute(Runnable task) { if (live) jobs.execute(task); else add(task); }
    void post(Runnable task) { add(task); }
    void postDelayed(Runnable task, int ms) { add(task); }
    void drain() { while (!isEmpty()) remove().run(); }
  }
  static class JSONObject {
    final String action;
    JSONObject() { this(""); }
    JSONObject(String text) { action = text; }
    JSONObject put(String key, String value) { return key.equals("name") ? new JSONObject(value) : this; }
    JSONArray optJSONArray(String key) { return strict ? new JSONArray().put("true") : null; }
    JSONArray getJSONArray(String key) {
      return new JSONArray().put(switch (key) {
        case "action" -> action;
        case "files" -> input.toString();
        case "folder" -> Boolean.toString(strict);
        case "destination" -> "content://test/document";
        default -> throw new AssertionError(key);
      });
    }
  }
  static class JSONArray extends ArrayList<String> {
    JSONArray put(String value) { add(value); return this; }
    JSONArray put(JSONObject item) { return put(item.action); }
    String getString(int index) { return get(index); }
    int length() { return size(); }
    boolean getBoolean(int index) { return Boolean.parseBoolean(get(index)); }
    boolean optBoolean(int index) { return getBoolean(index); }
  }
  static class Activity { static final int RESULT_OK = -1; }
  static class ActivityPluginBinding {
    Object getActivity() { return this; }
    void addActivityResultListener(Object l) {}
    void removeActivityResultListener(Object l) {}
    void addRequestPermissionsResultListener(Object l) {}
    void removeRequestPermissionsResultListener(Object l) {}
  }
  static class SwiftHostPlugin { static ActivityPluginBinding activeActivity() { return new ActivityPluginBinding(); } }
  static class Shortcuts {
    static boolean set(Object a, JSONObject b) { throw new AssertionError(); }
    static void listen(int id) { throw new AssertionError(); }
  }
  static class CameraOutput {
    static Object permission;
    static boolean available(Object a) { return false; }
    static JSONArray complete(boolean ok) { return new JSONArray(); }
    static void begin(Object a, int id) { Activities.finish(id, new JSONArray().put("camera")); }
  }
  static class ShareTarget {
    static void prepare(int id, JSONObject options) {
      Activities.main.post(() -> Activities.finish(id, new JSONArray().put("share")));
    }
    static void clear() {}
  }
  static class WebTab {
    static void launch(Object a, int id, JSONObject options) { Activities.finish(id, new JSONArray().put("web")); }
    static void close(JSONArray values) { throw new AssertionError(); }
    static void clear() {}
  }
  static class Log {
    static final AtomicInteger exhausted = new AtomicInteger();
    static void w(String tag, String text) {
      if (text.contains("readers are blocked")) exhausted.incrementAndGet();
      System.out.println(text);
    }
  }
  static class Activities {
    static final Activities listener = new Activities();
    static final Queue worker = new Queue(), main = new Queue();
    static boolean impact(JSONObject o) { return false; }
    static void result(int id, byte[] values) {
      if (id < 0) { dismissed.add(-id); return; }
      replies.add(id + ":" + (values == null ? "error" : new String(values, StandardCharsets.UTF_8)));
      // FileDialogs removes the temporary export when Swift receives the result.
      if (id == 21 || id == 23) {
        try { Files.delete(input); } catch (IOException e) { throw new AssertionError(e); }
      }
    }
JAVA
sed -n '/^  static ActivityPluginBinding owner;/,/^  static void showApp(/{ /^  static void showApp(/!p; }
        /^  static void attach(/,/^  private static boolean impact(/{ /native void result/d; /private static boolean impact/!p; }
        /^  static boolean start(/,$p' "$src/Activities.java" | sed 's/@Override //'
grep -q 'IDLE_MILLIS = 60_000;' "$src/ProviderRead.java"
sed -n '/^class ProviderRead/,$p' "$src/ProviderRead.java" | sed 's/^class ProviderRead/static class ProviderRead/;s/60_000/450/'
cat <<'JAVA'
  static class MediaPicker {
    static final List<String> choices = new ArrayList<>();
    static void picked(int id, byte[] data) {
      choices.add(id + ":" + (data == null ? "none" : new String(data, StandardCharsets.UTF_8)));
    }
    static void choose(int id, String name) {
      open = id;
      check(new MediaPicker().onActivityResult(FIRST_CODE + id, Activity.RESULT_OK, new Intent(name)), "photo picker");
    }
JAVA
sed -n '/^  private static final int FIRST_CODE/,/^  private MediaPicker()/p
        /^  static void endWithoutChoice()/,/^  private static native void picked(/{ /native void picked(/!p; }
        /^  public boolean onActivityResult(/,$p' "$src/MediaPicker.java" | sed 's/@Nullable//g;s/@Keep//g'
cat <<'JAVA'
  record Uri(String value) {
    static Uri parse(String value) { return new Uri(value); }
    String getScheme() { return value.split(":")[0]; }
    String getAuthority() { return "test"; }
    String label() { return value.substring(value.lastIndexOf('/') + 1); }
    public String toString() { return value; }
  }
  static Uri item(String name) { return Uri.parse("content://test/" + name); }
  interface ClipData {
    int getItemCount();
    Intent getItemAt(int index);
  }
  record Intent(String... names) implements ClipData {
    Uri getData() { return item(names[0]); }
    Intent getClipData() { return this; }
    public int getItemCount() { return names.length; }
    public Intent getItemAt(int index) { return new Intent(names[index]); }
    Uri getUri() { return getData(); }
  }
  static class OpenedFiles { static String type(String name) { return "text/plain"; } }
  static class OpenableColumns { static String DISPLAY_NAME = "name"; }
  static class Document {
    static String COLUMN_DOCUMENT_ID = "id", COLUMN_MIME_TYPE = "type", COLUMN_DISPLAY_NAME = "name", MIME_TYPE_DIR = "dir";
  }
  static class DocumentsContract {
    static String getTreeDocumentId(Uri target) { return "root"; }
    static String getDocumentId(Uri target) { return target.label(); }
    static Uri buildDocumentUriUsingTree(Uri target, String id) { return item(id); }
    static Uri buildChildDocumentsUriUsingTree(Uri target, String id) { return item("list"); }
    static Uri createDocument(Object resolver, Uri parent, String type, String name) { return item(name); }
  }
  static class SystemServices { static final ContentResolver context = new ContentResolver(); }
  static class CancellationSignal {
    volatile boolean cancelled;
    void cancel() { cancelled = true; }
  }
  record Cursor(Uri uri) implements Closeable {
    public void close() {}
    boolean moveToFirst() { return true; }
    boolean moveToNext() { return false; }
    boolean isNull(int index) { return false; }
    String getString(int index) { return uri.label(); }
  }
  static volatile CountDownLatch entered, release, closed;
  static volatile CancellationSignal waiting;
  static final AtomicInteger active = new AtomicInteger(), peak = new AtomicInteger();
  static final List<String> queried = new CopyOnWriteArrayList<>();
  static boolean strict, outputFails;
  static File cache;
  static void hold() {
    var latch = release;
    entered.countDown();
    while (true) try { latch.await(); return; } catch (InterruptedException ignored) {}
  }
  record AssetFileDescriptor(InputStream stream) implements Closeable {
    InputStream createInputStream() throws IOException { return stream; }
    public void close() throws IOException { stream.close(); }
  }
  static class ContentResolver {
    static final String SCHEME_CONTENT = "content";
    ContentResolver getContentResolver() { return this; }
    File getCacheDir() { return cache; }
    String getType(Uri uri) { return "text/plain"; }
    Cursor query(Uri uri, String[] columns, Object a, Object b, Object c, CancellationSignal... signals) {
      queried.add(uri.label());
      if ("query".equals(uri.label())) {
        waiting = signals.length == 0 ? null : signals[0];
        hold();
      }
      return new Cursor(uri);
    }
    AssetFileDescriptor openAssetFileDescriptor(Uri uri, String mode, CancellationSignal signal) throws IOException {
      waiting = signal;
      return new AssetFileDescriptor(openInputStream(uri));
    }
    InputStream openInputStream(Uri uri) throws IOException {
      String key = uri.label();
      if (key.equals("export")) return Files.newInputStream(output);
      if (key.equals("open")) hold();
      if (key.equals("slow")) peak.accumulateAndGet(active.incrementAndGet(), Math::max);
      return new InputStream() {
        int index;
        final CountDownLatch onClose = closed;
        public int read() { throw new AssertionError("expected block reads"); }
        @Override public int read(byte[] bytes, int start, int length) throws IOException {
          if (index == 4) return -1;
          if (index == 1) {
            if (key.equals("read")) hold();
            if (key.equals("fail")) throw new IOException("read failed");
            if (key.equals("zero")) return 0;
          }
          if (key.equals("slow")) try { Thread.sleep(165); } catch (InterruptedException e) { throw new IOException(e); }
          bytes[start] = (byte)('A' + index++);
          return 1;
        }
        public void close() throws IOException {
          if (key.equals("slow")) active.decrementAndGet();
          if (!key.equals("ok")) onClose.countDown();
          if (key.equals("close")) throw new IOException("closed after EOF");
        }
      };
    }
    OutputStream openOutputStream(Uri uri, String mode) throws IOException {
      if (!mode.equals("wt")) throw new AssertionError(mode);
      return new FilterOutputStream(Files.newOutputStream(output)) {
        public void close() throws IOException {
          super.close();
          if (outputFails) throw new IOException("commit failed");
        }
      };
    }
  }
  static class Documents {
    static void pick(int id, String kind, JSONObject options) {}
JAVA
sed -n '/^  private static ContentResolver resolver()/,$p' "$src/Documents.java"
cat <<'JAVA'
  static void start(int id, String action) {
    if (!Activities.start(id, action.getBytes(StandardCharsets.UTF_8))) throw new AssertionError(action);
  }
  static void check(boolean ok, String label) {
    if (!ok) throw new AssertionError(label + " pending=" + Activities.pending + " replies=" + replies);
  }
  static void pick(int id, String... names) {
    start(id, "open");
    check(Activities.listener.onActivityResult(Activities.code(id), -1, new Intent(names)), "missed choice");
  }
  static void await(BooleanSupplier ready, String label) throws Exception {
    long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3);
    while (!ready.getAsBoolean()) {
      check(System.nanoTime() < deadline, "timeout " + label);
      Thread.sleep(4);
      Activities.main.drain();
    }
  }
  static String answer(int id) throws Exception {
    await(() -> replies.stream().anyMatch(s -> s.startsWith(id + ":")), "answer " + id);
    return replies.stream().filter(s -> s.startsWith(id + ":")).findFirst().get().split(":", 2)[1];
  }
  static void copied(int id, String... names) throws Exception {
    String result = answer(id);
    check(result.startsWith("["), "copy failed");
    String[] paths = result.substring(1, result.length() - 1).split(", ");
    check(paths.length == names.length, "missing item");
    for (int i = 0; i < paths.length; i++) {
      Path path = Path.of(paths[i]);
      check(path.getFileName().toString().equals(names[i]) && Files.readString(path).equals("ABCD"), "wrong data");
    }
    Documents.remove(new File(paths[0]).getParentFile().getParentFile());
  }
  static boolean empty() {
    File[] batches = new File(cache, "swift-import").listFiles();
    return batches == null || batches.length == 0;
  }
  static void reset() {
    entered = new CountDownLatch(1);
    release = new CountDownLatch(1);
    closed = new CountDownLatch(1);
    waiting = null;
  }
  static void films() throws Exception {
    ExecutorService callers = Executors.newFixedThreadPool(12);
    CountDownLatch ready = new CountDownLatch(12);
    List<Future<Boolean>> copies = new ArrayList<>();
    for (int i = 0; i < 12; i++) {
      Path file = cache.toPath().resolve("film-" + i);
      copies.add(callers.submit(() -> {
        ready.countDown();
        if (!ready.await(3, TimeUnit.SECONDS)) return false;
        return MediaPicker.copy(item("slow").toString().getBytes(), file.toString().getBytes())
            && Files.readString(file).equals("ABCD");
      }));
    }
    callers.shutdown();
    int ok = 0;
    for (var copy : copies) if (copy.get(6, TimeUnit.SECONDS)) ok++;
    check(ok == 12 && peak.get() == 4 && active.get() == 0, "healthy media " + ok + "/12, peak " + peak);
  }
  static void occupy(int count) throws Exception {
    entered = new CountDownLatch(count);
    for (int i = 0; i < count; i++) new ProviderRead<Boolean>(7000).start(() -> { hold(); return true; });
    check(entered.await(2, TimeUnit.SECONDS), "occupy readers");
  }
  static void probe(String key) throws Exception {
    reset();
    Activities.worker.live = true;
    var binding = new ActivityPluginBinding();
    Activities.attach(binding);
    if (key.equals("media")) {
      byte[] path = output.toString().getBytes();
      Files.deleteIfExists(output);
      check(MediaPicker.copy(item("close").toString().getBytes(), path) &&
            Files.readString(output).equals("ABCD"), "photo close");
      Files.delete(output);
      check(!MediaPicker.copy(item("fail").toString().getBytes(), path) && !Files.exists(output), "partial photo");
      check(!CompletableFuture.supplyAsync(() -> MediaPicker.copy(item("read").toString().getBytes(), path))
          .get(3, TimeUnit.SECONDS) && !Files.exists(output), "photo read did not time out");
      release.countDown();
    } else if (key.equals("metadata")) {
      MediaPicker.choose(1, "query");
      check(entered.await(2, TimeUnit.SECONDS), "first photo query");
      MediaPicker.choose(2, "ok");
      await(() -> !MediaPicker.choices.isEmpty(), "second photo");
      check(MediaPicker.choices.equals(List.of("2:[ok]")), "second photo blocked");
      MediaPicker.endWithoutChoice();
      release.countDown();
      Thread.sleep(75);
      Activities.main.drain();
      check(MediaPicker.choices.equals(List.of("2:[ok]", "1:none")), "late metadata");
    } else if (key.equals("output")) {
      Files.writeString(input, "nonempty");
      outputFails = true;
      check(Documents.write(new JSONObject("write")) == null, "provider close was ignored");
      strict = true;
      check(Documents.write(new JSONObject("write")) == null, "move accepted failed close");
      outputFails = false;
      check(Documents.write(new JSONObject("write")) != null, "verified write");
    } else if (key.equals("close") || key.equals("slow")) {
      long began = System.nanoTime();
      pick(31, "ok", key);
      copied(31, "ok", key);
      check(closed.getCount() == 0, "source was never closed");
      if (key.equals("slow")) check(System.nanoTime() - began > 450_000_000, "short transfer");
    } else if (key.equals("receive")) {
      ProviderRead<File> share = new ProviderRead<>();
      File file = share.start(() -> Documents.receive(share, item("close"), 0)).get(3, TimeUnit.SECONDS);
      check(file != null && Files.readString(file.toPath()).equals("ABCD"), "shared close");
      Documents.remove(file.getParentFile().getParentFile());
      ProviderRead<File> drop = new ProviderRead<>();
      check(drop.start(() -> {
        Documents.receive(drop, item("ok"), 0);
        return Documents.receive(drop, item("fail"), 1);
      }).get(3, TimeUnit.SECONDS) == null && empty(), "partial drop");
    } else if (key.equals("films")) {
      films();
    } else if (key.equals("metadata-priority")) {
      occupy(4);
      MediaPicker.choose(1, "ok");
      await(() -> !MediaPicker.choices.isEmpty(), "metadata behind films");
      check(MediaPicker.choices.equals(List.of("1:[ok]")), "metadata rejected during copies");
    } else if (key.equals("fifo")) {
      occupy(3);
      CountDownLatch gate = new CountDownLatch(1), running = new CountDownLatch(1);
      new ProviderRead<Boolean>(7000).start(() -> { running.countDown(); gate.await(); return true; });
      check(running.await(2, TimeUnit.SECONDS), "fourth reader");
      List<Integer> order = new CopyOnWriteArrayList<>();
      List<CompletableFuture<Integer>> jobs = new ArrayList<>();
      for (int i = 0; i < 6; i++) {
        int next = i;
        jobs.add(new ProviderRead<Integer>(200).start(() -> { order.add(next); return next; }));
      }
      Thread.sleep(300); // The queue wait exceeds the idle limit.
      check(order.isEmpty() && jobs.stream().noneMatch(Future::isDone), "waiting consumed the idle budget");
      gate.countDown();
      for (int i = 0; i < jobs.size(); i++) check(Objects.equals(jobs.get(i).get(2, TimeUnit.SECONDS), i), "queued result");
      check(order.equals(List.of(0, 1, 2, 3, 4, 5)), "queue order " + order);
    } else if (key.equals("waiting-cancel")) {
      occupy(4);
      pick(31, "never");
      Thread.sleep(90);
      Activities.main.drain();
      check(replies.isEmpty(), "fifth failed before cancellation");
      Activities.cancelPending();
      Activities.cancelPending();
      check(answer(31).equals("[]") && empty(), "cancel while waiting");
      release.countDown();
      pick(32, "ok");
      copied(32, "ok");
      Thread.sleep(70);
      Activities.main.drain();
      check(replies.size() == 2 && queried.equals(List.of("ok")) && empty(), "cancelled work reached the provider");
    } else if (key.equals("session-cancel")) {
      entered = new CountDownLatch(4);
      for (int id = 31; id < 35; id++) pick(id, "read");
      check(entered.await(2, TimeUnit.SECONDS), "session readers");
      for (int id = 35; id < 43; id++) pick(id, "never");
      Activities.cancelPending();
      for (int id = 31; id < 43; id++) check(answer(id).equals("[]"), "session cancellation");
      pick(43, "ok");
      copied(43, "ok");
      release.countDown();
      await(Writes::empty, "session files");
      Activities.main.drain();
      check(replies.size() == 13 && !queried.contains("never"), "a cancellation started the next request");
    } else if (key.equals("abrupt")) {
      // FutureTask catches throwables. An exited worker must not retain an alarm
      // that could charge its slot again after another request took it.
      var abrupt = new ProviderRead<Boolean>(7000).start(() -> { throw new AssertionError("provider stopped"); });
      check(abrupt.get(1, TimeUnit.SECONDS) == null, "worker exited with no answer");
    } else if (key.equals("replacement")) {
      // Neither interrupt nor close unblocks these reads. Never release them.
      entered = new CountDownLatch(4);
      long began = System.nanoTime();
      for (int id = 31; id < 35; id++) pick(id, "read");
      check(entered.await(2, TimeUnit.SECONDS), "four readers");
      pick(35, "ok");
      copied(35, "ok");
      check(System.nanoTime() - began >= 400_000_000, "fifth ran before a slot was free");
      for (int id = 31; id < 35; id++) check(answer(id).equals("error"), "missing timeout");
      check(empty() && replies.size() == 5 && Log.exhausted.get() == 0, "abandoned files or false exhaustion");
    } else if (key.equals("last-reader")) {
      entered = new CountDownLatch(7);
      for (int id = 31; id < 38; id++) pick(id, "read");
      check(entered.await(2, TimeUnit.SECONDS), "seven stuck threads");
      for (int id = 31; id < 38; id++) check(answer(id).equals("error"), "missing timeout");
      CountDownLatch running = new CountDownLatch(1), gate = new CountDownLatch(1);
      new ProviderRead<Boolean>(7000).start(() -> { running.countDown(); gate.await(); return true; });
      check(running.await(2, TimeUnit.SECONDS), "last worker did not start");
      pick(38, "ok");
      Thread.sleep(80);
      Activities.main.drain();
      check(replies.size() == 7 && !queried.contains("ok"), "last worker busy but still healthy");
      gate.countDown();
      copied(38, "ok");
      check(Log.exhausted.get() == 0 && empty(), "false hard limit");
    } else if (key.equals("bounded")) {
      entered = new CountDownLatch(8);
      for (int id = 31; id < 39; id++) pick(id, "read");
      pick(39, "never");
      check(entered.await(2, TimeUnit.SECONDS), "eight stuck threads");
      for (int id = 31; id <= 39; id++) check(answer(id).equals("error"), "unanswered on exhaustion");
      check(Log.exhausted.get() > 0 && empty(), "missing capacity error or cleanup");
      int warnings = Log.exhausted.get();
      pick(40, "never");
      check(answer(40).equals("error") && Log.exhausted.get() > warnings, "hard limit not enforced");
      check(!queried.contains("never"), "ninth reader started");
      MediaPicker.choose(1, "ok");
      await(() -> !MediaPicker.choices.isEmpty(), "metadata during exhaustion");
      check(MediaPicker.choices.equals(List.of("1:[ok]")), "exhaustion crossed pools");
      release.countDown();
      Thread.sleep(100);
      pick(41, "ok");
      copied(41, "ok");
      check(replies.size() == 11 && empty(), "leaked worker or late result");
    } else if (key.equals("long")) {
      pick(31, "read");
      check(entered.await(2, TimeUnit.SECONDS), "first read");
      // Writing bytes does not update the enclosing directory's modification time.
      File root = new File(cache, "swift-import");
      File active = root.listFiles()[0], old = new File(root, "abandoned");
      check(active.setLastModified(1) && old.mkdir() && old.setLastModified(1), "age batches");
      pick(32, "ok");
      copied(32, "ok");
      check(active.exists() && !old.exists(), "pruned an active batch or kept an abandoned one");
      release.countDown();
      answer(31);
      pick(33, "ok");
      copied(33, "ok");
      copied(31, "read");
    } else if (key.equals("second")) {
      pick(31, "read");
      check(entered.await(2, TimeUnit.SECONDS), "first read");
      check(Activities.pending == 0, "picker still owns a window while reading");
      check(!Activities.listener.onActivityResult(Activities.code(31), -1, new Intent("ok")), "replayed result");
      start(32, "open");
      Activities.detach(binding);
      Activities.attach(new ActivityPluginBinding());
      check(Activities.listener.onActivityResult(Activities.code(32), -1, new Intent("ok")), "selection after rotation");
      copied(32, "ok");
      check(replies.size() == 1 && dismissed.equals(List.of(31, 32)), "second did not finish independently");
      Files.writeString(input, "export while importing");
      start(33, "write");
      check(answer(33).equals("[content://test/document]") && Files.readString(output).equals("export while importing"),
          "write stuck behind reader");
      int next = 34;
      for (String operation : List.of("share", "camera", "web")) {
        start(next, operation);
        check(answer(next++).equals("[" + operation + "]"), operation + " stuck behind reader");
      }
      release.countDown();
      copied(31, "read");
      check(replies.size() == 6, "second reply repeated");
    } else if (key.equals("cancel") || key.equals("queued")) {
      boolean queued = key.equals("queued");
      pick(31, queued ? "ok" : "read");
      if (queued) {
        for (int i = 0; i < 200 && Activities.main.isEmpty(); i++) Thread.sleep(5);
        check(!Activities.main.isEmpty(), "completion not queued");
      } else check(entered.await(2, TimeUnit.SECONDS), "first read");
      Activities.cancelPending();
      Activities.cancelPending();
      check(answer(31).equals("[]"), "no cancellation");
      start(32, "open");
      release.countDown();
      await(Writes::empty, "abandoned batch");
      check(Activities.pending == 32, "old result stole new presentation");
      Activities.cancelPending();
      check(answer(32).equals("[]") && replies.size() == 2, "late success");
    } else {
      long began = System.nanoTime();
      pick(31, "ok", key);
      check(answer(31).equals("error") && empty(), "expected error and no partial batch");
      if (!key.equals("fail")) check(System.nanoTime() - began >= 400_000_000, "early timeout");
      if (key.equals("open") || key.equals("query")) {
        await(() -> waiting != null && waiting.cancelled, "provider cancellation");
      } else check(closed.await(2, TimeUnit.SECONDS), "blocked source left open");
      pick(32, "ok");
      copied(32, "ok");
      release.countDown();
      if (key.equals("open")) check(closed.await(2, TimeUnit.SECONDS), "late source left open");
      Thread.sleep(75);
      Activities.main.drain();
      check(replies.size() == 2 && empty(), "late bytes or duplicate result");
    }
    System.out.println("PASS " + key);
  }
  public static void main(String[] args) throws Exception {
    cache = new File(args[0]);
    if (args.length > 1) {
      input = cache.toPath().resolve("export");
      output = cache.toPath().resolve("document");
      try { probe(args[1]); } catch (Throwable failure) { failure.printStackTrace(); System.exit(1); }
      System.exit(0);
    }
    String content = "new content".repeat(4000);
    input = Files.writeString(Path.of(args[0], "export"), content);
    output = Files.writeString(Path.of(args[0], "document"), "saved content");
    start(21, "write");
    Activities.cancelPending();
    start(22, "open"); // The replacement has a picker while the old write runs.
    Activities.worker.drain();
    Activities.main.drain();
    if (!Files.readString(output).equals(content) ||
        !replies.equals(List.of("21:[content://test/document]")) || Files.exists(input))
      throw new AssertionError("document length " + Files.size(output) + ", replies " + replies);
    Activities.cancelPending();
    Files.writeString(input, "other");
    output = Path.of(args[0], "absent", "document");
    start(23, "write");
    Activities.worker.drain();
    Activities.cancelPending(); // The provider returned but the reply is still queued.
    Activities.main.drain();
    if (!replies.equals(List.of("21:[content://test/document]", "22:[]", "23:error")) || Files.exists(input))
      throw new AssertionError(replies);
    output = Files.writeString(Path.of(args[0], "document"), "saved content");
    // A writer may return without creating the file, or supply a package
    // where this provider accepts a byte stream. Preserve the destination.
    for (int id : new int[]{24, 25}) {
      if (id == 25) Files.createDirectory(input);
      start(id, "write");
      Activities.worker.drain();
      Activities.main.drain();
      if (!Files.readString(output).equals("saved content") || !replies.remove(id + ":error"))
        throw new AssertionError("missing or unreadable export " + id + ", document length " + Files.size(output));
    }
    Files.delete(input);
    Files.createFile(input);
    start(26, "write");
    Activities.worker.drain();
    Activities.main.drain();
    if (Files.size(output) != 0 || !replies.contains("26:[content://test/document]")) throw new AssertionError(replies);
    System.out.println("Document writes, picker cancellation, provider error and missing or empty source passed");
  }
}
JAVA
} >"$out/Writes.java"
javac -d "$out" "$out/Writes.java"
java -cp "$out" Writes "$out"
status=0
for caseName in second close media metadata receive fail output cancel queued query open read zero slow long \
    films metadata-priority fifo waiting-cancel session-cancel abrupt replacement last-reader bounded; do
  mkdir "$out/$caseName"
  java -cp "$out" Writes "$out/$caseName" "$caseName" || status=1
done
exit "$status"
