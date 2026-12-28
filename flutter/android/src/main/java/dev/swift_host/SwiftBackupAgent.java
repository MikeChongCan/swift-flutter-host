package dev.swift_host;

import android.app.backup.BackupAgent;
import android.app.backup.BackupDataInput;
import android.app.backup.BackupDataOutput;
import android.app.backup.FullBackupDataOutput;
import android.content.Context;
import android.os.Build;
import android.os.ParcelFileDescriptor;
import android.system.OsConstants;
import android.system.StructStat;
import java.io.File;
import java.io.IOException;
import java.util.ArrayDeque;

/** Full-data backup. Android can start this agent without the Flutter engine or the Swift library. */
public final class SwiftBackupAgent extends BackupAgent {
  @Override public void onFullBackup(FullBackupDataOutput output) throws IOException {
    backupFiles(this, output);
  }

  /** Custom agents can preserve existing exclusions instead of calling super.onFullBackup. */
  public static void backupFiles(BackupAgent agent, FullBackupDataOutput output) throws IOException {
    BackupRules rules = BackupRules.load(agent);
    if (rules.excludesEverything()) return;
    int flags = Build.VERSION.SDK_INT >= 28 ? output.getTransportFlags() : 0;
    if (!agent.isDeviceProtectedStorage()) {
      new Walker(agent, false, rules, output, flags).visit(agent, agent.getDataDir(), "root");
    }
    Context device = agent.isDeviceProtectedStorage() ? agent : agent.createDeviceProtectedStorageContext();
    new Walker(device, false, rules, output, flags).visit(agent, device.getDataDir(), "device_root");
    File external = agent.getExternalFilesDir(null);
    if (external != null) new Walker(agent, true, rules, output, flags).visit(agent, external, "external");
  }

  // Walk each tree just once. Restarting at files/, databases/ etc. could
  // include a child even though its parent was marked or excluded.
  private static final class Walker {
    final BackupMarks marks;
    final BackupRules rules;
    final FullBackupDataOutput output;
    final int flags;

    Walker(Context context, boolean external, BackupRules rules, FullBackupDataOutput output, int flags) {
      marks = new BackupMarks(context, external);
      this.rules = rules;
      this.output = output;
      this.flags = flags;
    }

    void visit(BackupAgent agent, File base, String rootDomain) throws IOException {
      base = base.getCanonicalFile();
      ArrayDeque<File> pending = new ArrayDeque<>();
      pending.add(base);
      while (!pending.isEmpty()) {
        File file = pending.removeLast();
        StructStat stat = BackupMarks.stat(file);
        if (stat == null) continue;
        boolean directory = OsConstants.S_ISDIR(stat.st_mode);
        if (!directory && !OsConstants.S_ISREG(stat.st_mode)) continue;
        String path = file.equals(base) ? "" : file.getPath().substring(base.getPath().length() + 1);
        if (!rootDomain.equals("external") && file.getParentFile().equals(base)) {
          switch (file.getName()) {
            case "no_backup": case "cache": case "code_cache": case "lib": continue;
          }
        }
        BackupPolicy.Target item = new BackupPolicy.Target(rootDomain, path);
        if (marks.contains(file, stat)) continue;
        if (rules.allows(item.domain, item.path, flags)) agent.fullBackupFile(file, output);
        if (directory) {
          File[] files = file.listFiles();
          if (files == null) throw new IOException("Cannot enumerate backup directory");
          for (File child : files) pending.add(child);
        }
      }
    }
  }

  @Override public void onBackup(ParcelFileDescriptor oldState, BackupDataOutput data,
                                 ParcelFileDescriptor newState) throws IOException {
    throw new IOException("SwiftBackupAgent requires android:fullBackupOnly=true");
  }

  @Override public void onRestore(BackupDataInput data, int version, ParcelFileDescriptor newState) throws IOException {
    throw new IOException("SwiftBackupAgent supports full-data restore only");
  }
}
