package dev.swift_host;

import android.content.Context;

final class SwiftLibraryLoader {
  private SwiftLibraryLoader() {}

  static void load(Context context, String name) {
    StartupTrace.mark("library_load_begin");
    System.loadLibrary(name);
    StartupTrace.mark("library_load_end");
    TextChannel.register();
    StartupTrace.mark("native_register_end");
  }
}
