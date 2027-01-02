package dev.swift_host;

import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Properties;
import java.util.function.Consumer;
import java.util.zip.CRC32;

import static java.nio.charset.StandardCharsets.US_ASCII;

/** Choose one complete ICU set before loading Swift. The phone's Java ICU can
 * have a different version from either of the files it lets us read. */
final class TimeZoneData {
  interface Assets { InputStream open(String name) throws IOException; }

  private static final String[] FILES = {"zoneinfo64.res", "timezoneTypes.res", "metaZones.res", "windowsZones.res"};
  private static final String[] KEYS = {"TZVersion", "typeMap", "metazoneInfo", "mapTimezones"};
  final File directory;
  final String version;
  final String systemVersion;

  private TimeZoneData(File directory, String version, String systemVersion) {
    this.directory = directory;
    this.version = version;
    this.systemVersion = systemVersion;
  }

  static TimeZoneData select(File root, File update, File cache, Assets assets, Consumer<String> warning)
      throws IOException {
    Properties pin = new Properties();
    try (InputStream input = assets.open("pin.properties")) { pin.load(input); }
    String minimum = pin.getProperty("version");
    require(validVersion(minimum), "Invalid packaged time zone version");

    List<File> sources = new ArrayList<>();
    File[] versions = new File(root, "etc/tz/versioned").listFiles();
    if (versions != null) {
      for (File version : versions) {
        if (version.getName().matches("[0-9]+")) sources.add(new File(version, "icu"));
      }
    }
    sources.add(new File(root, "etc/icu"));
    if (update != null) sources.add(update); // Android stopped using this copy in 14.
    sources.add(new File(root, "etc/icu/icu_tzdata.dat"));

    File loose = null;
    byte[][] packed = null;
    String system = null;
    for (File source : sources) {
      if (!source.canRead()) continue;
      boolean folder = source.isDirectory();
      if (folder && !new File(source, FILES[0]).exists()) continue;
      try {
        byte[][] files = folder ? null : unpack(read(source));
        String candidate = null;
        for (int i = 0; i < FILES.length; ++i) {
          byte[] bytes = folder ? read(new File(source, FILES[i])) : files[i];
          String value = resource(bytes, KEYS[i]);
          if (i == 0) candidate = value;
        }
        if (system == null || newer(candidate, system)) {
          loose = folder ? source : null;
          packed = files;
          system = candidate;
        }
      } catch (IOException | IndexOutOfBoundsException bad) {
        warning.accept("Ignoring incomplete time zone data in " + source + " (" + bad.getMessage() + ")");
      }
    }
    if (system != null && newer(system, minimum)) {
      if (loose != null) return new TimeZoneData(loose, system, system);
      File dir = install(cache, "system-" + system, packed, pin, assets);
      return new TimeZoneData(dir, system, system);
    }
    File dir = install(cache, "pinned-" + pin.getProperty("revision"), null, pin, assets);
    return new TimeZoneData(dir, minimum, system);
  }

  private static boolean newer(String a, String b) {
    int year = a.substring(0, 4).compareTo(b.substring(0, 4));
    if (year != 0) return year > 0;
    // IANA continues after z with za, zb, ... and after zz with zza.
    return a.length() != b.length() ? a.length() > b.length() : a.compareTo(b) > 0;
  }

  private static boolean validVersion(String version) {
    return version != null && version.matches("20[0-9]{2}[a-z]+");
  }

  private static void require(boolean valid, String reason) throws IOException {
    if (!valid) throw new IOException(reason);
  }

  private static byte[] read(File file) throws IOException {
    long length = file.length();
    require(length >= 32 && length <= 4 * 1024 * 1024, "Invalid length of " + file.getName());
    try (DataInputStream input = new DataInputStream(new FileInputStream(file))) {
      byte[] bytes = new byte[(int) length];
      input.readFully(bytes);
      return bytes;
    }
  }

  // ICU UDataHeader. All supported Android ABIs use little-endian UTF-16.
  private static int header(ByteBuffer data, String format) throws IOException {
    int end = data.getChar(0);
    require(end >= 24 && end <= data.limit() - 4 && end % 4 == 0 && data.limit() % 4 == 0 &&
        data.getChar(2) == 0x27da &&
        data.getChar(8) == 0 && data.get(10) == 2 && format.equals(new String(data.array(), 12, 4, US_ASCII)),
        "Invalid ICU " + format + " header");
    return end;
  }

