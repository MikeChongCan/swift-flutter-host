#!/bin/sh
# Execute the Android clip parser and hover ordering with a JVM. The URI
# provider here only supplies test data. Gate 0 exercises Android grants.
set -eu
cd "$(dirname "$0")/../.."
src=flutter/android/src/main/java/dev/swift_host
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
{
cat <<'JAVA'
import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicReference;

class ClipTest {
  static class Log { static void w(String tag, String message) { System.out.println(message); } }
  static class CancellationSignal { void cancel() {} }
  record Uri(String text) {
    static Uri parse(String raw) { return new Uri(raw); }
    String getScheme() { return java.net.URI.create(text).getScheme(); }
    public String toString() { return text; }
  }
  static class Context {
    Context getContentResolver() { return this; }
    String getType(Uri file) { return "image/png"; }
  }
  static class ClipDescription {
    final String[] types;
    ClipDescription(String... types) { this.types = types; }
    int getMimeTypeCount() { return types.length; }
    String getMimeType(int index) { return types[index]; }
  }
  static class ClipData {
    record Item(CharSequence text, Object intent, Uri uri) {
      Item(CharSequence text) { this(text, null, null); }
      Item(Uri uri) { this(null, null, uri); }
      CharSequence getText() { return text; }
      Uri getUri() { return uri; }
    }
    final List<Item> items = new ArrayList<>();
    final String[] types;
    ClipData(String name, String[] types, Item item) { this.types = types; items.add(item); }
    int getItemCount() { return items.size(); }
    void addItem(Item item) { items.add(item); }
    Item getItemAt(int index) { return items.get(index); }
  }
  static class Intent {
    static final String ACTION_SEND_MULTIPLE = "multiple", EXTRA_TEXT = "text", EXTRA_STREAM = "files", EXTRA_SUBJECT = "subject";
    ArrayList<Uri> files = new ArrayList<>();
    ClipData clip;
    String getAction() { return ACTION_SEND_MULTIPLE; }
    String getType() { return "*/*"; }
    String getStringExtra(String key) { return "Test"; }
    ArrayList<Uri> getParcelableArrayListExtra(String key) { return files; }
    ArrayList<CharSequence> getCharSequenceArrayListExtra(String key) { return null; }
    CharSequence getCharSequenceExtra(String key) { return "Note"; }
    Uri getParcelableExtra(String key) { return files.get(0); }
    ClipData getClipData() { return clip; }
  }
  static class OpenedFiles {
    static String type(String file) { return "application/octet-stream"; }
    static Uri add(Context context, File file) { return Uri.parse("content://test/read/" + file.getName()); }
  }
  static class Documents {
    static File latest;
    static File newBatch() throws IOException { return latest = Files.createTempDirectory(root, "receive").toFile(); }
    static File receive(ProviderRead<?> read, Uri uri, int index) throws IOException {
      File batch = read.batch();
      check("content".equals(uri.getScheme()));
      if (uri.text.contains("denied")) throw new IOException();
      return Files.writeString(batch.toPath().resolve("item" + index), uri.text).toFile();
    }
    static void remove(File parent) {
      for (File file : parent.listFiles()) file.delete();
      parent.delete();
    }
  }
  static class DragEvent {
    float getX() { return 0; }
    float getY() { return 0; }
  }
JAVA
# The fixture supplies the bytes. Run the actual batch ownership and error cleanup.
sed -n '/^class ProviderRead/,/^  Cursor query(/{ /^  Cursor query(/!p; }' "$src/ProviderRead.java" |
    sed 's/^class ProviderRead/static class ProviderRead/'
sed -n '/^  private void closeSource(/,/^  }/p' "$src/ProviderRead.java"
echo '  }'
sed -n '/^final class TransferItems/,$p' "$src/TransferItems.java" | sed 's/^final class TransferItems/static final class TransferItems/'
sed -n '/^  private static final class Drag {/,/^  }$/p' "$src/Transfers.java"
cat <<'JAVA'
  static Path root;
  static int count;
  static void check(boolean ok) { if (!ok) throw new AssertionError("failed check " + count); count++; }
  static List<Map<String, String>> receive(Context context, TransferItems value) {
    ProviderRead<List<Map<String, String>>> read = new ProviderRead<>();
    return read.start(() -> value.read(context, read)).join();
  }
  public static void main(String[] args) {
    try { test(args); } catch (Throwable failure) { failure.printStackTrace(); System.exit(1); }
    System.exit(0);
  }
  static void test(String[] args) throws Exception {
    root = Paths.get(args[0]);
    Context context = new Context();
    Intent intent = new Intent();
    Uri a = Uri.parse("content://provider/a"), b = Uri.parse("content://provider/b");
    intent.files.add(a);
    intent.files.add(b);
    intent.clip = new ClipData("copy", new String[]{"text/plain"}, new ClipData.Item("Note"));
    intent.clip.addItem(new ClipData.Item(a));
    intent.clip.addItem(new ClipData.Item(b));
    var value = TransferItems.fromIntent(intent);
    check("Test".equals(value.subject));
    var items = receive(context, value);
    check(items.size() == 3);
    check(items.get(0).get("text").equals("Note"));
    check(items.get(1).get("mime").equals("image/png"));
    check(Files.readString(Path.of(items.get(2).get("file"))).equals(b.text));
    var clip = TransferItems.export(context, items);
    check(clip.getItemCount() == 3 && clip.types.length == 2);
    check(clip.getItemAt(1).getUri().getScheme().equals("content"));
    check(!clip.getItemAt(1).getUri().toString().contains(root.toString()));
    check(TransferItems.offered(new ClipDescription("image/png", "text/uri-list")).get(0).containsKey("file"));
    intent.files.add(Uri.parse("content://provider/denied"));
    check(receive(context, TransferItems.fromIntent(intent)) == null && !Documents.latest.exists());
    var bad = new ClipData("file", new String[]{"text/uri-list"}, new ClipData.Item(Uri.parse("file:///no-grant")));
    check(receive(context, TransferItems.fromClip(bad)) == null);
    var drag = new Drag("gesture", true);
    int first = ++drag.next;
    int second = ++drag.next;
    drag.answer(second, true);
    drag.answer(first, false);
    check(drag.accepts);
    int third = ++drag.next;
    drag.leave();
    drag.answer(third, true);
    check(!drag.accepts);
    drag.dropping = true;
    drag.answer(++drag.next, true);
    check(!drag.accepts);
    System.out.println("GATE clips DONE " + count + "/" + count);
  }
}
JAVA
} > "$folder/ClipTest.java"
java "$folder/ClipTest.java" "$folder"
