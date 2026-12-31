#!/bin/sh
# Run the actual scheduling and delivery methods on the JVM. Keep the alarms
# and last written snapshot across simulated process death. The scheduler
# tests stop at Android IPC/JSON I/O, which need a device.
set -eu
cd "$(dirname "$0")/../.."
src=flutter/android/src/main/java/dev/swift_host
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
{
cat <<'JAVA'
package dev.swift_host;

import java.io.*;
import java.time.*;
import java.util.*;

final class Notifications {
  static long now = Instant.parse("2026-12-01T12:00:00Z").toEpochMilli();
  static final String TAG = "test";
  static final int WAITING = 0;
  static boolean isListening, foreground, granted = true;
  static int status(Context context) { return granted ? 2 : 1; }
  static boolean isInFront() { return foreground; }
  static class Build { static class VERSION { static int SDK_INT = 34; } }
  static class Manifest { static class permission { static String RECEIVE_BOOT_COMPLETED = "boot"; } }
  static boolean isDeclared(Context context, String permission) { return true; }
  static class Log {
    static void e(String tag, String message) { throw new AssertionError(message); }
    static void e(String tag, String message, Throwable cause) { throw new AssertionError(message, cause); }
  }
  static class Context {
    final AlarmManager manager = new AlarmManager();
    AlarmManager getSystemService(Class<AlarmManager> type) { return manager; }
  }
  static class SystemServices { static final Context context = new Context(); }
  static class PendingIntent {
    final String id;
    PendingIntent(String id) { this.id = id; }
  }
  static PendingIntent alarmIntent(Context context, String action) { return new PendingIntent(action); }
  static class AlarmManager {
    static final int RTC_WAKEUP = 0;
    final Map<String, Long> alarms = new HashMap<>();
    boolean exact, revokeDuringSet, killed;
    boolean canScheduleExactAlarms() { return exact; }
    void cancel(PendingIntent id) { alarms.remove(id.id); afterIPC(); }
    void cancel(Runnable listener) { alarms.remove("listener"); }
    void setWindow(int type, long at, long length, PendingIntent id) { alarms.put(id.id, at); afterIPC(); }
    void setExactAndAllowWhileIdle(int type, long at, PendingIntent id) {
      if (revokeDuringSet) throw new SecurityException();
      alarms.put(id.id, at);
      exactCalls++;
    }
    void setAndAllowWhileIdle(int type, long at, PendingIntent id) { alarms.put(id.id, at); }
    void setExact(int type, long at, String tag, Runnable listener, Handler main) { alarms.put("listener", at); }
    int exactCalls;
    // A process can end between two system calls.
    boolean stopWhenUnprotected;
    void afterIPC() {
      if (stopWhenUnprotected && !alarms.containsKey("WINDOW") && !alarms.containsKey("IDLE")) {
        killed = true;
        throw new Shutdown();
      }
    }
  }
  static class Shutdown extends Error {}
  static class Handler {
    final List<Runnable> ready = new ArrayList<>();
    long delay;
    void post(Runnable run) { ready.add(run); }
    void postDelayed(Runnable run, long ms) { delay = ms; }
    void removeCallbacks(Runnable run) { delay = 0; }
    void drain() { while (!ready.isEmpty()) ready.remove(0).run(); }
  }
  static final Handler main = new Handler();
  static final Runnable alarm = () -> refresh(SystemServices.context), timer = alarm;
  static class JSONException extends Exception {}
  static final class JSONObject {
    final Map<String, Object> values = new HashMap<>();
    JSONObject() {}
    JSONObject(JSONObject other) { values.putAll(other.values); }
    JSONObject put(String key, Object value) throws JSONException { values.put(key, value); return this; }
    boolean has(String k) { return values.containsKey(k); }
    String optString(String k) { return (String)values.getOrDefault(k, ""); }
    long optLong(String k) { return (long)values.getOrDefault(k, 0L); }
    String getString(String k) { return optString(k); }
    long getLong(String k) { return optLong(k); }
    int getInt(String k) { return (int)values.get(k); }
    JSONObject optJSONObject(String k) { return (JSONObject)values.get(k); }
    JSONObject getJSONObject(String k) { return optJSONObject(k); }
    Iterator<String> keys() { return values.keySet().iterator(); }
  }
  static final class JSONArray extends ArrayList<Object> {
    JSONArray() {}
    JSONArray(Collection<?> source) { super(source); }
    int length() { return size(); }
    String getString(int i) { return (String)get(i); }
    void put(Object value) { add(value); }
  }
  static Store disk = new Store();
  static boolean full;
  static final List<String> shown = new ArrayList<>();
  static int arrivals;
  static void event(int type) { arrivals++; }
  static void show(Context c, JSONObject record, JSONObject categories) {
    if (status(c) == 2) shown.add(record.optString("id"));
  }
JAVA
# Only substitute the clock and JSON deep copy. A test record's fields are immutable.
sed -n '
  /private static final long WINDOW =/p
  /private static final long RETRY =/p
  /private static final int LONGEST =/p
  /private static synchronized JSONArray takeArrivals(/,/^  }/p
  /private static synchronized void add(/,/^  }/p
  /private static synchronized JSONArray pending(/,/^  }/p
  /private static synchronized void remove(/,/^  }/p
  /static void refresh(/,/^  }/p
  /private static synchronized boolean deliver(/,/^  }/p
  /private static boolean moveWithZone(/,/^  }/p
  /private static void setAlarm(/,/^  }/p
  /private static final class Store {/,/static Store read(/ { /static Store read(/!p; }
' "$src/Notifications.java" | sed -e 's/@Nullable //g' -e 's/System.currentTimeMillis()/Notifications.now/g' \
  -e 's/new JSONObject(occurrence.toString())/new JSONObject(occurrence)/g' \
  -e 's/context.getNoBackupFilesDir()/new File(".")/g'
cat <<'JAVA'
    Store copy() {
      Store result = new Store();
      for (JSONObject record : pending) result.pending.add(new JSONObject(record));
      return result;
    }
    static Store read(Context c) { return disk.copy(); }
    void write(Context c) throws IOException {
      if (full) throw new IOException("ENOSPC");
      disk = copy();
    }
JAVA
sed -n '/void remove(String id)/,/^    }/p' "$src/Notifications.java"
cat <<'JAVA'
  }

  static final Context c = SystemServices.context;
  static final AlarmManager os = c.manager;
  static int checks;
  static final List<String> failures = new ArrayList<>();
  static void check(boolean yes, String message) {
    checks++;
    if (!yes) failures.add(message);
  }
  static JSONObject request(String id, long at) throws Exception {
    return new JSONObject().put("id", id).put("at", at);
  }
  static void stopProcess() {
    main.ready.clear();
    main.delay = 0;
    os.alarms.remove("listener");
    isListening = foreground = false;
  }
  static void wakeAt(long at, String message) {
    check(Objects.equals(os.alarms.get("WINDOW"), at) && Objects.equals(os.alarms.get("IDLE"), at),
          message + " wanted " + at + ", got " + os.alarms);
  }
  public static void main(String[] args) throws Exception {
    TimeZone.setDefault(TimeZone.getTimeZone("UTC"));
    long first = now + 120_000;
    add(c, request("a", first));
    stopProcess(); // Nothing posted to the main thread runs.
    wakeAt(first, "process ended immediately after successful add");
    refresh(c);
    os.stopWhenUnprotected = true;
    try { refresh(c); } catch (Shutdown killed) { stopProcess(); }
    os.stopWhenUnprotected = false;
    check(!os.killed, "refresh cancelled both durable alarms before replacing them");
    os.alarms.clear(); // Reboot or force-stop followed by launch.
    refresh(c);
    wakeAt(first, "restart");
    os.exact = true;
    os.revokeDuringSet = true;
    refresh(c);
    wakeAt(first, "permission revoked while scheduling");
    check(os.alarms.containsKey("listener"), "listener fallback on API 34");
    os.revokeDuringSet = false;
    refresh(c);
    check(os.exactCalls == 1 && !os.alarms.containsKey("listener"), "exact access granted");
    os.exact = false;
    Build.VERSION.SDK_INT = 31;
    refresh(c);
    check(main.delay == first - now, "API 31 in-process timer");
    full = true;
    try { add(c, request("a", first + 1)); throw new AssertionError("write failure ignored"); }
    catch (IOException expected) {} finally { full = false; }
    check(disk.pending.get(0).optLong("at") == first, "old request lost on write failure");
    wakeAt(first, "write failure delayed older alarm");

    for (int i = 1; i <= 550; i++) add(c, request("n" + i, first + i * 1000L));
    check(pending(c).length() == 551, "pending count above 500");
    main.drain();
    wakeAt(first, "first of 551");
    check(os.alarms.size() == 2, "constant number of system alarms");
    now -= 3600_000;
    refresh(c);
    check(shown.isEmpty(), "early delivery after clock moved back");
    now = first + 1000;
    refresh(c);
    check(shown.equals(List.of("a", "n1")), "oldest first when clock advances");
    wakeAt(first + 2000, "second batch");
    remove(c, null);
    check(os.alarms.isEmpty() && main.delay == 0, "cancel all");

    add(c, request("wall", now + 3600_000).put("local", "2026-12-01T13:02:01"));
    add(c, request("fixed", now + 7200_000));
    main.drain();
    TimeZone.setDefault(TimeZone.getTimeZone("America/New_York"));
    refresh(c);
    wakeAt(now + 7200_000, "change of zone selects fixed instant first");
    check(disk.pending.get(0).optLong("at") == now + 6 * 3600_000, "floating wall time");
    remove(c, null);
    // A floating 02:30 was valid in UTC. Travel to a zone where the
    // spring-forward gap makes 03:00 the first available wall time.
    JSONObject spring = request("spring", Instant.parse("2026-03-08T02:30:00Z").toEpochMilli())
        .put("local", "2026-03-08T02:30:00");
    moveWithZone(spring);
    check(spring.optLong("at") == Instant.parse("2026-03-08T07:00:00Z").toEpochMilli(), "DST gap after travel");

    add(c, request("repeat", now + 1000).put("repeatInterval", 60_000L));
    main.drain();
    foreground = isListening = true;
    granted = false;
    now += 1000;
    refresh(c);
    check(arrivals == 0 && takeArrivals(c).isEmpty(), "revoked permission still reached foreground delegate");
    granted = true;
    wakeAt(now + 60_000, "next repeat survives denial");
    now += 60_000;
    refresh(c);
    check(takeArrivals(c).length() == 1, "grant restores scheduled repeat");
    now += 60_000;
    refresh(c);
    granted = false;
    check(takeArrivals(c).isEmpty(), "permission revoked before delegate dequeued arrival");
    if (!failures.isEmpty()) throw new AssertionError(String.join("\n", failures));
    System.out.println("Notification scheduling passed " + checks + " checks");
  }
}
JAVA
} >"$out/Notifications.java"
javac -d "$out" "$src/NotificationRecurrence.java" "$out/Notifications.java"
java -cp "$out" dev.swift_host.Notifications