  // ICU ResB format 2/3, the standalone little-endian bundles in Android's
  // tzdata APEX. Read the root table's actual TZVersion resource. Searching
  // the byte stream for a year can pick up a different string or stale data.
  private static String resource(byte[] bytes, String requiredKey) throws IOException {
    ByteBuffer data = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
    int base = header(data, "ResB");
    int root = data.getInt(base);
    int keys = data.getInt(base + 8);
    int top = data.getInt(base + 16);
    int strings = data.getInt(base + 28);
    require((data.get(16) == 2 || data.get(16) == 3) && (root >>> 28) == 2 &&
        keys >= 8 && keys < strings && strings <= (root & 0xfffffff) && (root & 0xfffffff) < top &&
        top <= (bytes.length - base) / 4 && bytes.length - base - 4 * top < 16, "Invalid resource bounds");
    int table = base + 4 * (root & 0xfffffff);
    int count = data.getChar(table);
    int values = (table + 2 + 2 * count + 3) & ~3;
    require(values + 4 * count <= base + 4 * top, "Truncated table");
    // Both metaZones and windowsZones have a mapTimezones. Only the
    // Windows bundle has this as its sole root key.
    if (requiredKey.equals("mapTimezones")) require(count == 1, "Invalid Windows mapping");
    for (int i = 0; i < count; ++i) {
      int key = base + data.getChar(table + 2 + 2 * i);
      int length = requiredKey.length();
      if (key + length >= base + 4 * keys || data.get(key + length) != 0 ||
          !requiredKey.equals(new String(bytes, key, length, US_ASCII))) continue;
      int word = data.getInt(values + 4 * i);
      int kind = word >>> 28;
      int offset = word & 0xfffffff;
      if (!requiredKey.equals("TZVersion")) {
        require(kind == 2 && offset >= strings && offset < top, "Invalid " + requiredKey);
        return null;
      }
      // Short, NUL-terminated STRING_V2 in the bundle's 16-bit section.
      require(kind == 6 && offset < 2 * (strings - keys), "Invalid TZVersion");
      int start = base + 4 * keys + 2 * offset;
      StringBuilder version = new StringBuilder();
      for (int j = start; j < base + 4 * strings && j < start + 32; j += 2) {
        char c = data.getChar(j);
        if (c == 0 && validVersion(version.toString())) return version.toString();
        version.append(c);
      }
      throw new IOException("Invalid TZVersion string");
    }
    throw new IOException("Missing " + requiredKey);
  }

  // The CmnD offsets are relative to the end of the header. Only the four
  // known resource names can ever become file names in the private cache.
  private static byte[][] unpack(byte[] bytes) throws IOException {
    ByteBuffer data = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
    int base = header(data, "CmnD");
    int count = data.getInt(base);
    require(data.get(16) == 1 && count >= FILES.length && count <= (bytes.length - base - 4) / 8,
        "Invalid archive table");
    int names = base + 4 + count * 8;
    int first = base + data.getInt(base + 8);
    require(first > names && first < bytes.length, "Invalid archive table");
    byte[][] files = new byte[FILES.length][];
    for (int i = 0; i < count; i++) {
      int entry = base + 4 + i * 8;
      int name = base + data.getInt(entry);
      int start = base + data.getInt(entry + 4);
      int end = i + 1 < count ? base + data.getInt(entry + 12) : bytes.length;
      require(name >= names && name < first && first <= start && start < end && end <= bytes.length,
          "Invalid archive entry");
      int stop = name;
      while (stop < first && bytes[stop] > 0) ++stop;
      require(stop > name && stop < first && bytes[stop] == 0, "Invalid archive name");
      String path = new String(bytes, name, stop - name, US_ASCII);
      String file = path.substring(path.lastIndexOf('/') + 1);
      for (int j = 0; j < FILES.length; j++) {
        if (!file.equals(FILES[j])) continue;
        require(files[j] == null, "Duplicate " + file);
        files[j] = Arrays.copyOfRange(bytes, start, end);
      }
    }
    for (int i = 0; i < FILES.length; i++) require(files[i] != null, "Missing " + FILES[i]);
    return files;
  }

  // The build verifies SHA-256 before the APK is signed. These CRCs only
  // detect damage to the private copy, without starting a security provider.
  private static String checksum(byte[] bytes) {
    CRC32 crc = new CRC32();
    crc.update(bytes);
    return Long.toString(crc.getValue());
  }

  private static boolean matches(File folder, byte[][] packed, Properties pin) {
    if (!folder.isDirectory()) return false;
    try {
      for (int i = 0; i < FILES.length; ++i) {
        byte[] bytes = read(new File(folder, FILES[i]));
        if (packed != null) {
          if (!Arrays.equals(bytes, packed[i])) return false;
        } else if (!checksum(bytes).equals(pin.getProperty("crc32." + FILES[i]))) {
          return false;
        }
      }
      return true;
    } catch (IOException invalid) {
      return false;
    }
  }

  private static File install(File cache, String key, byte[][] packed, Properties pin, Assets assets) throws IOException {
    File folder = new File(cache, key);
    if (matches(folder, packed, pin)) return folder;
    Files.createDirectories(cache.toPath());
    // A foreground and background process can both see a miss. Never publish
    // an incomplete folder, even when replacing a damaged or stale cache.
    try (FileChannel channel = FileChannel.open(new File(cache, "lock").toPath(),
             StandardOpenOption.CREATE, StandardOpenOption.WRITE);
         var lock = channel.lock()) {
      if (matches(folder, packed, pin)) return folder;
      File temp = new File(cache, ".unpacking");
      discard(temp); // A process may have ended during the previous write.
      require(temp.mkdir(), "Cannot create time zone staging directory");
      try {
        for (int i = 0; i < FILES.length; ++i) {
          File file = new File(temp, FILES[i]);
          if (packed == null) {
            try (InputStream input = assets.open(FILES[i])) { Files.copy(input, file.toPath()); }
          } else {
            Files.write(file.toPath(), packed[i]);
          }
        }
        require(matches(temp, packed, pin), "Time zone data failed verification");
        if (folder.exists()) {
          File old = new File(cache, ".invalid");
          discard(old);
          require(folder.renameTo(old), "Cannot replace damaged time zone data");
        }
        require(temp.renameTo(folder), "Cannot install time zone data");
      } finally {
        discard(temp);
      }
      File[] old = cache.listFiles();
      if (old != null) {
        for (File file : old) if (file.isDirectory() && !file.equals(folder)) discard(file);
      }
    }
    return folder;
  }

  private static void discard(File folder) {
    for (String name : FILES) new File(folder, name).delete();
    folder.delete();
  }
}
