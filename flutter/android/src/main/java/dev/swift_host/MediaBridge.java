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
      if (action.startsWith("ocr.")) return recognize(action, options, data);
      if (action.startsWith("audio.") || action.startsWith("sound.")) return AudioPlayback.call(action, options, data);
      if (action.startsWith("auth.")) return DeviceAuthentication.call(action, options);
      throw new IllegalArgumentException();
    } catch (Exception | OutOfMemoryError error) {
      // Content, paths and OCR results must not reach logcat.
      Log.w("SwiftHost", action + " failed: " + error.getClass().getSimpleName());
      return null;
    }
  }

  // Keep native OCR and language files out of apps that do not request them.
  private static byte[] recognize(String action, JSONObject options, byte[] data) throws Exception {
    try {
      return (byte[]) Class.forName("dev.swift_host.OfflineText")
          .getDeclaredMethod("call", String.class, JSONObject.class, byte[].class)
          .invoke(null, action, options, data);
    } catch (ClassNotFoundException e) {
      Log.w("SwiftHost", "Vision requires swiftHostOCR=true in gradle.properties");
      return null;
    }
  }
}
