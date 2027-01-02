package dev.swift_host;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;
import java.util.Properties;

final class TimeZoneDataTest {
  static final String[] FILES = {"metaZones.res", "timezoneTypes.res", "windowsZones.res", "zoneinfo64.res"};
  static final Path ASSETS = Path.of("flutter/android/src/main/assets/swift-host-tz");
  static final List<String> warnings = new ArrayList<>();
  static String minimum, newer, older;
  static int checks, assetReads;

  static void check(boolean result, String message) {
    if (!result) throw new AssertionError(message);
    ++checks;
  }

  static TimeZoneData select(Path root) throws IOException {
    warnings.clear();
    return TimeZoneData.select(root.toFile(), root.resolve("update.dat").toFile(), root.resolve("cache").toFile(),
        name -> {
          if (name.endsWith(".res")) ++assetReads;
          return Files.newInputStream(ASSETS.resolve(name));
        }, warnings::add);
  }

  // Only change the label of a test copy. The ICU headers, tables and offsets
  // are real. No machine setting or file in the pinned set is touched.
  static byte[] resource(String name, String version) throws IOException {
    byte[] bytes = Files.readAllBytes(ASSETS.resolve(name));
    if (name.equals("zoneinfo64.res")) {
      byte[] old = minimum.getBytes(StandardCharsets.UTF_16LE);
      byte[] replacement = version.getBytes(StandardCharsets.UTF_16LE);
      int offset = indexOf(bytes, old);
      System.arraycopy(replacement, 0, bytes, offset, replacement.length);
    }
    return bytes;
  }

  static int indexOf(byte[] bytes, byte[] key) {
    for (int i = 0; i <= bytes.length - key.length; i++) {
      if (Arrays.equals(bytes, i, i + key.length, key, 0, key.length)) return i;
    }
    throw new AssertionError("missing test key");
  }

  static void loose(Path folder, String version) throws IOException {
    Files.createDirectories(folder);
    for (String name : FILES) Files.write(folder.resolve(name), resource(name, version));
  }

  static byte[] archive(String version) throws IOException {
    ByteBuffer data = ByteBuffer.allocate(512 * 1024).order(ByteOrder.LITTLE_ENDIAN);
    data.putShort(0, (short) 32).put(2, (byte) 0xda).put(3, (byte) 0x27).put(10, (byte) 2);
    data.position(12).put("CmnD".getBytes(StandardCharsets.US_ASCII)).put((byte) 1);
    data.position(32).putInt(FILES.length);
    int key = 36 + FILES.length * 8;
    int position = 256;
    for (int i = 0; i < FILES.length; i++) {
      data.putInt(36 + 8 * i, key - 32).putInt(40 + 8 * i, position - 32);
      data.position(key).put(("icudt00l/" + FILES[i]).getBytes(StandardCharsets.US_ASCII)).put((byte) 0);
      key = data.position();
      data.position(position).put(resource(FILES[i], version));
      position = data.position();
    }
    return Arrays.copyOf(data.array(), position);
  }

  static void bundled(Path root, String why) throws IOException {
    var chosen = select(root);
    check(minimum.equals(chosen.version), why);
    for (String name : FILES) {
      check(Files.mismatch(chosen.directory.toPath().resolve(name), ASSETS.resolve(name)) == -1, why + " " + name);
    }
  }

