package dev.swift_host;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.provider.Settings;
import android.util.Log;
import android.view.View;
import android.view.accessibility.AccessibilityEvent;
import androidx.annotation.Keep;
import java.io.File;
import java.nio.charset.StandardCharsets;

/** What Swift asks of Android and needs an answer for at once. Main thread only. Kept: a release build removes what only native code calls. */
@Keep
final class SystemServices {
  private SystemServices() {}

  /** The application's, set before the library is loaded. */
  static volatile Context context;

  // The next frame carries the new accessibility tree. Never send an old
  // window's event to a replacement activity.
  @Keep
  static boolean screenChanged() {
    var binding = SwiftHostPlugin.activeActivity();
    if (binding == null) return false;
    View root = binding.getActivity().getWindow().getDecorView();
    root.postOnAnimation(() -> {
      if (SwiftHostPlugin.activeActivity() == binding && root.isAttachedToWindow()) {
        root.sendAccessibilityEvent(AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED);
      }
    });
    return true;
  }

  // File operations also run on Swift worker threads. Do not log file names.
  @Keep
  static int backup(byte[] path, int operation) {
    try {
      return BackupMarks.access(context, new String(path, StandardCharsets.UTF_8), operation);
    } catch (java.io.IOException | RuntimeException error) {
      Log.e("SwiftHost", "Backup exclusion unavailable (" + error.getClass().getSimpleName() + ")");
      return -1;
    }
  }

  /** Returns whether an app has taken the link. */
  @Keep
  static boolean open(byte[] url) {
    // Android compares schemes letter by letter.
    Uri link = Uri.parse(new String(url, StandardCharsets.UTF_8)).normalizeScheme();
    Intent intent =
        "app-settings".equals(link.getScheme())
            ? new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.getPackageName(), null))
            : new Intent(Intent.ACTION_VIEW, link);
    try {
      context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
      return true;
    } catch (RuntimeException error) {
      // No app for it, or one that does not let others in. Without the link: it can be private.
      Log.w("swift_host", "a link was not opened: " + error.getClass().getSimpleName());
      return false;
    }
  }

  /** Returns whether an app has taken the file. It may read it, and nothing else of this app. */
  @Keep
  static boolean openFile(byte[] path) {
    File file = new File(new String(path, StandardCharsets.UTF_8));
    if (!file.isFile()) return false;
    Uri address = OpenedFiles.add(context, file);
    Intent intent =
        new Intent(Intent.ACTION_VIEW)
            .setDataAndType(address, OpenedFiles.type(file.getName()))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_GRANT_READ_URI_PERMISSION);
    try {
      context.startActivity(intent);
      return true;
    } catch (RuntimeException error) {
      // Without the name: it can be private.
      Log.w("swift_host", "a file was not opened: " + error.getClass().getSimpleName());
      return false;
    }
  }

  /** Null: no text. Android also gives none while the app is not in front. */
  @Keep
  static byte[] readText() {
    ClipData clip = clipboard().getPrimaryClip();
    if (clip == null || clip.getItemCount() == 0) return null;
    ClipData.Item item = clip.getItemAt(0);
    CharSequence text = item.getText();
    // A copied link. One to a file of another app is no text.
    if (text == null && item.getUri() != null && !"content".equals(item.getUri().getScheme())) text = item.getUri().toString();
    return text == null ? null : text.toString().getBytes(StandardCharsets.UTF_8);
  }

  /** Null empties the clipboard. */
  @Keep
  static boolean writeText(byte[] text) {
    if (text == null) clipboard().clearPrimaryClip();
    else clipboard().setPrimaryClip(ClipData.newPlainText(null, new String(text, StandardCharsets.UTF_8)));
    return true;
  }

  private static ClipboardManager clipboard() {
    return context.getSystemService(ClipboardManager.class);
  }
}
