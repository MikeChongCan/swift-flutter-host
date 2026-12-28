package dev.swift_host;

import android.content.Context;
import android.graphics.Rect;
import com.googlecode.tesseract.android.ResultIterator;
import com.googlecode.tesseract.android.TessBaseAPI;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import org.json.JSONArray;
import org.json.JSONObject;

/** Recognize one upright grayscale crop at a time. Keep native model and image memory bounded. */
final class OfflineText {
  private OfflineText() {}

  static synchronized byte[] call(String action, JSONObject options, byte[] data) throws Exception {
    if (!"ocr.read".equals(action)) throw new IllegalArgumentException("unknown text recognition operation");
    int width = options.getInt("width"), height = options.getInt("height");
    if (width < 1 || height < 1 || width > 8192 || height > 8192
        || width * height > 4 * 1024 * 1024 || data.length != width * height) {
      throw new IllegalArgumentException("invalid text recognition image size");
    }
    Context context = SystemServices.context;
    boolean correction = options.getBoolean("correction");
    File root = new File(context.getNoBackupFilesDir(), "ocr-fast-87416418/" + (correction ? "full" : "plain"));
    String languages = options.getString("languages");
    for (String language : languages.split("\\+", -1)) install(context, root, language, correction);

    TessBaseAPI api = new TessBaseAPI();
    try {
      if (!api.init(root.getAbsolutePath(), languages, TessBaseAPI.OEM_LSTM_ONLY)) {
        throw new IOException("could not load offline text models");
      }
      api.setPageSegMode(TessBaseAPI.PageSegMode.PSM_SINGLE_BLOCK);
      api.setImage(data, width, height, 1, width);
      String text = api.getUTF8Text(); // Run recognition before obtaining the iterator.
      if (text == null) throw new IOException("offline text recognition failed");
      JSONArray lines = new JSONArray();
      if (!text.isEmpty()) readLines(api, lines);
      return lines.toString().getBytes(StandardCharsets.UTF_8);
    } finally {
      api.recycle();
    }
  }

  private static void readLines(TessBaseAPI api, JSONArray lines) throws Exception {
    ResultIterator iterator = api.getResultIterator();
    if (iterator == null) throw new IOException("missing text locations");
    int level = TessBaseAPI.PageIteratorLevel.RIL_TEXTLINE;
    try {
      iterator.begin();
      do {
        String line = iterator.getUTF8Text(level);
        if (line == null || line.trim().isEmpty()) continue;
        Rect box = iterator.getBoundingRect(level);
        lines.put(new JSONObject().put("text", line.trim()).put("confidence", iterator.confidence(level))
            .put("left", box.left).put("top", box.top).put("right", box.right).put("bottom", box.bottom));
      } while (iterator.next(level));
    } finally {
      iterator.delete();
    }
  }

  // Tesseract opens the trained data by path. Publish a file only after the full asset has been copied.
  private static void install(Context context, File root, String language, boolean correction) throws IOException {
    if (!"eng".equals(language) && !"fra".equals(language) && !"chi_sim".equals(language)) {
      throw new IOException("unavailable offline language");
    }
    String asset = "tessdata/" + language + ".traineddata";
    File model = new File(root, asset);
    if (model.isFile() && model.length() > 0) return;
    File directory = model.getParentFile();
    if (!directory.mkdirs() && !directory.isDirectory()) throw new IOException("cannot create model directory");
    File temporary = File.createTempFile(language, ".tmp", directory);
    try (InputStream input = context.getAssets().open(asset)) {
      Files.copy(input, temporary.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
      if (!correction) removeDictionaries(temporary);
      if (!temporary.renameTo(model)) throw new IOException("cannot install text recognition data");
    } finally {
      temporary.delete();
    }
  }

  // Tesseract 5.5.1 LSTMRecognizer::LoadDictionary does not inherit the load_*_dawg flags.
  // In our pinned models, TessdataManager stores 24 little-endian offsets. Remove components
  // 18–20 (punctuation, words, numbers) from the private copy only. Keep the network unchanged.
  private static void removeDictionaries(File file) throws IOException {
    byte[] bytes = Files.readAllBytes(file.toPath());
    ByteBuffer table = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
    if (bytes.length < 196 || table.getInt() != 24) throw new IOException("unknown text model format");
    int start = Math.toIntExact(table.getLong(4 + 8 * 18));
    int end = Math.toIntExact(table.getLong(4 + 8 * 21));
    if (start < 196 || end <= start || end >= bytes.length) throw new IOException("invalid dictionary offsets");
    for (int i = 18; i <= 20; i++) table.putLong(4 + 8 * i, -1);
    for (int i = 21; i < 24; i++) {
      int at = 4 + 8 * i;
      table.putLong(at, table.getLong(at) - (end - start));
    }
    try (FileOutputStream output = new FileOutputStream(file)) {
      output.write(bytes, 0, start);
      output.write(bytes, end, bytes.length - end);
    }
  }
}
