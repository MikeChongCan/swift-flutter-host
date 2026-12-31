package dev.swift_host;

import android.app.Activity;
import android.content.ClipData;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Intent;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.os.SystemClock;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;

/** Gate 0 only. Supply the picker result locally, then go through the real resolver and Swift importer. */
public final class PickerProbe extends ContentProvider {
  private static final String[] cases = {"open", "second", "read", "query", "slow", "close", "cleanup"};
  private static final int IDLE = 1500;
  private static final ExecutorService pipes = Executors.newFixedThreadPool(2);
  private static CountDownLatch entered;
  private static volatile boolean opening, closed;
  private static String prefix;

  public static Intent photos(Activity activity) {
    Uri root = Uri.parse("content://" + activity.getPackageName() + ".picker/");
    ClipData photos = ClipData.newRawUri("photos", Uri.withAppendedPath(root, "photo-0"));
    for (int i = 1; i < 12; i++) photos.addItem(new ClipData.Item(Uri.withAppendedPath(root, "photo-" + i)));
    Intent data = new Intent();
    data.setClipData(photos);
    return data;
  }

  public static void choose(Activity activity, int code, int index) {
    if (index == 0) {
      prefix = "picker-" + System.nanoTime() + "-";
      entered = new CountDownLatch(1);
      closed = false;
    }
    String key = index < cases.length ? cases[index] : "extra";
    Uri root = Uri.parse("content://" + activity.getPackageName() + ".picker/");
    Uri choice = Uri.withAppendedPath(root, key);
    Intent data = new Intent().setData(choice);
    if (key.equals("open") || key.equals("read") || key.equals("query")) {
      // A good first member must disappear along with the incomplete one.
      data.setData(Uri.withAppendedPath(root, "partial-" + key));
      data.setClipData(ClipData.newRawUri("selection", choice));
    }
    Activities.main.post(() -> Activities.received(code, Activity.RESULT_OK, data, new ProviderRead<JSONArray>(IDLE) {
      @Override InputStream open(Uri uri) throws IOException {
        InputStream input = super.open(uri);
        if (!"close".equals(uri.getLastPathSegment())) return input;
        // A pipe can report an error on read. To test close itself, wrap the resolver's stream.
        return new FilterInputStream(input) {
          @Override public void close() throws IOException {
            super.close();
            closed = true;
            throw new IOException("after EOF");
          }
        };
      }
    }));
  }

  @Override public Cursor query(Uri uri, String[] columns, String selection, String[] args, String sort) {
    String key = uri.getLastPathSegment();
    if ("query".equals(key)) SystemClock.sleep(IDLE * 2);
    MatrixCursor cursor = new MatrixCursor(new String[]{OpenableColumns.DISPLAY_NAME});
    cursor.addRow(new Object[]{prefix + key + (key.startsWith("photo-") ? ".png" : ".txt")});
    return cursor;
  }

  private static boolean leftovers(File directory) {
    File[] entries = directory.listFiles();
    if (entries == null) return false;
    for (File batch : entries) {
      for (String key : new String[]{"open", "read", "query"}) {
        if (new File(batch, "0/" + prefix + "partial-" + key + ".txt").exists() ||
            new File(batch, "1/" + prefix + key + ".txt").exists()) return true;
      }
    }
    return false;
  }

  @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
    String key = uri.getLastPathSegment();
    boolean photo = key.startsWith("photo-");
    if (photo) SystemClock.sleep(350); // Keep the first copies busy while Swift submits the rest.
    if ("open".equals(key)) {
      opening = true;
      entered.countDown();
      SystemClock.sleep(IDLE * 2); // deliberately ignore cancellation and return a late descriptor
      opening = false;
    }
    if ("second".equals(key)) {
      // Give a cold resolver time to open the first member before testing overlap.
      try { entered.await(IDLE / 2, TimeUnit.MILLISECONDS); }
      catch (InterruptedException error) { throw new FileNotFoundException("interrupted"); }
    }
    boolean failed = ("second".equals(key) && !opening) ||
        ("cleanup".equals(key) && (!closed || leftovers(new File(getContext().getCacheDir(), "swift-import"))));
    byte[] bytes = (failed ? "failed" : key).getBytes(StandardCharsets.UTF_8);
    try {
      ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
      pipes.execute(() -> {
        try (OutputStream out = new ParcelFileDescriptor.AutoCloseOutputStream(pipe[1])) {
          if (photo) {
            Bitmap image = Bitmap.createBitmap(2, 2, Bitmap.Config.ARGB_8888);
            image.eraseColor(0xff000000 | Integer.parseInt(key.substring(6)) * 0x111111);
            image.compress(Bitmap.CompressFormat.PNG, 100, out);
            return;
          }
          for (int i = 0; i < bytes.length; i++) {
            if (i == 1 && "read".equals(key)) SystemClock.sleep(IDLE * 2);
            if (i > 0 && "slow".equals(key)) SystemClock.sleep(700);
            out.write(bytes[i]);
          }
        } catch (IOException ignored) {
          // A timed-out reader has already closed its end of the pipe.
        }
      });
      return pipe[0];
    } catch (IOException error) {
      throw new FileNotFoundException("pipe");
    }
  }

  @Override public boolean onCreate() { return true; }
  @Override public String getType(Uri uri) {
    return uri.getLastPathSegment().startsWith("photo-") ? "image/png" : "text/plain";
  }
  @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
  @Override public int update(Uri uri, ContentValues values, String s, String[] a) { throw new UnsupportedOperationException(); }
  @Override public int delete(Uri uri, String s, String[] a) { throw new UnsupportedOperationException(); }
}
