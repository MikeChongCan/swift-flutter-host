#!/bin/sh
# Run the activity and document methods on the JVM. Hold the file worker
# until the activity is gone. The provider writes an ordinary scratch file.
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
import java.util.*;

class Writes {
  static Path input, output;
  static final List<String> replies = new ArrayList<>();
  static class Queue extends ArrayDeque<Runnable> {
    void execute(Runnable task) { add(task); }
    void post(Runnable task) { add(task); }
    void drain() { while (!isEmpty()) remove().run(); }
  }
  static class JSONObject {
    final String action;
    JSONObject(String text) { action = text; }
    JSONArray optJSONArray(String key) { return null; }
    JSONArray getJSONArray(String key) {
      return new JSONArray().put(switch (key) {
        case "action" -> action;
        case "files" -> input.toString();
        case "folder" -> "false";
        case "destination" -> "content://test/document";
        default -> throw new AssertionError(key);
      });
    }
  }
  static class JSONArray extends ArrayList<String> {
    JSONArray put(String value) { add(value); return this; }
    String getString(int index) { return get(index); }
    int length() { return size(); }
    boolean getBoolean(int index) { return Boolean.parseBoolean(get(index)); }
    boolean optBoolean(int index) { return getBoolean(index); }
  }
  static class ActivityPluginBinding { Object getActivity() { return this; } }
  static class SwiftHostPlugin { static ActivityPluginBinding activeActivity() { return new ActivityPluginBinding(); } }
  static class Shortcuts {
    static boolean set(Object a, JSONObject b) { throw new AssertionError(); }
    static void listen(int id) { throw new AssertionError(); }
  }
  static class CameraOutput {
    static boolean available(Object a) { return false; }
    static void complete(boolean ok) { throw new AssertionError(); }
    static void begin(Object a, int id) { throw new AssertionError(); }
  }
  static class ShareTarget {
    static void prepare(int id, JSONObject options) { throw new AssertionError(); }
    static void clear() {}
  }
  static class WebTab {
    static void launch(Object a, int id, JSONObject options) { throw new AssertionError(); }
    static void close(JSONArray values) { throw new AssertionError(); }
    static void clear() {}
  }
  static class Log { static void w(String tag, String text) { throw new AssertionError(text); } }
  static class Activities {
    static final Queue worker = new Queue(), main = new Queue();
    static boolean impact(JSONObject o) { return false; }
    static void result(int id, byte[] values) {
      replies.add(id + ":" + (values == null ? "error" : new String(values, StandardCharsets.UTF_8)));
      // FileDialogs removes the temporary export when Swift receives the result.
      if (id == 21 || id == 23) {
        try { Files.delete(input); } catch (IOException e) { throw new AssertionError(e); }
      }
    }
JAVA
sed -n '/^  static ActivityPluginBinding owner;/,/^  static String action;/p
        /^  static void cancelPending(/,/^  }/p
        /^  static void finish(/,/^  static int code(/p
        /^  static boolean start(/,/^  }/p' "$src/Activities.java"
cat <<'JAVA'
  }
  record Uri(String value) {
    static Uri parse(String value) { return new Uri(value); }
    public String toString() { return value; }
  }
  static class OpenedFiles { static String type(String name) { throw new AssertionError(); } }
  static class DocumentsContract {
    static String getTreeDocumentId(Uri target) { throw new AssertionError(); }
    static Uri buildDocumentUriUsingTree(Uri target, String id) { throw new AssertionError(); }
    static Uri createDocument(Object resolver, Uri parent, String type, String name) { throw new AssertionError(); }
  }
  static class Documents {
    static void pick(int id, String kind, JSONObject options) {}
    static JSONArray verifiedFolderCopy(Uri folder, JSONArray files) { throw new AssertionError(); }
    static Documents resolver() { return new Documents(); }
    OutputStream openOutputStream(Uri uri, String mode) throws IOException {
      if (!mode.equals("wt")) throw new AssertionError(mode);
      return Files.newOutputStream(output);
    }
JAVA
sed -n '/^  static .* write(/,/^  }/p
        /^  private static void write(/,/^  }/p' "$src/Documents.java"
cat <<'JAVA'
  }
  static void start(int id, String action) {
    if (!Activities.start(id, action.getBytes(StandardCharsets.UTF_8))) throw new AssertionError(action);
  }
  public static void main(String[] args) throws Exception {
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
