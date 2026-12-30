package dev.swift_host;

import android.Manifest;
import android.app.Activity;
import android.content.ClipData;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import io.flutter.plugin.common.PluginRegistry;
import java.io.File;
import java.io.FileNotFoundException;
import java.util.Arrays;
import java.util.UUID;
import org.json.JSONArray;

/** One writable URI while the camera is visible. Never accepts a path from a caller. */
public final class CameraOutput extends ContentProvider {
  private static volatile CameraOutputFile output;
  private static final class CameraOutputFile {
    final File file;
    final Uri uri;
    CameraOutputFile(Context context) throws Exception {
      File dir = new File(context.getCacheDir(), "swift-camera");
      dir.mkdirs();
      File[] old = dir.listFiles();
      if (old != null) for (File entry : old)
        if (entry.lastModified() < System.currentTimeMillis() - 86400000L) entry.delete();
      file = File.createTempFile("capture-", ".jpg", dir);
      uri = Uri.parse("content://" + context.getPackageName() + ".swift_host.camera/" + UUID.randomUUID());
    }
  }

  static boolean available(Activity activity) {
    PackageManager pm = activity.getPackageManager();
    return pm.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) &&
        new Intent(MediaStore.ACTION_IMAGE_CAPTURE).resolveActivity(pm) != null;
  }

  static boolean declaresCamera(Context context) {
    try {
      String[] permissions = context.getPackageManager().getPackageInfo(context.getPackageName(),
          PackageManager.GET_PERMISSIONS).requestedPermissions;
      return permissions != null && Arrays.asList(permissions).contains(Manifest.permission.CAMERA);
    } catch (PackageManager.NameNotFoundException error) {
      return false;
    }
  }

  static void begin(Activity activity, int id) throws Exception {
    if (!available(activity)) throw new IllegalStateException();
    if (declaresCamera(activity) &&
        activity.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
      activity.requestPermissions(new String[]{Manifest.permission.CAMERA}, Activities.code(id));
    } else capture(id);
  }

  static final PluginRegistry.RequestPermissionsResultListener permission = (code, permissions, grants) -> {
    int id = Activities.pending;
    if (id == 0 || code != Activities.code(id) || !"camera".equals(Activities.action)) return false;
    if (grants.length == 0 || grants[0] != PackageManager.PERMISSION_GRANTED)
      Activities.finish(id, new JSONArray().put("denied"));
    else capture(id);
    return true;
  };

  private static void capture(int id) {
    try {
      Activity activity = Activities.owner.getActivity();
      output = new CameraOutputFile(activity);
      Intent take = new Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT, output.uri);
      take.setClipData(ClipData.newRawUri("photo", output.uri));
      take.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_READ_URI_PERMISSION);
      activity.startActivityForResult(take, Activities.code(id));
    } catch (Exception error) { Activities.finish(id, null); }
  }

  static JSONArray complete(boolean success) {
    CameraOutputFile value = output;
    output = null;
    if (value != null) {
      SystemServices.context.revokeUriPermission(value.uri,
          Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_READ_URI_PERMISSION);
      if (success && value.file.length() > 0) return new JSONArray().put(value.file.getPath());
      value.file.delete();
    }
    return success ? null : new JSONArray();
  }

  @Override public boolean onCreate() { return true; }
  @Override public String getType(Uri uri) { return "image/jpeg"; }
  @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
    CameraOutputFile value = output;
    if (value == null || !uri.equals(value.uri)) throw new FileNotFoundException();
    return ParcelFileDescriptor.open(value.file, ParcelFileDescriptor.parseMode(mode));
  }
  @Override public Cursor query(Uri uri, String[] columns, String where, String[] args, String order) {
    if (columns == null) columns = new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
    MatrixCursor cursor = new MatrixCursor(columns);
    CameraOutputFile value = output;
    if (value != null && uri.equals(value.uri)) {
      MatrixCursor.RowBuilder row = cursor.newRow();
      for (String key : columns) row.add(OpenableColumns.DISPLAY_NAME.equals(key) ? value.file.getName()
          : OpenableColumns.SIZE.equals(key) ? (Object) value.file.length() : null);
    }
    return cursor;
  }
  @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
  @Override public int update(Uri uri, ContentValues v, String s, String[] args) { throw new UnsupportedOperationException(); }
  @Override public int delete(Uri uri, String s, String[] args) { throw new UnsupportedOperationException(); }
}
