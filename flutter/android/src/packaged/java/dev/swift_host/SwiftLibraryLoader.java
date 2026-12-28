package dev.swift_host;

import android.content.Context;

final class SwiftLibraryLoader {
  private SwiftLibraryLoader() {}

  static void load(Context context, String name) {
    System.loadLibrary(name);
    TextChannel.register();
  }
}
