package dev.swift_host;

import android.Manifest;
import android.app.Activity;
import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.service.notification.StatusBarNotification;
import android.util.AtomicFile;
import android.util.Log;
import androidx.annotation.Keep;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.lifecycle.Lifecycle;
import androidx.lifecycle.LifecycleOwner;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Iterator;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Local notifications. They are kept in a file and shown from here, so neither Swift nor Dart has to run when one is due. One alarm is set, for
 * the next one. The record of a notification is NotificationRecord in the Swift engine. Any thread, except where it says otherwise. Kept: a
 * release build removes what only native code calls.
 */
@Keep
final class Notifications implements PluginRegistry.RequestPermissionsResultListener {
  private static final Notifications instance = new Notifications();
  private static final String TAG = "swift_host";

  /** Operations and events as in host.h. */
  private static final int STATUS = 0, ADD = 1, SHOW = 2, PENDING = 3, REMOVE = 4, CLEAR = 5, CATEGORIES = 6, LISTEN = 7, ARRIVALS = 8, ANSWERS = 9, ASK = 10;

  private static final int WAITING = 0, ALLOWED = 1, NOT_ALLOWED = 2;

  /** The number of all of ours; the identifier is the tag. */
  private static final int NUMBER = 0x5F07;

  private static final int PERMISSION_CODE = 0x5E07;

  /** Android 12 makes a shorter window as long as this. */
  private static final long WINDOW = 10 * 60 * 1000;

  /** What is due while the app is in front stays in the file until Swift takes it. If it does not, this is when to look again. */
  private static final long RETRY = 60 * 1000;

  /** Characters of a record. Android refuses a notification with much more. */
  private static final int LONGEST = 100_000;

  private static final byte[] NOTHING = new byte[0];
  private static final Handler main = new Handler(Looper.getMainLooper());

  // Of this process, guarded by the class.
  private static boolean isListening;
  private static final AlarmManager.OnAlarmListener alarm = () -> refresh(SystemServices.context);
  /** The same without an alarm. A field, because it is removed by identity. */
  private static final Runnable timer = () -> refresh(SystemServices.context);

  // Main thread only.
  private static boolean asking;

  private Notifications() {}

  /** On any thread. Only after the library has registered. */
  @Keep
  private static native void event(int event);

  // From Swift

  /** Null: failed. Without an answer it is empty. */
  @Keep
  @Nullable
  static byte[] call(int operation, @Nullable byte[] bytes) throws JSONException, IOException {
    Context context = SystemServices.context;
    String text = bytes == null ? null : new String(bytes, StandardCharsets.UTF_8);
    switch (operation) {
      case STATUS:
        return bytes(String.valueOf(status(context)));
      case ADD:
        add(context, new JSONObject(text));
        return NOTHING;
      case SHOW:
        showArrival(context, new JSONObject(text));
        return NOTHING;
      case PENDING:
        return bytes(pending(context).toString());
      case REMOVE:
        remove(context, text == null ? null : new JSONArray(text));
        return NOTHING;
      case CLEAR:
        clear(context);
        return NOTHING;
      case CATEGORIES:
        setCategories(context, new JSONObject(text));
        return NOTHING;
      case LISTEN:
        synchronized (Notifications.class) {
          isListening = true;
        }
        return NOTHING;
      case ARRIVALS:
        return bytes(takeArrivals(context).toString());
      case ANSWERS:
        return bytes(takeAnswers(context).toString());
      case ASK:
        ask(context);
        return NOTHING;
      default:
        return null;
    }
  }

  private static byte[] bytes(String text) {
    return text.getBytes(StandardCharsets.UTF_8);
  }

  static void sceneReady() {
    synchronized (Notifications.class) {
      if (!isListening) return;
    }
    event(WAITING);
  }

  private static synchronized JSONArray takeAnswers(Context context) throws IOException {
    if (!SceneState.canDeliver()) return new JSONArray();
    Store store = Store.read(context);
    JSONArray list = new JSONArray(store.answers);
    if (!store.answers.isEmpty()) {
      store.answers.clear();
      store.write(context);
    }
    return list;
  }

  /** Main thread. */
  private static synchronized JSONArray takeArrivals(Context context) throws IOException {
    // The user has left the app meanwhile: then it is shown without a question, when the alarm comes again.
    if (!isInFront()) return new JSONArray();
    Store store = Store.read(context);
    long now = System.currentTimeMillis();
    ArrayList<JSONObject> due = store.due(now);
    if (due.isEmpty()) return new JSONArray();
    store.advance(due, now);
    store.write(context);
    setAlarm(context, store);
    // Access may have changed since the event was sent to Swift.
    return status(context) == 2 ? new JSONArray(due) : new JSONArray();
  }

