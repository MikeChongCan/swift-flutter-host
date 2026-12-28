#!/bin/sh
# Exercise attach and both library loaders on a JVM, counting calls at the Android and JNI boundaries.
set -eu
cd "$(dirname "$0")/../.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
for variant in debug packaged; do
{
  cat <<'JAVA'
import java.io.File;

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
  static class ApplicationInfo {
    static final int FLAG_DEBUGGABLE = 2;
    int flags = FLAG_DEBUGGABLE;
  }
  static class Context {
    final ApplicationInfo info = new ApplicationInfo();
    ApplicationInfo getApplicationInfo() { return info; }
    File getFilesDir() { return new File("."); }
  }
  static class FlutterPluginBinding extends Context {
    Context getApplicationContext() { return this; }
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
  static String overridePath, environment, loadedLog;
  static int packagedLoads, overrideLoads;
  static boolean rejectOverride;
  static class ErrnoException extends Exception {}
  static class Os {
    static void setenv(String name, String value, boolean replace) throws ErrnoException {
      environment = name + "=" + value;
    }
  }
  static class Log {
    static void i(String tag, String message) { loadedLog = tag + " " + message; }
    static void e(String tag, String message, Throwable error) {}
  }
  static class System {
    static void loadLibrary(String name) { packagedLoads++; }
    static void load(String path) {
      overrideLoads++;
      if (rejectOverride) throw new UnsatisfiedLinkError(path);
      overridePath = path;
    }
    static String mapLibraryName(String name) { return "lib" + name + ".so"; }
  }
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
  sed -n '/^final class SwiftLibraryLoader /,$p' \
    "flutter/android/src/$variant/java/dev/swift_host/SwiftLibraryLoader.java" |
    sed 's/^final class SwiftLibraryLoader /static final class SwiftLibraryLoader /'
  cat <<'JAVA'
  public static void main(String[] args) throws Exception {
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
    if (packagedLoads != 1 || overrideLoads != 0) throw new AssertionError("missing override did not use the packaged library");
    Context context = new Context() {
      @Override public File getFilesDir() { return new File(args[1]); }
    };
    File override = new File(context.getFilesDir(), "swift-host-dev/libtest.so");
    if (!override.getParentFile().mkdir() || !override.createNewFile()) throw new AssertionError("test fixture exists");
    SwiftLibraryLoader.load(context, "test");
    if (args[0].equals("debug")) {
      if (!override.getAbsolutePath().equals(overridePath)
          || !("SWIFT_HOST_DEBUG_LIBRARY_test=" + overridePath).equals(environment)
          || !("SwiftHostDev Java loaded " + overridePath).equals(loadedLog)
          || registrations != 2 || packagedLoads != 1)
        throw new AssertionError("the registered override and its path must be visible to Dart");
      rejectOverride = true;
      try {
        SwiftLibraryLoader.load(context, "test");
        throw new AssertionError("failed override must stop startup");
      } catch (LinkageError expected) {
        if (packagedLoads != 1) throw new AssertionError("failed override loaded the packaged library");
      }
      context.info.flags = 0;
      SwiftLibraryLoader.load(context, "test");
      if (packagedLoads != 2 || overrideLoads != 2) throw new AssertionError("non-debuggable app tried the override");
    } else if (packagedLoads != 2 || overrideLoads != 0 || environment != null || loadedLog != null) {
      throw new AssertionError("packaged variant used the override");
    }
    if (!override.delete() || !override.getParentFile().delete()) throw new AssertionError("test fixture cleanup failed");
  }
}
JAVA
} > "$dir/SwiftHostPlugin.java"
java "$dir/SwiftHostPlugin.java" "$variant" "$dir"
done
