package dev.swift_host;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.ColorSpace;
import android.graphics.Matrix;
import android.media.ExifInterface;
import android.util.Log;
import androidx.annotation.Keep;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

/** Bounded decoding and encoding with Android's system codecs. Called by the native media bridge. */
@Keep
final class PictureCodec {
  private static final int MAX_ENCODED = 64 * 1024 * 1024;
  private static final int MAX_SOURCE_PIXELS = 64 * 1024 * 1024;
  private static final int MAX_WORK_PIXELS = 8 * 1024 * 1024;
  private static final int MAX_OUTPUT_PIXELS = 4 * 1024 * 1024;
  private static final int MAX_OUTPUT_SIDE = 8192;

  private PictureCodec() {}

  // Each codec can allocate a sampled bitmap, output bitmap and a wire buffer. Run one at a time.
  @Keep
  static synchronized byte[] call(String action, JSONObject options, byte[] data) throws Exception {
    switch (action) {
      case "image.info":
        return new ImageFile(data).info();
      case "image.decode": {
        Bitmap bitmap = new ImageFile(data).decode(options);
        try {
          return rgba(bitmap);
        } finally {
          bitmap.recycle();
        }
      }
      case "image.transcode": {
        Bitmap bitmap = new ImageFile(data).decode(options);
        try {
          return compress(bitmap, options);
        } finally {
          bitmap.recycle();
        }
      }
      case "image.encode": {
        Bitmap bitmap = fromRGBA(data, options.getInt("width"), options.getInt("height"));
        try {
          return compress(bitmap, options);
        } finally {
          bitmap.recycle();
        }
      }
      case "image.compatibleFile": {
        Bitmap bitmap = new ImageFile(options.getString("input")).decode(options);
        try (OutputStream output = new FileOutputStream(options.getString("output"))) {
          compress(bitmap, Bitmap.CompressFormat.JPEG, 93, output);
          return new byte[] {1};
        } finally {
          bitmap.recycle();
        }
      }
      default:
        throw new IllegalArgumentException("unknown picture operation");
    }
  }

  private static final class ImageFile {
    private final byte[] bytes;
    private final String path;

    ImageFile(byte[] bytes) throws IOException {
      if (bytes.length == 0 || bytes.length > MAX_ENCODED) throw new IOException("encoded picture size limit");
      this.bytes = bytes;
      path = null;
    }

    ImageFile(String path) throws IOException {
      long length = new File(path).length();
      if (length <= 0 || length > MAX_ENCODED) throw new IOException("encoded picture size limit");
      this.path = path;
      bytes = null;
    }

    private Bitmap read(BitmapFactory.Options options) {
      return bytes != null ? BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options)
                           : BitmapFactory.decodeFile(path, options);
    }

    private BitmapFactory.Options bounds() throws IOException {
      BitmapFactory.Options options = new BitmapFactory.Options();
      options.inJustDecodeBounds = true;
      read(options);
      if (options.outWidth < 1 || options.outHeight < 1 || options.outMimeType == null) {
        throw new IOException("unrecognized or unsupported picture");
      }
      return options;
    }