  private static synchronized void showArrival(Context context, JSONObject record) {
    show(context, record, Store.read(context).categories);
  }

  private static synchronized void add(Context context, JSONObject record) throws JSONException, IOException {
    if (record.toString().length() > LONGEST) throw new IllegalArgumentException("the notification is too large, its userInfo too");
    Store store = Store.read(context);
    // It is allowed now. If the user takes that back later, that is an answer too.
    store.hasAsked = true;
    store.remove(record.getString("id"));
    // Swift may not know yet that the time zone has changed.
    moveWithZone(record);
    store.pending.add(record);
    store.write(context);
    if (record.has("at") && !isDeclared(context, Manifest.permission.RECEIVE_BOOT_COMPLETED)) {
      Log.e(TAG, "The app's manifest has no RECEIVE_BOOT_COMPLETED: scheduled notifications are lost when the phone restarts, until the app is opened");
    }
    // The process can end as soon as add returns. Only foreground delivery
    // needs a turn on the main thread, never the hand-off to AlarmManager.
    setAlarm(context, store);
    if (record.optLong("at") <= System.currentTimeMillis()) main.post(() -> refresh(context));
  }

  private static synchronized JSONArray pending(Context context) {
    JSONArray list = new JSONArray();
    // One without a time is only on its way to the screen. One that is late is still to come, and the app may cancel it.
    for (JSONObject record : Store.read(context).pending) if (record.has("at")) list.put(record);
    return list;
  }

  private static synchronized void remove(Context context, @Nullable JSONArray ids) throws JSONException, IOException {
    Store store = Store.read(context);
    if (ids == null) store.pending.clear();
    else for (int i = 0; i < ids.length(); i++) store.remove(ids.getString(i));
    store.write(context);
    setAlarm(context, store);
  }

  private static synchronized void setCategories(Context context, JSONObject categories) throws IOException {
    Store store = Store.read(context);
    if (store.categories.toString().equals(categories.toString())) return;
    store.categories = categories;
    store.write(context);
  }

  private static void clear(Context context) {
    NotificationManager manager = context.getSystemService(NotificationManager.class);
    for (StatusBarNotification shown : manager.getActiveNotifications()) if (shown.getId() == NUMBER) manager.cancel(shown.getTag(), NUMBER);
  }

  // What is due

  /** Shows what is due and sets the alarm for the next one. Main thread. */
  static void refresh(Context context) {
    // Outside the lock: the event may call back.
    if (deliver(context)) event(WAITING);
  }

  /** Returns whether something waits for the app. */
  private static synchronized boolean deliver(Context context) {
    Store store = Store.read(context);
    if (store.pending.isEmpty()) return false;
    boolean isChanged = false;
    for (JSONObject record : store.pending) isChanged |= moveWithZone(record);
    long now = System.currentTimeMillis();
    ArrayList<JSONObject> due = store.due(now);
    boolean hasArrivals = !due.isEmpty() && isListening && isInFront() && status(context) == 2;
    if (!hasArrivals) {
      for (JSONObject record : due) {
        try {
          show(context, record, store.categories);
        } catch (RuntimeException error) {
          // It goes out of the file all the same, or it would end the app at every start.
          Log.e(TAG, "a notification cannot be shown", error);
        }
      }
      isChanged |= store.advance(due, now);
    }
    if (isChanged) {
      try {
        store.write(context);
      } catch (IOException error) {
        Log.e(TAG, "the notifications cannot be stored", error);
      }
    }
    setAlarm(context, store);
    return hasArrivals;
  }

  /** The time on the user's clock stays the same in another time zone. Returns whether "at" has changed. */
  private static boolean moveWithZone(JSONObject record) {
    ZoneId zone = ZoneId.systemDefault();
    String local = record.optString("local");
    if (local.isEmpty()) return false;
    try {
      LocalDateTime wanted = LocalDateTime.parse(local);
      long before = record.optLong("at");
      // Asked this way round: in the hour that comes twice in autumn, "at" may be the second one.
      if (Instant.ofEpochMilli(before).atZone(zone).toLocalDateTime().withNano(0).equals(wanted)) return false;
      long at = NotificationRecurrence.timestamp(wanted, zone);
      record.put("at", at);
      return at != before;
    } catch (RuntimeException | JSONException error) {
      Log.e(TAG, "the time of a notification cannot be read", error);
      return false;
    }
  }

