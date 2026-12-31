package dev.swift_host;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

public final class PackageResourcesTest {
  private static InputStream bundle(String... entries) throws IOException {
    var data = new ByteArrayOutputStream();
    try (var zip = new ZipOutputStream(data)) {
      for (String entry : entries) {
        zip.putNextEntry(new ZipEntry(entry));
        zip.write(entry.getBytes(java.nio.charset.StandardCharsets.UTF_8));
      }
    }
    return new ByteArrayInputStream(data.toByteArray());
  }

  public static void main(String[] args) throws IOException {
    File root = new File(args[0], "versions");
    File store = new File(root, PackageResources.DIRECTORY);
    String[] initial = {"0".repeat(64) + ".zip"};
    String[] updated = {"1".repeat(64) + ".zip"};
    String table = "Routes_Styles.bundle/fr.lproj/Messages.strings";
    String catalog = "Weather_Clouds.bundle/Météo.xcstrings";
    PackageResources.Assets unused = name -> { throw new AssertionError("opened " + name); };

    if (PackageResources.install(root, new String[0], unused) != null || store.exists()) {
      throw new AssertionError("installed an empty asset set");
    }
    File first = PackageResources.install(root, initial, name -> bundle(table, catalog));
    for (String item : new String[] {table, catalog}) {
      if (!Files.readString(first.toPath().resolve(item)).equals(item)) throw new AssertionError(item);
    }
    if (!first.equals(PackageResources.install(root, initial, unused))) throw new AssertionError("warm start changed root");

    for (var invalid : new PackageResources.Assets[] {
        name -> bundle(table, "Notes_UI.bundle/../../escape"),
        name -> bundle("relative.txt"),
        name -> bundle(),
        name -> { throw new IOException("interrupted"); }
    }) {
      try {
        PackageResources.install(root, updated, invalid);
        throw new AssertionError("invalid install succeeded");
      } catch (IOException expected) {
        if (store.list().length != 1 || !first.isDirectory()) throw new AssertionError("partial install escaped");
      }
    }

    File other = new File(store, "unrelated");
    if (!other.createNewFile()) throw new AssertionError("test fixture");
    File second = PackageResources.install(root, updated, name -> bundle(catalog));
    if (first.exists() || !new File(second, catalog).isFile() || new File(second, table).exists()) {
      throw new AssertionError("obsolete resources");
    }
    PackageResources.install(root, new String[0], unused);
    if (second.exists() || !other.exists()) throw new AssertionError("removed the wrong files");
    System.out.println("Package resources, rollback and warm start passed");
  }
}
