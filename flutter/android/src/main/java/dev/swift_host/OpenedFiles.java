package dev.swift_host;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import android.webkit.MimeTypeMap;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.io.File;
import java.io.FileNotFoundException;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Gives the files that the app opens in other apps to them. Not exported: only an app that Android has given the address to can ask, only for
 * that file, and only to read. Preview addresses last for this process. Shared snapshots are held in the app cache.
 */
public final class OpenedFiles extends ContentProvider {
  private static final Map<String, File> files = new ConcurrentHashMap<>();

  static Uri add(Context context, File file) {
    String key = UUID.randomUUID().toString();
    files.put(key, file);
    return new Uri.Builder().scheme("content").authority(context.getPackageName() + ".swift_host.files").appendPath(key).appendPath(file.getName()).build();
  }

  static Uri share(Context context, File snapshot) {
    return new Uri.Builder().scheme("content").authority(context.getPackageName() + ".swift_host.files")
        .appendPath("share").appendPath(snapshot.getParentFile().getName()).appendPath(snapshot.getName()).build();
  }

  static String type(String name) {
    int dot = name.lastIndexOf('.');
    String type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substring(dot + 1).toLowerCase(Locale.ROOT));
    return dot < 0 || type == null ? "application/octet-stream" : type;
  }

  private File file(Uri uri) throws FileNotFoundException {
    List<String> path = uri.getPathSegments();
    File file = path.size() == 3 && path.get(0).equals("share")
        ? ShareFiles.find(getContext().getCacheDir(), path.get(1), path.get(2))
        : path.size() == 2 ? files.get(path.get(0)) : null;
    if (file == null) throw new FileNotFoundException();
    return file;
  }

  @Override
  public boolean onCreate() {
    return true;
  }

  @Override
  public ParcelFileDescriptor openFile(@NonNull Uri uri, @NonNull String mode) throws FileNotFoundException {
    if (!mode.equals("r")) throw new SecurityException("only for reading");
    return ParcelFileDescriptor.open(file(uri), ParcelFileDescriptor.MODE_READ_ONLY);
  }

  @Override
  public String getType(@NonNull Uri uri) {
    try {
      return type(file(uri).getName());
    } catch (FileNotFoundException error) {
      return null;
    }
  }

  @Override
  public Cursor query(@NonNull Uri uri, @Nullable String[] columns, @Nullable String where, @Nullable String[] values, @Nullable String order) {
    if (columns == null) columns = new String[] {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
    MatrixCursor cursor = new MatrixCursor(columns);
    try {
      File file = file(uri);
      Object[] row = new Object[columns.length];
      for (int i = 0; i < row.length; i++) {
        row[i] = OpenableColumns.DISPLAY_NAME.equals(columns[i]) ? file.getName() : OpenableColumns.SIZE.equals(columns[i]) ? (Object) file.length() : null;
      }
      cursor.addRow(row);
    } catch (FileNotFoundException error) {
      // No row.
    }
    return cursor;
  }

  @Override
  public Uri insert(@NonNull Uri uri, @Nullable ContentValues values) {
    throw new UnsupportedOperationException();
  }

  @Override
  public int update(@NonNull Uri uri, @Nullable ContentValues values, @Nullable String where, @Nullable String[] arguments) {
    throw new UnsupportedOperationException();
  }

  @Override
  public int delete(@NonNull Uri uri, @Nullable String where, @Nullable String[] arguments) {
    throw new UnsupportedOperationException();
  }
}
