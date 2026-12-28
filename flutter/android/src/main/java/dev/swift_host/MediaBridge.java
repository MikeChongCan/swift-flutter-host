package dev.swift_host;

import android.util.Log;
import androidx.annotation.Keep;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

@Keep
final class MediaBridge {
  static native void event(long id, int kind, byte[] data);

  static byte[] call(byte[] header, byte[] data) {
    String action = "media";
    try {
      JSONObject options = new JSONObject(new String(header, StandardCharsets.UTF_8));
      action = options.getString("action");
      if (action.startsWith("camera.")) return Capture.call(action, options);
      if (action.startsWith("image.")) return PictureCodec.call(action, options, data);
      if (action.startsWith("pdf.")) return PdfPages.call(action, options, data);
      throw new IllegalArgumentException();
    } catch (Exception | OutOfMemoryError error) {
      // Content, paths and OCR results must not reach logcat.
      Log.w("SwiftHost", action + " failed: " + error.getClass().getSimpleName());
      return null;
    }
  }
}
