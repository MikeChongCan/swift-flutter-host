package dev.swift_host;

import android.graphics.Bitmap;
import android.graphics.Matrix;
import android.graphics.RectF;
import android.graphics.pdf.PdfRenderer;
import android.graphics.pdf.content.PdfPageTextContent;
import android.graphics.pdf.models.PageMatchBounds;
import android.os.Build;
import android.os.ParcelFileDescriptor;
import android.util.Log;
import androidx.annotation.RequiresApi;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import org.json.JSONArray;
import org.json.JSONObject;

/** A PDF document owns one seekable descriptor. An operation opens at most one page at a time. */
final class PdfPages {
  private static final int MAX_RASTER_SIDE = 4096;
  private static final AtomicLong nextID = new AtomicLong(1);
  private static final ConcurrentHashMap<Long, PdfRenderer> openDocuments = new ConcurrentHashMap<>();

  private PdfPages() {}

  static byte[] call(String action, JSONObject options, byte[] data) throws Exception {
    if ("pdf.open".equals(action)) return open(data);
    long id = options.getLong("id");
    PdfRenderer document = openDocuments.get(id);
    if (document == null) return null;
    synchronized (document) {
      if (openDocuments.get(id) != document) return null;
      if ("pdf.close".equals(action)) {
        openDocuments.remove(id);
        document.close();
        return null;
      }
      try (PdfRenderer.Page page = document.openPage(options.getInt("page"))) {
        switch (action) {
          case "pdf.page": return json(new JSONArray().put(page.getWidth()).put(page.getHeight()));
          case "pdf.raster": return raster(page, options.getInt("width"), options.getInt("height"));
          case "pdf.text":
            return Build.VERSION.SDK_INT >= 35 ? Text.read(page).getBytes(StandardCharsets.UTF_8) : null;
          case "pdf.lines": return Build.VERSION.SDK_INT >= 35 ? Text.lines(page) : null;
          default: throw new IllegalArgumentException("Unknown PDF operation");
        }
      }
    }
  }

  private static byte[] open(byte[] data) throws Exception {
    File file = File.createTempFile("document-", ".pdf", SystemServices.context.getCacheDir());
    PdfRenderer renderer = null;
    try {
      try (FileOutputStream output = new FileOutputStream(file)) {
        output.write(data);
      }
      ParcelFileDescriptor descriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
      try {
        renderer = new PdfRenderer(descriptor);
      } catch (Exception error) {
        descriptor.close();
        throw error;
      }
      long id = nextID.getAndIncrement();
      byte[] response = json(new JSONObject().put("id", id).put("pageCount", renderer.getPageCount())
          .put("canReadText", Build.VERSION.SDK_INT >= 35));
      openDocuments.put(id, renderer);
      renderer = null;
      return response;
    } finally {
      try {
        if (renderer != null) renderer.close();
      } finally {
        // PdfRenderer keeps the descriptor open on Linux after unlink.
        if (!file.delete()) Log.w("swift_host", "Could not remove the temporary PDF");
      }
    }
  }

  private static byte[] raster(PdfRenderer.Page page, int width, int height) {
    if (width <= 0 || height <= 0 || width > MAX_RASTER_SIDE || height > MAX_RASTER_SIDE) return null;
    Bitmap bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
    try {
      Matrix transform = new Matrix();
      transform.setScale((float) width / page.getWidth(), (float) height / page.getHeight());
      page.render(bitmap, null, transform, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
      // Bitmap.getPixels gives straight ARGB. Swift uses tightly packed RGBA, top row first.
      byte[] rgba = new byte[width * height * 4];
      int[] row = new int[width];
      for (int y = 0, offset = 0; y < height; y++) {
        bitmap.getPixels(row, 0, width, 0, y, width, 1);
        for (int pixel : row) {
          rgba[offset++] = (byte) (pixel >> 16);
          rgba[offset++] = (byte) (pixel >> 8);
          rgba[offset++] = (byte) pixel;
          rgba[offset++] = (byte) (pixel >>> 24);
        }
      }
      return rgba;
    } finally {
      bitmap.recycle();
    }
  }

  private static byte[] json(Object value) {
    return value.toString().getBytes(StandardCharsets.UTF_8);
  }

  @RequiresApi(35)
  private static final class Text {
    static String read(PdfRenderer.Page page) {
      StringBuilder text = new StringBuilder();
      for (PdfPageTextContent content : page.getTextContents()) {
        if (text.length() > 0) text.append('\n');
        text.append(content.getText());
      }
      return text.toString();
    }

    static byte[] lines(PdfRenderer.Page page) throws Exception {
      JSONArray lines = new JSONArray();
      int searchFrom = 0;
      for (String row : read(page).split("\\r\\n|\\r|\\n")) {
        String line = row.trim();
        if (line.isEmpty()) continue;
        PageMatchBounds next = null;
        for (PageMatchBounds match : page.searchText(line)) {
          int index = match.getTextStartIndex();
          if (index >= searchFrom && (next == null || index < next.getTextStartIndex())) next = match;
        }
        RectF rect = new RectF();
        if (next != null) {
          searchFrom = next.getTextStartIndex() + line.length();
          for (RectF bound : next.getBounds()) rect.union(bound);
        }
        // A missing line bound remains missing. Selection callers can use the raw page text.
        JSONObject item = new JSONObject().put("text", line);
        if (!rect.isEmpty()) {
          item.put("bounds", new JSONArray().put(rect.left).put(page.getHeight() - rect.bottom)
              .put(rect.width()).put(rect.height()));
        }
        lines.put(item);
      }
      return json(lines);
    }
  }
}
