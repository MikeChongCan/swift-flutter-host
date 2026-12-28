package dev.swift_host;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.system.ErrnoException;
import android.system.Os;
import android.util.Log;
import java.io.File;

final class SwiftLibraryLoader {
  private SwiftLibraryLoader() {}

  static void load(Context context, String name) {
    if ((context.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
      File override = new File(context.getFilesDir(), "swift-host-dev/" + System.mapLibraryName(name));
      if (override.exists()) {
        String path = override.getAbsolutePath();
        try {
          StartupTrace.mark("library_load_begin");
          System.load(path);
          StartupTrace.mark("library_load_end");
          TextChannel.register();
          StartupTrace.mark("native_register_end");
          Os.setenv("SWIFT_HOST_DEBUG_LIBRARY_" + name, path, true);
        } catch (ErrnoException | RuntimeException | LinkageError error) {
          Log.e("SwiftHostDev", "Java could not load " + path, error);
          throw new LinkageError("Cannot load Swift debug library " + path, error);
        }
        Log.i("SwiftHostDev", "Java loaded " + path);
        return;
      }
    }
    StartupTrace.mark("library_load_begin");
    System.loadLibrary(name);
    StartupTrace.mark("library_load_end");
    TextChannel.register();
    StartupTrace.mark("native_register_end");
  }
}