  static void cases(Path root) throws Exception {
    bundled(root, "missing system data");
    var copy = select(root).directory.toPath();
    check(assetReads == 4, "warm launch must reuse the private copy");
    byte[] damaged = Files.readAllBytes(copy.resolve(FILES[0]));
    damaged[100] ^= 1;
    Files.write(copy.resolve(FILES[0]), damaged);
    bundled(root, "same-length damage to the cached copy");
    Files.delete(copy.resolve(FILES[1]));
    bundled(root, "partial cache");

    Path interrupted = root.resolve("interrupted");
    try {
      TimeZoneData.select(root.toFile(), null, interrupted.toFile(), name -> {
        if (name.equals("metaZones.res")) throw new IOException("interrupted copy");
        return Files.newInputStream(ASSETS.resolve(name));
      }, warnings::add);
      throw new AssertionError("partial extraction succeeded");
    } catch (IOException expected) {
      check("interrupted copy".equals(expected.getMessage()), "propagate the copy failure");
    }
    try (var files = Files.list(interrupted)) {
      check(files.noneMatch(Files::isDirectory), "partial extraction was published");
    }

    Path base = root.resolve("etc/icu");
    loose(base, older);
    bundled(root, "older system data");
    check(older.equals(select(root).systemVersion), "system version in the diagnostic");
    loose(base, minimum);
    bundled(root, "equal version");
    check(!select(root).directory.equals(base.toFile()), "prefer pinned data on a tie");
    loose(base, newer);
    check(select(root).directory.equals(base.toFile()), "newer complete loose data");

    Path low = root.resolve("etc/tz/versioned/1/icu");
    Path high = root.resolve("etc/tz/versioned/99/icu");
    loose(low, newer);
    loose(high, older);
    loose(base, minimum);
    check(select(root).directory.equals(low.toFile()), "folder number does not date the rules");
    for (String name : FILES) {
      Files.delete(low.resolve(name));
      bundled(root, "missing " + name);
      Files.write(low.resolve(name), Arrays.copyOf(resource(name, newer), 100));
      bundled(root, "truncated " + name);
      Files.write(low.resolve(name), resource(name, newer));
    }
    byte[] incomplete = resource(FILES[3], newer);
    Files.write(low.resolve(FILES[3]), Arrays.copyOf(incomplete, incomplete.length - 1));
    bundled(root, "incomplete last ICU word");
    loose(low, newer);
    Files.copy(low.resolve(FILES[0]), low.resolve(FILES[2]), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
    bundled(root, "metaZones does not substitute for windowsZones");
    loose(low, newer);
    Files.copy(low.resolve(FILES[1]), low.resolve(FILES[0]), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
    bundled(root, "wrong resource in a complete folder");
    loose(low, newer);
    byte[] invalid = resource("zoneinfo64.res", newer);
    invalid[indexOf(invalid, "TZVersion".getBytes(StandardCharsets.US_ASCII))] = 'X';
    Files.write(low.resolve("zoneinfo64.res"), invalid);
    bundled(root, "unreferenced version bytes");
    check(!warnings.isEmpty(), "malformed data must be diagnosed");

    Path packed = base.resolve("icu_tzdata.dat");
    Files.write(packed, archive(newer));
    var chosen = select(root);
    check(newer.equals(chosen.version) && chosen.directory.toPath().startsWith(root.resolve("cache")), "newer archive");
    for (String name : FILES) {
      check(Arrays.equals(resource(name, newer), Files.readAllBytes(chosen.directory.toPath().resolve(name))), name);
    }
    Files.delete(chosen.directory.toPath().resolve(FILES[0]));
    check(Files.isRegularFile(select(root).directory.toPath().resolve(FILES[0])), "repair a partial packed copy");
    Files.write(packed, archive(older));
    bundled(root, "archive of unchanged length replaced with older data");
    Files.write(root.resolve("update.dat"), archive(newer));
    check(newer.equals(select(root).version), "pre-Android 14 system update");
    byte[] malformed = archive(newer);
    ByteBuffer.wrap(malformed).order(ByteOrder.LITTLE_ENDIAN).putInt(40, Integer.MAX_VALUE);
    Files.write(root.resolve("update.dat"), malformed);
    bundled(root, "bad archive offsets");
    try (var files = Files.list(root.resolve("cache"))) {
      check(files.noneMatch(p -> p.getFileName().toString().startsWith(".")), "temporary directory leaked");
    }
  }

  public static void main(String[] args) throws Exception {
    Properties pin = new Properties();
    try (var data = Files.newInputStream(ASSETS.resolve("pin.properties"))) { pin.load(data); }
    minimum = pin.getProperty("version");
    int year = Integer.parseInt(minimum.substring(0, 4));
    newer = (year + 1) + minimum.substring(4);
    older = (year - 1) + minimum.substring(4);
    Path root = Files.createTempDirectory("phone-zones-");
    try {
      cases(root);
      System.out.println("Time zone data: " + checks + " checks passed");
    } finally {
      try (var paths = Files.walk(root)) {
        for (Path file : paths.sorted(Comparator.reverseOrder()).toList()) Files.delete(file);
      }
    }
  }
}
