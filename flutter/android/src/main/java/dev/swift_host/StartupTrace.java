package dev.swift_host;

import android.os.SystemClock;
import android.system.ErrnoException;
import android.system.Os;
import android.util.Log;

/** Opt-in release startup marks. Set log.tag.SwiftHostStartup to DEBUG before starting the process. */
public final class StartupTrace {
  private static final String TAG = "SwiftHostStartup";
  static final boolean enabled = Log.isLoggable(TAG, Log.DEBUG);

  private StartupTrace() {}

  /** Hosts can call this at the beginning of Activity.onCreate to include the activity setup. */
  public static void activityCreated() { mark("activity_create"); }

  static void enableNative() {
    if (!enabled) return;
    try {
      Os.setenv("SWIFT_HOST_STARTUP_TRACE", "1", true);
    } catch (ErrnoException error) {
      Log.w(TAG, "Native startup trace unavailable", error);
    }
  }

  static void mark(String event) {
    if (enabled) Log.d(TAG, event + " uptime_ms=" + SystemClock.uptimeMillis());
  }
}
