#!/bin/sh
# Exercise the plugin's actual attach sequence on a JVM, counting calls at
# the Android and JNI boundaries. A recreated engine gets a new plugin.
set -eu
cd "$(dirname "$0")/../.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
{
  cat <<'JAVA'
class SwiftHostPlugin {
  @interface NonNull {}
  @interface Nullable {}
  static class FlutterView {
    boolean highlighted = true;
    void setDefaultFocusHighlightEnabled(boolean enabled) { highlighted = enabled; }
  }
  static class FlutterActivity {
    static final int FLUTTER_VIEW_ID = 42;
    FlutterView view;
    Runnable posted;
    FlutterActivity getWindow() { return this; }
    FlutterActivity getDecorView() { return this; }
    void post(Runnable task) { posted = task; }
    FlutterView findViewById(int id) { return id == FLUTTER_VIEW_ID ? view : null; }
  }
  static class ActivityPluginBinding {
    final FlutterActivity owner = new FlutterActivity();
    FlutterActivity getActivity() { return owner; }
    void createView() {
      owner.view = new FlutterView();
      if (owner.posted != null) owner.posted.run();
    }
  }
  static class MediaPicker { static void attach(ActivityPluginBinding binding) {} }
  static class FlutterPluginBinding {
    Object getApplicationContext() { return this; }
  }
  static class Looper {
    static int myLooper() { return 1; }
    static int getMainLooper() { return 1; }
  }
  static class Process {
    static int myTid() { return 1; }
    static int myPid() { return 1; }
  }
  static class SystemServices { static Object context; }
  static class SystemTimeZone {
    static void attach(ActivityPluginBinding binding) {}
    static void prepare(Object context) {}
    static void watch(Object context) {}
  }
  static class System { static void loadLibrary(String name) {} }
  static String libraryName(Object context) { return "test"; }
  static int folders, registrations, refreshes;
  static void setFolders(Object context) { folders++; }
  static class TextChannel { static void register() { registrations++; } }
  static class Notifications { static void attach(ActivityPluginBinding binding) {} static void refresh(Object context) { refreshes++; } }
JAVA
  sed -n '/^public final class SwiftHostPlugin /,/^  }$/ {
    /^public final class/d
    /@Override/d
    p
  }
  /public void onAttachedToActivity(/,/^  }$/p' flutter/android/src/main/java/dev/swift_host/SwiftHostPlugin.java
  cat <<'JAVA'
  public static void main(String[] args) {
    var activity = new ActivityPluginBinding();
    new SwiftHostPlugin().onAttachedToActivity(activity);
    activity.createView();
    if (activity.owner.view.highlighted) throw new AssertionError("Flutter view still highlights focus");
    var first = new FlutterPluginBinding();
    var second = new FlutterPluginBinding();
    new SwiftHostPlugin().onAttachedToEngine(first);
    new SwiftHostPlugin().onAttachedToEngine(second);
    if (folders != 1 || registrations != 1)
      throw new AssertionError("folder setup " + folders + ", native registration " + registrations);
    if (SystemServices.context != second || refreshes != 2)
      throw new AssertionError("second engine did not attach");
  }
}
JAVA
} > "$dir/SwiftHostPlugin.java"
java "$dir/SwiftHostPlugin.java"
