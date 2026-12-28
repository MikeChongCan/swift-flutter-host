package dev.swift_host;

import android.content.Context;
import android.os.Build;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.system.StructStat;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

/** Shared by the app and Android's separate, short-lived backup process. */
final class BackupMarks {
  private static final String ATTRIBUTE = "user.swift_host.exclude";
  private final File index;
  private final boolean external;

  BackupMarks(Context context, boolean external) {
    index = new File(context.getNoBackupFilesDir(), "swift_host_exclusions");
    this.external = external;
  }

  // One empty file per entry. Use the inode within this storage domain
  // so rename preserves the mark. Emulated external storage has unstable inodes.
  private File entry(File file, StructStat stat) {
    if (!external) return new File(index, "i" + stat.st_ino);
    try {
      byte[] path = file.getPath().getBytes(StandardCharsets.UTF_8);
      byte[] digest = MessageDigest.getInstance("SHA-256").digest(path);
      String name = android.util.Base64.encodeToString(digest, android.util.Base64.URL_SAFE | android.util.Base64.NO_WRAP);
      return new File(index, "e" + name);
    } catch (NoSuchAlgorithmException impossible) {
      throw new AssertionError(impossible);
    }
  }

  static StructStat stat(File file) throws IOException {
    try {
      return Os.lstat(file.getPath());
    } catch (ErrnoException error) {
      if (error.errno == OsConstants.ENOENT) return null;
      throw new IOException(error);
    }
  }

  private static boolean unsupported(ErrnoException error) {
    return error.errno == OsConstants.ENOTSUP || error.errno == OsConstants.EPERM
        || error.errno == OsConstants.EACCES;
  }

  // A backup process may have less access to attributes than the writer.
  // Keep an inode receipt for that case. A readable ENODATA still wins over
  // a stale receipt when the filesystem has recycled an inode.
  private File receipt(StructStat stat) {
    return new File(index, "x" + stat.st_ino);
  }

  boolean contains(File file, StructStat stat) throws IOException {
    if (stat(entry(file, stat)) != null) return true;
    if (Build.VERSION.SDK_INT < 26 || external) return false;
    try {
      return Os.getxattr(file.getPath(), ATTRIBUTE) != null;
    } catch (ErrnoException error) {
      if (error.errno == OsConstants.ENODATA) return false;
      if (unsupported(error)) return stat(receipt(stat)) != null;
      throw new IOException(error);
    }
  }

  private static void clear(File mark) throws IOException {
    if (stat(mark) != null && !mark.delete()) throw new IOException("Cannot clear backup mark");
  }

  private void change(File file, StructStat stat, boolean exclude) throws IOException {
    File fallback = entry(file, stat);
    boolean nativeMark = false;
    if (Build.VERSION.SDK_INT >= 26 && !external) {
      try {
        if (exclude) {
          Os.setxattr(file.getPath(), ATTRIBUTE, new byte[] {1}, 0);
          nativeMark = Os.getxattr(file.getPath(), ATTRIBUTE) != null;
        } else {
          Os.removexattr(file.getPath(), ATTRIBUTE);
        }
      } catch (ErrnoException error) {
        if (error.errno != OsConstants.ENODATA &&
            (!unsupported(error) || (!exclude && stat(receipt(stat)) != null))) throw new IOException(error);
      }
    }
    if (exclude) {
      if (!index.isDirectory() && !index.mkdirs() && !index.isDirectory()) throw new IOException("No mark storage");
      File mark = nativeMark ? receipt(stat) : fallback;
      if (!mark.createNewFile() && !mark.isFile()) throw new IOException("Cannot persist backup mark");
      if (nativeMark) clear(fallback);
    } else {
      if (!external) clear(receipt(stat));
      clear(fallback);
    }
  }

  private static boolean inside(File file, File root) throws IOException {
    if (root == null) return false;
    String base = root.getCanonicalPath();
    return file.getPath().equals(base) || file.getPath().startsWith(base + "/");
  }

  // -1 reads, 0 clears, 1 marks. Never acknowledge a mark on another app's
  // storage, a dangling link or a file the installed agent cannot protect.
  static synchronized int access(Context app, String path, int operation) throws IOException {
    File file = new File(path).getCanonicalFile();
    Context device = app.isDeviceProtectedStorage() ? app : app.createDeviceProtectedStorageContext();
    boolean external = false;
    Context storage = app;
    if (inside(file, device.getDataDir())) storage = device;
    else if (!inside(file, app.getDataDir())) {
      if (!inside(file, app.getExternalFilesDir(null))) return -1;
      external = true;
    }
    StructStat before = stat(file);
    if (before == null || !(OsConstants.S_ISREG(before.st_mode) || OsConstants.S_ISDIR(before.st_mode))) return -1;
    BackupRules rules = BackupRules.load(app);
    File base = (external ? app.getExternalFilesDir(null) : storage.getDataDir()).getCanonicalFile();
    String root = external ? "external" : storage == device ? "device_root" : "root";
    String relative = file.equals(base) ? "" : file.getPath().substring(base.getPath().length() + 1);
    if (rules.excludes(new BackupPolicy.Target(root, relative), OsConstants.S_ISDIR(before.st_mode))) {
      if (operation == 0) new BackupMarks(storage, external).change(file, before, false);
      return 1;
    }
    if (!SwiftBackupAgent.class.getName().equals(app.getApplicationInfo().backupAgentName)
        || !rules.fullBackupOnly()) return -2;
    BackupMarks marks = new BackupMarks(storage, external);
    if (operation >= 0) {
      marks.change(file, before, operation == 1);
      StructStat after = stat(file);
      if (after == null || before.st_dev != after.st_dev || before.st_ino != after.st_ino) return -1;
      return marks.contains(file, after) == (operation == 1) ? operation : -1;
    }
    return marks.contains(file, before) ? 1 : 0;
  }
}
