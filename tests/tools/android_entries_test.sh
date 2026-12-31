#!/bin/sh
# Exercise the real entry methods with Android and JNI boundaries recorded.
set -eu
cd "$(dirname "$0")/../.."
src=flutter/android/src/main/java/dev/swift_host
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
{
cat <<'JAVA'
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

class Entries {
  static final class Bundle {}
  static class Intent {
    static final int FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY = 0x100000;
    int flags;
    int getFlags() { return flags; }
    String getData() { return "demo://return"; }
    String getStringExtra(String key) { return key; }
  }
  static class Activity {
    final Intent intent = new Intent();
    Intent getIntent() { return intent; }
    void onCreate(Bundle state) {}
    void finish() {}
  }
  static boolean ready;
  static class SceneState {
    static boolean canDeliver() { return ready; }
  }
  static class Context {}
  static class Store {
    static final Store disk = new Store();
    final List<String> answers = new ArrayList<>();
    static Store read(Context context) { return disk; }
    void write(Context context) {}
  }
  static class JSONArray extends ArrayList<String> {
    JSONArray() {}
    JSONArray(List<String> items) { super(items); }
  }
  static class WebTab {
    static int redirects;
    static void redirect(String uri) { redirects++; }
  }
  static class Activities {
    static int shortcuts;
    static void result(int id, byte[] bytes) { if (bytes != null) shortcuts++; }
  }
  static class Notifications {
    static int taps;
    static void open(Activity activity, String value, String button) { taps++; }
JAVA
sed -n '/^  private static synchronized JSONArray takeAnswers(/,/^  }/p' "$src/Notifications.java"
cat <<'JAVA'
  }
  static class Shortcuts {
JAVA
sed -n '/^  private static final ArrayDeque<JSONArray> taps/,/^  static boolean set(/ { /^  static boolean set(/d;p; }' "$src/Shortcuts.java"
echo '  }'
for activity in NotificationActivity WebCallback; do
  sed -n '/^public final class /,$p' "$src/$activity.java" | sed 's/^public final class /static final class /'
done
cat <<'JAVA'
  public static void main(String[] args) throws IOException {
    List<String> failures = new ArrayList<>();
    var context = new Context();
    Store.disk.answers.add("open");
    Shortcuts.taps.add(new JSONArray());
    Shortcuts.listen(4);
    if (!Notifications.takeAnswers(context).isEmpty() || Store.disk.answers.isEmpty())
      failures.add("notification drained before restoration");
    if (Activities.shortcuts != 0) failures.add("shortcut delivered before restoration");
    ready = true;
    Shortcuts.deliver();
    Shortcuts.deliver();
    if (Activities.shortcuts != 1) failures.add("shortcut not delivered once");
    if (!Notifications.takeAnswers(context).equals(List.of("open")) || !Notifications.takeAnswers(context).isEmpty())
      failures.add("notification not delivered once");
    for (Activity activity : List.of(new NotificationActivity(), new WebCallback())) {
      activity.onCreate(null);
      activity.onCreate(new Bundle());
      activity.intent.flags = Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY;
      activity.onCreate(null);
    }
    if (Notifications.taps != 1) failures.add("notification replayed from history");
    if (WebTab.redirects != 1) failures.add("browser callback replayed");
    if (!failures.isEmpty()) throw new AssertionError(failures);
    System.out.println("Startup entry ordering and callback recreation passed");
  }
}
JAVA
} > "$dir/Entries.java"
java "$dir/Entries.java"
