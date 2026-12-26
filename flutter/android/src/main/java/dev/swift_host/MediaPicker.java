package dev.swift_host;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ContentResolver;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.ext.SdkExtensions;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import android.util.Log;
import androidx.annotation.Keep;
import androidx.annotation.Nullable;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Android's own picker for photos and videos, which needs no permission. Where there is none, the picker for documents. Main thread only,
 * except {@code copy}. Kept: a release build removes what only native code calls.
 */
@Keep
final class MediaPicker implements PluginRegistry.ActivityResultListener {
  private static final MediaPicker instance = new MediaPicker();

  /** Request codes from here on; the library's number of the request is added. */
  private static final int FIRST_CODE = 0x5F00;

  private static final int CODES = 0x100;

  /** Of every engine with an activity, the latest last. */
  private static final ArrayList<ActivityPluginBinding> activities = new ArrayList<>();

  /** The request whose picker is open, 0 without one. */
  private static int open;

  /** The one that gets the answer of the open picker. Null while Android builds it again. */
  @Nullable private static ActivityPluginBinding asking;

  private static final ExecutorService worker = Executors.newSingleThreadExecutor();

  private MediaPicker() {}

  static void attach(ActivityPluginBinding binding) {
    activities.add(binding);
    binding.addActivityResultListener(instance);
    if (open != 0 && asking == null) asking = binding;
  }

  /** {@code comesBack}: Android builds the activity again at once, and the new one gets the answer. */
  static void detach(ActivityPluginBinding binding, boolean comesBack) {
    binding.removeActivityResultListener(instance);
    activities.remove(binding);
    if (open == 0 || asking != binding) return;
    asking = null;
    if (!comesBack) endWithoutChoice();
  }

  private static void endWithoutChoice() {
    int id = open;
    open = 0;
    asking = null;
    if (id != 0) picked(id, null, null, null);
  }

  /** Any thread. {@code url} null: nothing was chosen. */
  @Keep
  private static native void picked(int id, byte[] url, byte[] type, byte[] name);

  /** Returns whether a picker is shown. Its answer comes through {@code picked}. */
  @Keep
  static boolean pick(int id, boolean images, boolean videos) {
    if (activities.isEmpty()) return false;
    // Android shows one picker at a time. The one before gets no answer any more, for example when the system has ended it.
    endWithoutChoice();
    ActivityPluginBinding activity = activities.get(activities.size() - 1);
    int code = FIRST_CODE + id % CODES;
    if ((hasPicker() && show(activity, photoPicker(images, videos), code)) || show(activity, documentPicker(images, videos), code)) {
      open = id;
      asking = activity;
      return true;
    }
    return false;
  }

  /** From Android 13 on it is part of Android, on 11 and 12 it comes with an update of the system. */
  private static boolean hasPicker() {
    return Build.VERSION.SDK_INT >= 33 || (Build.VERSION.SDK_INT >= 30 && SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R) >= 2);
  }

  private static Intent photoPicker(boolean images, boolean videos) {
    Intent intent = new Intent(MediaStore.ACTION_PICK_IMAGES);
    // Without a type it shows both.
    if (images != videos) intent.setType(images ? "image/*" : "video/*");
    return intent;
  }

  private static Intent documentPicker(boolean images, boolean videos) {
    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE);
    if (images != videos) return intent.setType(images ? "image/*" : "video/*");
    return intent.setType("*/*").putExtra(Intent.EXTRA_MIME_TYPES, new String[] {"image/*", "video/*"});
  }

  private static boolean show(ActivityPluginBinding activity, Intent intent, int code) {
    try {
      activity.getActivity().startActivityForResult(intent, code);
      return true;
    } catch (ActivityNotFoundException error) {
      return false;
    }
  }

  @Override
  public boolean onActivityResult(int code, int result, @Nullable Intent data) {
    if (code < FIRST_CODE || code >= FIRST_CODE + CODES) return false;
    // Of a request before this process, or before this engine.
    if (open == 0 || code != FIRST_CODE + open % CODES) return true;
    int id = open;
    open = 0;
    asking = null;
    Uri uri = result == Activity.RESULT_OK && data != null ? data.getData() : null;
    if (uri == null) {
      picked(id, null, null, null);
      return true;
    }
    ContentResolver resolver = SystemServices.context.getContentResolver();
    // Both questions go to another process.
    worker.execute(() -> picked(id, bytes(uri.toString()), bytes(type(resolver, uri)), bytes(name(resolver, uri))));
    return true;
  }

  @Nullable
  private static byte[] bytes(@Nullable String text) {
    return text == null ? null : text.getBytes(StandardCharsets.UTF_8);
  }

  @Nullable
  private static String type(ContentResolver resolver, Uri uri) {
    try {
      return resolver.getType(uri);
    } catch (RuntimeException error) {
      return null;
    }
  }

  @Nullable
  private static String name(ContentResolver resolver, Uri uri) {
    try (Cursor cursor = resolver.query(uri, new String[] {OpenableColumns.DISPLAY_NAME}, null, null, null)) {
      return cursor != null && cursor.moveToFirst() ? cursor.getString(0) : null;
    } catch (RuntimeException error) {
      return null;
    }
  }

  /** Any thread but the main one: the file can be large, or come from the network. */
  @Keep
  static boolean copy(byte[] url, byte[] path) {
    Uri uri = Uri.parse(new String(url, StandardCharsets.UTF_8));
    try (InputStream in = SystemServices.context.getContentResolver().openInputStream(uri);
        OutputStream out = new FileOutputStream(new String(path, StandardCharsets.UTF_8))) {
      if (in == null) return false;
      byte[] buffer = new byte[1 << 16];
      for (int count = in.read(buffer); count >= 0; count = in.read(buffer)) out.write(buffer, 0, count);
      return true;
    } catch (Exception error) {
      // Without the address: it can be private.
      Log.w("swift_host", "a photo or video cannot be read: " + error.getClass().getSimpleName());
      return false;
    }
  }
}
