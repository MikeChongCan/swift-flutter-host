package dev.swift_host;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/** Foundation needs real directories. Publish all SwiftPM bundles together before loading Swift. */
final class PackageResources {
  private PackageResources() {}

  interface Assets {
    InputStream open(String name) throws IOException;
  }

  static final String DIRECTORY = "swift-host-bundles";

  static File install(File noBackup, String[] names, Assets assets) throws IOException {
    File store = new File(noBackup, DIRECTORY);
    if (names == null || names.length == 0) {
      if (store.isDirectory()) prune(store, null);
      return null;
    }
    if (names.length != 1 || !names[0].matches("[0-9a-f]{64}\\.zip")) {
      throw new IOException("Expected one Swift package archive");
    }
    String archive = names[0];
    Path version = store.toPath().resolve(archive.substring(0, 64));
    if (!Files.isDirectory(version)) {
      Files.createDirectories(store.toPath());
      Path staging = Files.createTempDirectory(store.toPath(), "install-");
      try {
        try (ZipInputStream zip = new ZipInputStream(assets.open(DIRECTORY + "/" + archive))) {
          int files = 0;
          for (ZipEntry entry; (entry = zip.getNextEntry()) != null;) {
            String name = entry.getName();
            Path target = staging.resolve(name).normalize();
            if (entry.isDirectory() || !target.startsWith(staging) || !target.equals(staging.resolve(name))
                || name.startsWith("/") || name.contains("\\") || !name.matches("[^/]+\\.bundle/.+")) {
              throw new IOException("Invalid Swift package resource " + name);
            }
            Files.createDirectories(target.getParent());
            Files.copy(zip, target);
            files++;
          }
          if (files == 0) throw new IOException("Empty Swift package archive");
        }
        try {
          Files.move(staging, version, StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException error) {
          // A second process may have finished installing the same archive.
          if (!Files.isDirectory(version)) throw error;
        }
      } finally {
        if (Files.exists(staging)) remove(staging.toFile());
      }
      prune(store, version);
    }
    return version.toFile();
  }

  // The store is private to the app. Remove only this installer's old versions.
  private static void prune(File store, Path current) throws IOException {
    File[] entries = store.listFiles();
    if (entries != null) {
      for (File entry : entries) {
        if (entry.getName().matches("[0-9a-f]{64}") && !entry.toPath().equals(current)) remove(entry);
      }
    }
  }

  private static void remove(File path) throws IOException {
    if (!Files.isSymbolicLink(path.toPath())) {
      File[] children = path.listFiles();
      if (children != null) {
        for (File child : children) remove(child);
      }
    }
    Files.deleteIfExists(path.toPath());
  }
}
