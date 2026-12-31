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
  @interface Nullable {}
  static final class Bundle {}
  static class Uri {
    static class Builder {
      final List<String> path = new ArrayList<>();
      Builder scheme(String s) { return this; }
      Builder authority(String s) { return this; }
      Builder appendPath(String s) { path.add(s); return this; }
      String build() { return String.join("/", path); }
    }
  }
  static class Intent {
    static final int FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY = 0x100000;
    static final int FLAG_ACTIVITY_NEW_TASK = 0x10000000, FLAG_ACTIVITY_RESET_TASK_IF_NEEDED = 0x200000;
    final Map<String, String> extras = new HashMap<>();
    Class<?> target;
    String data = "demo://return";
    int flags;
    Intent() {}
    Intent(Context c, Class<?> target) { this.target = target; }
    Intent setData(String value) { data = value; return this; }
    Intent addFlags(int value) { flags |= value; return this; }
    Intent setPackage(String value) { return this; }
    Intent putExtra(String key, String value) { extras.put(key, value); return this; }
    int getFlags() { return flags; }
    String getData() { return data; }
    String getStringExtra(String key) { return extras.get(key); }
  }
  static class PendingIntent {
    static final int FLAG_IMMUTABLE = 1, FLAG_UPDATE_CURRENT = 2;
    final Intent intent;
    PendingIntent(Intent intent) { this.intent = intent; }
    static PendingIntent getActivity(Context c, int code, Intent intent, int flags) { return new PendingIntent(intent); }
  }
  static class Notification {
    static class Action {
      static class Builder {
        final PendingIntent intent;
        Builder(Object icon, String title, PendingIntent intent) { this.intent = intent; }
        PendingIntent build() { return intent; }
      }
    }
    final List<PendingIntent> actions = new ArrayList<>();
    void addAction(PendingIntent intent) { actions.add(intent); }
  }
  static class NotificationManager { void cancel(String id, int number) {} }
  static class ActivityManager {
    static class AppTask {
      int id;
      AppTask getTaskInfo() { return this; }
      void moveToFront() { moved++; }
    }
    List<AppTask> getAppTasks() { return List.of(new AppTask()); }
  }
  static class ActivityPluginBinding { Activity getActivity() { return new Activity(); } }
  static class SwiftHostPlugin {
    static ActivityPluginBinding binding;
    static ActivityPluginBinding activeActivity() { return binding; }
  }
  static int launched, moved;
  static class Activity extends Context {
    Intent intent = new Intent();
    final Intent launcher = new Intent();
    Intent getIntent() { return intent; }
    int getTaskId() { return 0; }
    String getPackageName() { return "sample"; }
    Activity getPackageManager() { return this; }
    Intent getLaunchIntentForPackage(String name) { return launcher; }
    void startActivity(Intent value) {
      if (value != launcher || (value.flags & Intent.FLAG_ACTIVITY_NEW_TASK) == 0 || Store.disk.answers.isEmpty())
        throw new AssertionError("button must save the answer before starting the launcher task");
      launched++;
    }
    <T> T getSystemService(Class<T> type) {
      return type.cast(type == ActivityManager.class ? new ActivityManager() : new NotificationManager());
    }
    void onCreate(Bundle state) {}
    void finish() {}
  }
  static boolean ready;
  static class SceneState {
    static boolean canDeliver() { return ready; }
  }
  static class Context {}
  static class Log {
    static void e(String tag, String message, Throwable... errors) { throw new AssertionError(message); }
  }
  static class JSONException extends Exception {}
  static class JSONObject {
    final Map<String, Object> fields = new HashMap<>();
    JSONObject(String id) { fields.put("id", id); }
    JSONObject() {}
    JSONObject put(String name, Object value) { fields.put(name, value); return this; }
    JSONObject putOpt(String name, Object value) throws JSONException { return put(name, value); }
    String optString(String name) { return (String) fields.get(name); }
    JSONArray optJSONArray(String name) { return (JSONArray) fields.get(name); }
    public String toString() { return optString("id"); }
  }
  static class Store {
    static final Store disk = new Store();
    final List<JSONObject> answers = new ArrayList<>();
    static Store read(Context context) { return disk; }
    void write(Context context) throws IOException {}
  }
  static class JSONArray extends ArrayList<JSONObject> {
    JSONArray() {}
    JSONArray(List<JSONObject> items) { super(items); }
    int length() { return size(); }
    JSONObject optJSONObject(int i) { return get(i); }
  }
  static class WebTab {
    static int redirects;
    static void redirect(String uri) { redirects++; }
  }
  static class Activities {
    static int shortcuts;
    static void result(int id, byte[] bytes) { if (bytes != null) shortcuts++; }
JAVA
sed -n '/^  static void showApp(/,/^  }/p' "$src/Activities.java"
cat <<'JAVA'
  }
  static class Notifications {
    static final String TAG = "test";
    static final int NUMBER = 1, WAITING = 2;
    static boolean isListening = true;
    static final JSONArray delivered = new JSONArray();
    static void event(int type) {
      try { delivered.addAll(takeAnswers(new Context())); }
      catch (IOException e) { throw new AssertionError(e); }
    }
    static void addButtons(Context context, Notification builder, JSONObject record, JSONObject categories) {
JAVA
# Use the action construction from show(), then the real pending intent,
# response storage and delivery methods. Android IPC stops at the launcher.
sed -n '/^    JSONArray buttons = categories.optJSONArray/,/^    }/p' "$src/Notifications.java"
echo '    }'
sed -n '
  /^  private static PendingIntent openIntent(/,/^  }/p
  /^  static void open(/,/^  }/p
  /^  static void sceneReady(/,/^  }/p
  /^  private static synchronized JSONArray takeAnswers(/,/^  }/p
' "$src/Notifications.java"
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
    // Swift sends an id and title even for an action without .foreground.
    // Start with a listener in the process but no window.
    Notification builder = new Notification();
    JSONObject record = new JSONObject("reminder").put("category", "task");
    var buttons = new JSONArray(List.of(new JSONObject("snooze").put("title", "Later")));
    Notifications.addButtons(context, builder, record, new JSONObject().put("task", buttons));
    Intent click = builder.actions.get(0).intent;
    if (click.target != NotificationActivity.class || !"reminder/snooze".equals(click.data))
      failures.add("notification button is not a separate activity intent");
    var notification = new NotificationActivity();
    notification.intent = click;
    notification.onCreate(null);
    if (launched != 1 || !Notifications.delivered.isEmpty()) failures.add("button did not launch and wait");
    Shortcuts.taps.add(new JSONArray());
    Shortcuts.listen(4);
    if (!Notifications.takeAnswers(context).isEmpty() || Store.disk.answers.isEmpty())
      failures.add("notification drained before restoration");
    if (Activities.shortcuts != 0) failures.add("shortcut delivered before restoration");
    ready = true;
    Shortcuts.deliver();
    Shortcuts.deliver();
    if (Activities.shortcuts != 1) failures.add("shortcut not delivered once");
    Notifications.sceneReady();
    Notifications.sceneReady();
    if (Notifications.delivered.size() != 1 || !Notifications.takeAnswers(context).isEmpty())
      failures.add("notification not delivered once");
    JSONObject answer = Notifications.delivered.get(0);
    if (!"snooze".equals(answer.optString("button")) || !"reminder".equals(answer.fields.get("notification").toString()))
      failures.add("lost notification or action identifier");
    SwiftHostPlugin.binding = new ActivityPluginBinding();
    var callback = new WebCallback();
    callback.onCreate(null);
    for (Activity activity : List.of(notification, callback)) {
      activity.onCreate(new Bundle());
      activity.intent.flags = Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY;
      activity.onCreate(null);
    }
    if (Notifications.delivered.size() != 1 || moved != 0) failures.add("notification replayed from history");
    notification.intent = Notifications.openIntent(context, record, null).intent;
    notification.onCreate(null);
    if (moved != 1 || launched != 1 || Notifications.delivered.size() != 2 ||
        Notifications.delivered.get(1).optString("button") != null) failures.add("body tap did not foreground the active task");
    if (WebTab.redirects != 1) failures.add("browser callback replayed");
    if (!failures.isEmpty()) throw new AssertionError(failures);
    System.out.println("Notification action launch, startup entry ordering and callback recreation passed");
  }
}
JAVA
} > "$dir/Entries.java"
java "$dir/Entries.java"