    private int orientation(String mime) {
      // Other formats do not have an EXIF transform supported by Android's metadata reader.
      switch (mime) {
        case "image/jpeg": case "image/heif": case "image/heic": case "image/avif":
        case "image/png": case "image/webp":
          try {
            ExifInterface exif = bytes != null ? new ExifInterface(new ByteArrayInputStream(bytes)) : new ExifInterface(path);
            int value = exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, 1);
            return value >= 1 && value <= 8 ? value : 1;
          } catch (IOException error) {
            Log.w("swift_host", "Picture codec could not read orientation");
          }
      }
      return 1;
    }

    byte[] info() throws IOException {
      BitmapFactory.Options header = bounds();
      byte[] mime = header.outMimeType.getBytes(StandardCharsets.US_ASCII);
      return ByteBuffer.allocate(12 + mime.length).putInt(header.outWidth).putInt(header.outHeight)
          .putInt(orientation(header.outMimeType)).put(mime).array();
    }

    Bitmap decode(JSONObject request) throws IOException {
      BitmapFactory.Options options = bounds();
      int width = options.outWidth;
      int height = options.outHeight;
      long sourcePixels = (long) width * height;
      if (sourcePixels > MAX_SOURCE_PIXELS) throw new IOException("picture exceeds 64 MiPixels");
      int orientation = request.optBoolean("transform")
          ? request.optInt("orientation", 0) : 1;
      if (orientation < 1 || orientation > 8) orientation = orientation(options.outMimeType);
      boolean swapped = orientation >= 5;
      int maxWidth = Math.min(MAX_OUTPUT_SIDE, request.optInt(swapped ? "maxHeight" : "maxWidth", MAX_OUTPUT_SIDE));
      int maxHeight = Math.min(MAX_OUTPUT_SIDE, request.optInt(swapped ? "maxWidth" : "maxHeight", MAX_OUTPUT_SIDE));
      if (maxWidth < 1 || maxHeight < 1) throw new IOException("bad thumbnail size");
      double targetScale = Math.min(1, Math.min((double) maxWidth / width, (double) maxHeight / height));
      targetScale = Math.min(targetScale, Math.sqrt((double) MAX_OUTPUT_PIXELS / sourcePixels));
      if (targetScale < 1 && !request.optBoolean("thumbnail")) {
        Log.w("swift_host", "Picture decode sampled to the bitmap memory limit");
      }
      int targetWidth = Math.max(1, (int) (width * targetScale));
      int targetHeight = Math.max(1, (int) (height * targetScale));

      options.inJustDecodeBounds = false;
      options.inPreferredConfig = Bitmap.Config.ARGB_8888;
      options.inPreferredColorSpace = ColorSpace.get(ColorSpace.Named.SRGB);
      int sample = 1;
      // BitmapFactory accepts power-of-two samples. Use one smaller than the desired image only
      // when the next larger sample would exceed the budget for the working bitmap.
      while (targetScale * sample * 2 <= 1 || sampledPixels(width, height, sample) > MAX_WORK_PIXELS) sample *= 2;
      options.inSampleSize = sample;

      Bitmap bitmap = read(options);
      if (bitmap == null) throw new IOException("picture could not be decoded");
      boolean returned = false;
      try {
        double scale = Math.min(1, Math.min((double) targetWidth / bitmap.getWidth(), (double) targetHeight / bitmap.getHeight()));
        int scaledWidth = Math.min(targetWidth, Math.max(1, (int) Math.round(bitmap.getWidth() * scale)));
        int scaledHeight = Math.min(targetHeight, Math.max(1, (int) Math.round(bitmap.getHeight() * scale)));
        if (scaledWidth != bitmap.getWidth() || scaledHeight != bitmap.getHeight()) {
          Bitmap scaled = Bitmap.createScaledBitmap(bitmap, scaledWidth, scaledHeight, true);
          bitmap.recycle();
          bitmap = scaled;
        }
        if (orientation != 1) {
          Bitmap upright = Bitmap.createBitmap(bitmap, 0, 0, bitmap.getWidth(), bitmap.getHeight(), transform(orientation), false);
          if (upright != bitmap) bitmap.recycle();
          bitmap = upright;
        }
        returned = true;
        return bitmap;
      } finally {
        if (!returned) bitmap.recycle();
      }
    }
  }

  private static long sampledPixels(int width, int height, int sample) {
    return ((width + sample - 1L) / sample) * ((height + sample - 1L) / sample);
  }

  private static Matrix transform(int orientation) {
    Matrix matrix = new Matrix();
    switch (orientation) {
      case 2: matrix.setScale(-1, 1); break;
      case 3: matrix.setRotate(180); break;
      case 4: matrix.setScale(1, -1); break;
      case 5: matrix.setRotate(90); matrix.postScale(-1, 1); break;
      case 6: matrix.setRotate(90); break;
      case 7: matrix.setRotate(90); matrix.postScale(1, -1); break;
      case 8: matrix.setRotate(270); break;
    }
    return matrix;
  }

  private static byte[] rgba(Bitmap bitmap) {
    int width = bitmap.getWidth(), height = bitmap.getHeight();
    byte[] data = ByteBuffer.allocate(8 + width * height * 4).putInt(width).putInt(height).array();
    int[] row = new int[width];
    for (int y = 0, index = 8; y < height; y++) {
      bitmap.getPixels(row, 0, width, 0, y, width, 1);
      for (int pixel : row) {
        data[index++] = (byte) (pixel >> 16);
        data[index++] = (byte) (pixel >> 8);
        data[index++] = (byte) pixel;
        data[index++] = (byte) (pixel >> 24);
      }
    }
    return data;
  }

  private static Bitmap fromRGBA(byte[] data, int width, int height) throws IOException {
    if (width < 1 || height < 1 || width > MAX_OUTPUT_SIDE || height > MAX_OUTPUT_SIDE
        || (long) width * height > MAX_OUTPUT_PIXELS || data.length != width * height * 4) {
      throw new IOException("bitmap exceeds the picture memory limit");
    }
    Bitmap bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
    int[] row = new int[width];
    for (int y = 0, index = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        int red = data[index++] & 255, green = data[index++] & 255;
        int blue = data[index++] & 255, alpha = data[index++] & 255;
        row[x] = alpha << 24 | red << 16 | green << 8 | blue;
      }
      bitmap.setPixels(row, 0, width, 0, y, width, 1);
    }
    return bitmap;
  }

  private static byte[] compress(Bitmap bitmap, JSONObject options) throws Exception {
    Bitmap.CompressFormat format;
    switch (options.getString("format")) {
      case "public.jpeg": format = Bitmap.CompressFormat.JPEG; break;
      case "public.png": format = Bitmap.CompressFormat.PNG; break;
      default: throw new IOException("unsupported picture output format");
    }
    ByteArrayOutputStream output = new ByteArrayOutputStream();
    compress(bitmap, format, options.optInt("quality", 100), output);
    return output.toByteArray();
  }

  private static void compress(Bitmap bitmap, Bitmap.CompressFormat format, int quality, OutputStream output) throws IOException {
    if (quality < 0 || quality > 100 || !bitmap.compress(format, quality, output)) {
      throw new IOException("picture could not be encoded");
    }
  }
}
