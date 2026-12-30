package dev.swift_host;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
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
import java.util.LinkedHashSet;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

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

  /** The request whose picker is open, 0 without one. */
  private static int open;
  private static int openLimit;

  private static final ExecutorService worker = Executors.newSingleThreadExecutor();

  private MediaPicker() {}

  static void attach(ActivityPluginBinding binding) {
    binding.addActivityResultListener(instance);
  }

  static void detach(ActivityPluginBinding binding) {
    binding.removeActivityResultListener(instance);
  }

  static void endWithoutChoice() {
    int id = open;
    open = 0;
    if (id != 0) picked(id, null);
  }

  /** Any thread. A null payload means nothing was chosen. */
  @Keep
  private static native void picked(int id, byte[] data);

  /** Returns whether a picker is shown. Its answer comes through {@code picked}. */
  @Keep
  static boolean pick(int id, boolean images, boolean videos, int limit, boolean ordered) {
    ActivityPluginBinding activity = SwiftHostPlugin.activeActivity();
    if (activity == null) return false;
    // Android shows one picker at a time. The one before gets no answer any more, for example when the system has ended it.
    endWithoutChoice();
    int code = FIRST_CODE + id % CODES;
    if (hasPicker() && show(activity, photoPicker(images, videos, limit, ordered), code)) {
      open = id;
      openLimit = limit;
      return true;
    }
    if (!show(activity, documentPicker(images, videos, limit), code)) return false;
    if (ordered && limit != 1) Log.w("swift_host", "photosPicker: this document picker does not provide selection order");
    open = id;
    openLimit = limit;
    return true;
  }

  /** From Android 13 on it is part of Android, on 11 and 12 it comes with an update of the system. */
  private static boolean hasPicker() {
    return Build.VERSION.SDK_INT >= 33 || (Build.VERSION.SDK_INT >= 30 && SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R) >= 2);
  }

  private static Intent photoPicker(boolean images, boolean videos, int limit, boolean ordered) {
    Intent intent = new Intent(MediaStore.ACTION_PICK_IMAGES);
    // Without a type it shows both.
    if (images != videos) intent.setType(images ? "image/*" : "video/*");
    if (limit != 1) {
      int maximum = MediaStore.getPickImagesMaxLimit();
      intent.putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, limit == 0 ? maximum : Math.min(limit, maximum));
      if (ordered) {
        if (Build.VERSION.SDK_INT >= 35 || SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R) >= 12) {
          intent.putExtra(MediaStore.EXTRA_PICK_IMAGES_IN_ORDER, true);
        } else {
          Log.w("swift_host", "photosPicker: this Android version does not provide selection order");
        }
      }
    }
    return intent;
  }

  private static Intent documentPicker(boolean images, boolean videos, int limit) {
    Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE);
    if (limit != 1) intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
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
    int limit = openLimit;
    open = 0;
    if (result != Activity.RESULT_OK || data == null) {
      picked(id, null);
      return true;
    }
    Set<Uri> uris = new LinkedHashSet<>();
    ClipData clip = data.getClipData();
    if (clip != null) {
      for (int i = 0; i < clip.getItemCount(); i++) add(uris, clip.getItemAt(i).getUri());
    }
    add(uris, data.getData());
    if (uris.isEmpty() || (limit > 0 && uris.size() > limit)) {
      Log.w("swift_host", uris.isEmpty() ? "photosPicker: no readable content URI returned" : "photosPicker: too many selected items");
      picked(id, null);
      return true;
    }
    ContentResolver resolver = SystemServices.context.getContentResolver();
    // The queries go to the system or the document provider.
    worker.execute(() -> finish(id, resolver, uris));
    return true;
  }

  private static void add(Set<Uri> uris, @Nullable Uri uri) {
    if (uri != null && ContentResolver.SCHEME_CONTENT.equals(uri.getScheme())) uris.add(uri);
  }

  private static void finish(int id, ContentResolver resolver, Set<Uri> uris) {
    byte[] result = null;
    try {
      JSONArray entries = new JSONArray();
      for (Uri uri : uris) {
        entries.put(new JSONObject().put("url", uri.toString()).put("type", type(resolver, uri)).put("name", name(resolver, uri)));
      }
      result = entries.toString().getBytes(StandardCharsets.UTF_8);
    } catch (JSONException error) {
      Log.w("swift_host", "photosPicker: could not encode selection");
    }
    picked(id, result);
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
