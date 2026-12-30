#!/bin/sh
# Run the Android notification and camera permission code with controlled OS and activity responses.
set -eu
cd "$(dirname "$0")/../.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
{
  cat <<'JAVA'
import java.io.IOException;
import java.util.Arrays;

class NotificationPermissionTest {
  static class Build { static class VERSION { static int SDK_INT = 33; } }
  static class Manifest { static class permission { static final String POST_NOTIFICATIONS = "post", CAMERA = "camera"; } }
  static class NotificationManager {
    boolean enabled;
    boolean areNotificationsEnabled() { return enabled; }
  }
  static class PackageInfo { String[] requestedPermissions = {"post"}; }
  static class ApplicationInfo { int targetSdkVersion = 36; }
  static class PackageManager {
    static class NameNotFoundException extends Exception {}
    static final int GET_PERMISSIONS = 1, PERMISSION_GRANTED = 0;
    final PackageInfo info = new PackageInfo();
    boolean byPolicy;
    PackageInfo getPackageInfo(String name, int flags) throws NameNotFoundException { return info; }
    boolean isPermissionRevokedByPolicy(String permission, String packageName) { return byPolicy; }
  }
  static class Context {
    static final int MODE_PRIVATE = 0;
    final NotificationManager manager = new NotificationManager();
    final PackageManager packages = new PackageManager();
    final ApplicationInfo app = new ApplicationInfo();
    final Preferences preferences = new Preferences();
    boolean granted;
    NotificationManager getSystemService(Class<NotificationManager> service) { return manager; }
    int checkSelfPermission(String permission) { return granted ? 0 : -1; }
    PackageManager getPackageManager() { return packages; }
    ApplicationInfo getApplicationInfo() { return app; }
    String getPackageName() { return "test"; }
    Preferences getPreferences(int mode) { return preferences; }
  }
  static class Preferences {
    boolean denied;
    int writes;
    Preferences edit() { return this; }
    Preferences putBoolean(String key, boolean value) { denied = value; return this; }
    void apply() { writes++; }
  }
  static class SystemServices { static final Context context = new Context(); }
  static class ActivityPluginBinding extends Context {
    boolean rationale, fail;
    int requests;
    ActivityPluginBinding getActivity() { return this; }
    boolean shouldShowRequestPermissionRationale(String permission) { return rationale; }
    void requestPermissions(String[] permissions, int code) {
      if (fail) throw new SecurityException();
      check(Arrays.equals(permissions, new String[]{"post"}), "requested one permission");
      requests++;
    }
  }
  static class SwiftHostPlugin {
    static ActivityPluginBinding binding = new ActivityPluginBinding();
    static ActivityPluginBinding activeActivity() { return binding; }
  }
  static class Log {
    static String message;
    static void e(String tag, String text) { message = text; }
    static void e(String tag, String text, Exception error) { e(tag, text); }
  }
  static class Store {
    static final Store data = new Store();
    boolean hasAsked;
    int writes;
    static Store read(Context context) { return data; }
    void write(Context context) throws IOException { writes++; }
  }
  static final int PERMISSION_CODE = 0x5E07, ALLOWED = 1, NOT_ALLOWED = 2;
  static final String TAG = "test";
  static boolean asking;
  static int answer, answers;
  static void event(int next) { answer = next; answers++; }
JAVA
  sed -n '/^  \/\/ Permission$/,/^  \/\*\* The file, only with the lock of the class/ {
    /^  \/\*\* The file, only with the lock of the class/d
    s/@Override//
    s/@NonNull //g
    s/Notifications\.class/NotificationPermissionTest.class/g
    p
  }' flutter/android/src/main/java/dev/swift_host/Notifications.java
  cat <<'JAVA'
  static class MediaBridge {
    static int result = -1;
    static void event(long id, int next, byte[] data) { result = next; }
  }
  static final class Capture {
    static final int REQUEST = 0x5193;
    static final String CAMERA = Manifest.permission.CAMERA;
    final ActivityPluginBinding activity = SwiftHostPlugin.activeActivity();
    boolean asking;
JAVA
  sed -n '/^  private boolean allowed()/,/^  private static byte\[\] value/ {
    /^  private static byte\[\] value/d
    s/@Override //
    p
  }' flutter/android/src/main/java/dev/swift_host/Capture.java
  cat <<'JAVA'
  }
  static void check(boolean condition, String message) {
    if (!condition) throw new AssertionError(message);
  }
  static void reply(int... grants) {
    String[] names = grants.length == 0 ? new String[0] : new String[]{"post"};
    check(new NotificationPermissionTest().onRequestPermissionsResult(PERMISSION_CODE, names, grants), "consumed reply");
  }

  public static void main(String[] args) {
    Context context = SystemServices.context;
    ActivityPluginBinding activity = SwiftHostPlugin.activeActivity();
    switch (args[0]) {
      case "manifest":
        context.packages.info.requestedPermissions = null;
        check(status(context) == 1, "missing manifest reports denied");
        ask(context);
        check(answer == NOT_ALLOWED && activity.requests == 0 && Log.message.contains("POST_NOTIFICATIONS"), "missing manifest is reported");
        break;
      case "legacy":
        context.app.targetSdkVersion = 32;
        check(status(context) == 1, "legacy target cannot launch an app-owned prompt");
        ask(context);
        check(answer == NOT_ALLOWED && activity.requests == 0 && Log.message.contains("target"), "legacy target is reported");
        break;
      case "dismissal":
        check(status(context) == 0, "fresh install can ask");
        ask(context);
        reply();
        check(answer == NOT_ALLOWED && status(context) == 0, "empty callback allows retry");
        ask(context);
        reply(-1);
        check(answer == NOT_ALLOWED && status(context) == 0, "dismissed prompt can return a denied bit without a decision");
        check(activity.requests == 2 && Store.data.writes == 0, "cancellations never write a decision");
        ask(context);
        activity.rationale = true;
        reply(-1);
        activity.rationale = false;
        check(answer == NOT_ALLOWED && status(context) == 1 && Store.data.writes == 1, "explicit denial persists");
        ask(context);
        check(activity.requests == 3 && answers == 4, "explicit denial avoids a new prompt");
        break;
      case "grant":
        Build.VERSION.SDK_INT = 37;
        context.app.targetSdkVersion = 37;
        check(status(context) == 0, "current target can ask");
        ask(context);
        context.granted = context.manager.enabled = true;
        reply(0);
        check(answer == ALLOWED && status(context) == 2 && Store.data.writes == 1, "grant reports allowed and records decision");
        context.granted = context.manager.enabled = false;
        check(status(context) == 1, "revocation after grant reports denied");
        break;
      case "policy":
        context.packages.byPolicy = true;
        check(status(context) == 1, "policy denial is visible");
        ask(context);
        check(answer == NOT_ALLOWED && activity.requests == 0, "policy denial needs no prompt");
        break;
      case "noactivity":
        SwiftHostPlugin.binding = null;
        ask(context);
        check(answer == NOT_ALLOWED && status(context) == 0, "absence of an activity permits retry");
        break;
      case "launchfailure":
        activity.fail = true;
        ask(context);
        check(answer == NOT_ALLOWED && !asking && status(context) == 0, "failed launch permits retry");
        activity.fail = false;
        ask(context);
        check(asking && activity.requests == 1, "retry starts the prompt");
        break;
      case "pre33":
        Build.VERSION.SDK_INT = 28;
        check(status(context) == 1, "disabled in Settings");
        ask(context);
        check(answer == NOT_ALLOWED, "disabled without runtime request");
        context.manager.enabled = true;
        ask(context);
        check(answer == ALLOWED && activity.requests == 0 && Store.data.writes == 0, "uses Settings on Android 9");
        break;
      case "camera":
        Capture capture = new Capture();
        capture.asking = true;
        capture.onRequestPermissionsResult(Capture.REQUEST, new String[]{"camera"}, new int[]{-1});
        check(MediaBridge.result == 0 && activity.preferences.writes == 0, "camera dismissal stays undecided");
        capture.asking = true;
        activity.rationale = true;
        capture.onRequestPermissionsResult(Capture.REQUEST, new String[]{"camera"}, new int[]{-1});
        check(MediaBridge.result == 0 && activity.preferences.denied && activity.preferences.writes == 1, "explicit camera denial persists");
        capture.asking = true;
        activity.rationale = false;
        activity.granted = true;
        capture.onRequestPermissionsResult(Capture.REQUEST, new String[]{"camera"}, new int[]{0});
        check(MediaBridge.result == 1 && !activity.preferences.denied && activity.preferences.writes == 2, "camera grant clears previous denial");
        break;
      default: throw new AssertionError(args[0]);
    }
    System.out.println("Android permission " + args[0] + " passed");
  }
}
JAVA
} > "$dir/NotificationPermissionTest.java"
javac -d "$dir" "$dir/NotificationPermissionTest.java"
result=0
for scenario in manifest legacy dismissal grant policy noactivity launchfailure pre33 camera; do
  java -cp "$dir" NotificationPermissionTest "$scenario" || result=1
done
exit "$result"