  private static PendingIntent alarmIntent(Context context, String action) {
    Intent intent = new Intent(context, NotificationReceiver.class).setAction("dev.swift_host." + action);
    return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
  }

  /** Never early. Exact where Android allows it without a question to the user, or where the app has the permission for it. */
  private static void setAlarm(Context context, Store store) {
    AlarmManager manager = context.getSystemService(AlarmManager.class);
    PendingIntent idle = alarmIntent(context, "IDLE"), window = alarmIntent(context, "WINDOW");
    manager.cancel(alarm);
    main.removeCallbacks(timer);
    if (store.pending.isEmpty()) {
      manager.cancel(idle);
      manager.cancel(window);
      return;
    }
    long at = Long.MAX_VALUE, now = System.currentTimeMillis();
    for (JSONObject record : store.pending) at = Math.min(at, record.optLong("at") <= now ? now + RETRY : record.optLong("at"));
    // The same PendingIntents replace their predecessors. Cancelling first
    // would leave no wake-up if the process ended between the calls.
    // Keep the window even if exact access is granted. Android drops the
    // exact alarm when the user revokes access.
    manager.setWindow(AlarmManager.RTC_WAKEUP, at, WINDOW, window);
    if (Build.VERSION.SDK_INT < 31 || manager.canScheduleExactAlarms()) {
      try {
        manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, idle);
        return;
      } catch (SecurityException error) {
        // The user has just taken the permission away.
      }
    }
    // This one comes also while the phone sleeps, but may take up to an hour.
    manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, idle);
    // Exact, but only while this process is active.
    if (SystemServices.context == null) return;
    if (Build.VERSION.SDK_INT >= 34) {
      manager.setExact(AlarmManager.RTC_WAKEUP, at, TAG, alarm, main);
    } else {
      // Android 12 and 13 throw a SecurityException for that alarm too, against the documentation: AlarmManagerService asks for the permission
      // whether there is a listener or not. This one does not wake a sleeping phone; the two alarms above do.
      main.postDelayed(timer, at - now);
    }
  }

  // On the screen

  private static void show(Context context, JSONObject record, JSONObject categories) {
    if (status(context) != 2) return;
    NotificationManager manager = context.getSystemService(NotificationManager.class);
    String id = record.optString("id"), title = record.optString("title"), body = record.optString("body");
    long at = record.optLong("at");
    Notification.Builder builder =
        new Notification.Builder(context, channel(context, manager, record.optBoolean("hasSound")))
            .setSmallIcon(R.drawable.swift_host_notification)
            .setContentText(body)
            .setStyle(new Notification.BigTextStyle().bigText(body))
            .setWhen(at == 0 ? System.currentTimeMillis() : at)
            .setShowWhen(true)
            .setAutoCancel(true)
            .setContentIntent(openIntent(context, record, null));
    if (!title.isEmpty()) builder.setContentTitle(title);
    JSONArray buttons = categories.optJSONArray(record.optString("category"));
    for (int i = 0; buttons != null && i < Math.min(buttons.length(), 3); i++) {
      JSONObject button = buttons.optJSONObject(i);
      builder.addAction(new Notification.Action.Builder(null, button.optString("title"), openIntent(context, record, button.optString("id"))).build());
    }
    manager.notify(id, NUMBER, builder.build());
  }

  /** Made when the first notification is shown. The user can change both in Android's settings. */
  private static String channel(Context context, NotificationManager manager, boolean hasSound) {
    String id = hasSound ? "dev.swift_host.notifications" : "dev.swift_host.notifications.silent";
    String name = context.getString(hasSound ? R.string.swift_host_notifications : R.string.swift_host_notifications_silent);
    NotificationChannel channel = new NotificationChannel(id, name, NotificationManager.IMPORTANCE_HIGH);
    if (!hasSound) channel.setSound(null, null);
    // For one that is there it changes only the name.
    manager.createNotificationChannel(channel);
    return id;
  }

  private static PendingIntent openIntent(Context context, JSONObject record, @Nullable String button) {
    Uri.Builder address = new Uri.Builder().scheme("swift-host").authority("notification").appendPath(record.optString("id"));
    if (button != null) address.appendPath(button);
    // The address makes each one an intent of its own.
    Intent intent =
        new Intent(context, NotificationActivity.class)
            .setData(address.build())
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .putExtra(NotificationActivity.NOTIFICATION, record.toString())
            .putExtra(NotificationActivity.BUTTON, button);
    return PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
  }

  /** Keeps the answer until the app takes it, and shows the app. Main thread. */
  static void open(Activity from, String notification, @Nullable String button) {
    if (notification == null) return;
    boolean isHeard = false;
    try {
      JSONObject record = new JSONObject(notification);
      JSONObject answer = new JSONObject().put("notification", record).putOpt("button", button);
      synchronized (Notifications.class) {
        Store store = Store.read(from);
        store.answers.add(answer);
        store.write(from);
        isHeard = isListening;
      }
      // Android removes it only after a tap on the notification itself.
      from.getSystemService(NotificationManager.class).cancel(record.optString("id"), NUMBER);
    } catch (IOException | JSONException error) {
      Log.e(TAG, "a notification response cannot be stored", error);
    }
    Activities.showApp(from);
    if (isHeard) event(WAITING);
  }

  // The app's activities. Main thread

  static void attach(ActivityPluginBinding binding) {
    binding.addRequestPermissionsResultListener(instance);
  }

  static void detach(ActivityPluginBinding binding) {
    binding.removeRequestPermissionsResultListener(instance);
  }

  static void cancelPermission() {
    if (asking) end(false);
  }

  private static boolean isInFront() {
    ActivityPluginBinding binding = SwiftHostPlugin.activeActivity();
    if (binding != null) {
      Activity activity = binding.getActivity();
      if (activity instanceof LifecycleOwner && ((LifecycleOwner) activity).getLifecycle().getCurrentState().isAtLeast(Lifecycle.State.STARTED)) return true;
    }
    return false;
  }

  // Permission

  private static final String POST = Manifest.permission.POST_NOTIFICATIONS;

  private enum Permission {
    NOT_DETERMINED(0), DENIED(1), AUTHORIZED(2), MISSING_MANIFEST(1), LEGACY_TARGET(1);

    final int status;
    Permission(int status) { this.status = status; }
  }

  private static int status(Context context) { return authorization(context).status; }

  private static synchronized Permission authorization(Context context) {
    boolean isOn = context.getSystemService(NotificationManager.class).areNotificationsEnabled();
    if (Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(POST) == PackageManager.PERMISSION_GRANTED) {
      return isOn ? Permission.AUTHORIZED : Permission.DENIED;
    }
    if (!isDeclared(context, POST)) return Permission.MISSING_MANIFEST;
    if (context.getApplicationInfo().targetSdkVersion < 33) return Permission.LEGACY_TARGET;
    if (context.getPackageManager().isPermissionRevokedByPolicy(POST, context.getPackageName())) return Permission.DENIED;
    return Store.read(context).hasAsked ? Permission.DENIED : Permission.NOT_DETERMINED;
  }

  /** The user is asked once, as on iOS. Main thread. The answer comes as an event. */
  private static void ask(Context context) {
    Permission permission = authorization(context);
    if (permission == Permission.MISSING_MANIFEST) {
      Log.e(TAG, "The app's manifest has no POST_NOTIFICATIONS: Android does not let it ask for notifications");
    } else if (permission == Permission.LEGACY_TARGET) {
      Log.e(TAG, "Requesting POST_NOTIFICATIONS from the app requires targetSdkVersion 33 or higher");
    }
    if (permission != Permission.NOT_DETERMINED) {
      end(permission == Permission.AUTHORIZED);
      return;
    }
    ActivityPluginBinding binding = SwiftHostPlugin.activeActivity();
    if (binding == null) {
      end(false);
      return;
    }
    if (asking) return;
    asking = true;
    try {
      binding.getActivity().requestPermissions(new String[] {POST}, PERMISSION_CODE);
    } catch (RuntimeException error) {
      Log.e(TAG, "Could not start the notification permission prompt", error);
      end(false);
    }
  }

  private static void end(boolean isAllowed) {
    asking = false;
    event(isAllowed ? ALLOWED : NOT_ALLOWED);
  }

  @Override
  public boolean onRequestPermissionsResult(int code, @NonNull String[] permissions, @NonNull int[] results) {
    if (code != PERMISSION_CODE) return false;
    boolean isAllowed = results.length > 0 && results[0] == PackageManager.PERMISSION_GRANTED;
    Context context = SystemServices.context;
    ActivityPluginBinding binding = SwiftHostPlugin.activeActivity();
    // A dismissed dialog can return PERMISSION_DENIED without changing any permission flags.
    boolean wasDenied = !isAllowed && results.length > 0 && binding != null
        && binding.getActivity().shouldShowRequestPermissionRationale(POST);
    if (context != null && (isAllowed || wasDenied)) {
      synchronized (Notifications.class) {
        Store store = Store.read(context);
        store.hasAsked = true;
        try {
          store.write(context);
        } catch (IOException error) {
          Log.e(TAG, "the answer to the question for notifications cannot be stored", error);
        }
      }
    }
    // After a restart of the process nobody waits any more.
    if (asking) end(isAllowed);
    return true;
  }

  private static boolean isDeclared(Context context, String permission) {
    try {
      PackageInfo info = context.getPackageManager().getPackageInfo(context.getPackageName(), PackageManager.GET_PERMISSIONS);
      return info.requestedPermissions != null && Arrays.asList(info.requestedPermissions).contains(permission);
    } catch (PackageManager.NameNotFoundException error) {
      return false;
    }
  }

  /** The file, only with the lock of the class: to read it while it is written can lose what is written. Not in the backup: another phone has other permissions, and the app sets its notifications there again. */
  private static final class Store {
    boolean hasAsked;
    JSONObject categories = new JSONObject();
    final ArrayList<JSONObject> pending = new ArrayList<>();
    final ArrayList<JSONObject> answers = new ArrayList<>();

    private static File file(Context context) {
      return new File(context.getNoBackupFilesDir(), "swift_host_notifications.json");
    }

    /** What is due, the oldest first. One without a time is due at once. */
    ArrayList<JSONObject> due(long now) {
      ArrayList<JSONObject> due = new ArrayList<>();
      for (JSONObject record : pending) if (record.optLong("at") <= now) due.add(record);
      due.sort((a, b) -> Long.compare(a.optLong("at"), b.optLong("at")));
      return due;
    }

    boolean advance(ArrayList<JSONObject> due, long now) {
      if (!pending.removeAll(due)) return false;
      for (JSONObject occurrence : due) {
        try {
          long interval = occurrence.optLong("repeatInterval");
          JSONObject recurrence = occurrence.optJSONObject("repeatDate");
          Long next = null;
          if (interval > 0) {
            next = NotificationRecurrence.nextInterval(occurrence.getLong("at"), interval, now);
          } else if (recurrence != null) {
            JSONObject parts = recurrence.getJSONObject("fields");
            Map<String, Integer> fields = new HashMap<>();
            for (Iterator<String> keys = parts.keys(); keys.hasNext();) {
              String name = keys.next();
              fields.put(name, parts.getInt(name));
            }
            String zone = recurrence.optString("zone");
            next = NotificationRecurrence.nextDate(fields, zone.isEmpty() ? ZoneId.systemDefault() : ZoneId.of(zone), now);
          }
          if (next == null) continue;
          // The notification returned to Swift keeps the occurrence that fired.
          JSONObject future = new JSONObject(occurrence.toString()).put("at", next);
          if (future.has("local")) {
            future.put("local", Instant.ofEpochMilli(next).atZone(ZoneId.systemDefault()).toLocalDateTime().toString());
          }
          pending.add(future);
        } catch (RuntimeException | JSONException error) {
          Log.e(TAG, "a repeating notification could not be rescheduled", error);
        }
      }
      return true;
    }

    static Store read(Context context) {
      Store store = new Store();
      try {
        JSONObject json = new JSONObject(new String(new AtomicFile(file(context)).readFully(), StandardCharsets.UTF_8));
        store.hasAsked = json.optBoolean("hasAsked");
        store.categories = json.getJSONObject("categories");
        JSONArray list = json.getJSONArray("pending");
        for (int i = 0; i < list.length(); i++) store.pending.add(list.getJSONObject(i));
        JSONArray answers = json.optJSONArray("answers");
        for (int i = 0; answers != null && i < answers.length(); i++) store.answers.add(answers.getJSONObject(i));
      } catch (FileNotFoundException error) {
        // Nothing yet.
      } catch (IOException | JSONException error) {
        Log.e(TAG, "the stored notifications cannot be read", error);
      }
      return store;
    }

    void write(Context context) throws IOException {
      AtomicFile file = new AtomicFile(file(context));
      FileOutputStream stream = file.startWrite();
      try {
        JSONObject json = new JSONObject().put("hasAsked", hasAsked).put("categories", categories)
            .put("pending", new JSONArray(pending)).put("answers", new JSONArray(answers));
        stream.write(bytes(json.toString()));
        file.finishWrite(stream);
      } catch (IOException | JSONException error) {
        file.failWrite(stream);
        throw new IOException(error);
      }
    }

    void remove(String id) {
      pending.removeIf(record -> id.equals(record.optString("id")));
    }
  }
}
