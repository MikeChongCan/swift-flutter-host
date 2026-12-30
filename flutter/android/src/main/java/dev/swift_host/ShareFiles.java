package dev.swift_host;

import java.io.ByteArrayInputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.util.UUID;

/** The chooser finishes before a receiving activity necessarily opens its streams. */
final class ShareFiles {
  static final long lifetime = 24 * 60 * 60 * 1000L;

  private static File folder(File cache) {
    return new File(cache, "swift-share");
  }

  static File copy(File cache, File source) throws IOException {
    try (InputStream input = Files.newInputStream(source.toPath())) {
      return write(cache, source.getName(), input);
    }
  }

  static File image(File cache, String suffix, byte[] bytes) throws IOException {
    return write(cache, "image" + suffix, new ByteArrayInputStream(bytes));
  }

  private static File write(File cache, String name, InputStream data) throws IOException {
    // A separate directory per file also preserves duplicate display names in SEND_MULTIPLE.
    File directory = new File(folder(cache), UUID.randomUUID().toString());
    if (!directory.mkdirs()) throw new IOException("Cannot prepare share");
    File copy = new File(directory, name);
    try {
      Files.copy(data, copy.toPath());
      return copy;
    } catch (IOException error) {
      copy.delete();
      directory.delete();
      throw error;
    }
  }

  // Unlike a registration in process memory, the grant still works if Android
  // has to restart the provider after the source activity went away.
  static File find(File cache, String key, String name) {
    if (!key.matches("[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}")
        || name.isEmpty() || name.equals(".") || name.equals("..")
        || name.contains("/") || name.indexOf(0) >= 0) return null;
    File directory = new File(folder(cache), key);
    if (!Files.isDirectory(directory.toPath(), LinkOption.NOFOLLOW_LINKS)) return null;
    File file = new File(directory, name);
    return Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS)
        && file.lastModified() >= System.currentTimeMillis() - lifetime ? file : null;
  }

  static void prune(File cache) {
    File[] entries = folder(cache).listFiles();
    if (entries == null) return;
    long before = System.currentTimeMillis() - lifetime;
    for (File entry : entries) {
      if (Files.isDirectory(entry.toPath(), LinkOption.NOFOLLOW_LINKS)) {
        File[] files = entry.listFiles();
        if (files != null) for (File file : files) if (file.lastModified() < before) file.delete();
        entry.delete(); // Succeeds only if empty.
      } else if (entry.lastModified() < before) {
        entry.delete(); // Images written by older versions.
      }
    }
  }
}
