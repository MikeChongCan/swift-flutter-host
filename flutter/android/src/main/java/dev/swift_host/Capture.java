package dev.swift_host;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.ImageFormat;
import android.graphics.SurfaceTexture;
import android.hardware.camera2.*;
import android.hardware.camera2.params.StreamConfigurationMap;
import android.media.Image;
import android.media.ImageReader;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import android.util.Size;
import android.view.OrientationEventListener;
import android.view.Surface;
import androidx.lifecycle.Lifecycle;
import androidx.lifecycle.LifecycleEventObserver;
import androidx.lifecycle.LifecycleOwner;
import com.google.zxing.*;
import com.google.zxing.common.HybridBinarizer;
import com.google.zxing.qrcode.QRCodeReader;
import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;
import io.flutter.view.TextureRegistry;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONObject;

/** Rear camera. Device and surface state is confined to the activity thread. */
final class Capture implements LifecycleEventObserver, PluginRegistry.RequestPermissionsResultListener {
  private static final int REQUEST = 0x5193;
  private static final String CAMERA = Manifest.permission.CAMERA;
  private static final Handler main = new Handler(Looper.getMainLooper());
  private static Capture current;
  private final Map<Long, Stream> streams = new HashMap<>();
  private final ExecutorService decoder = Executors.newSingleThreadExecutor();
  private final CameraManager manager;
  private final TextureRegistry registry;
  private final MethodChannel channel;
  private Activity activity;
  private boolean resumed, asking;
  private String rear;
  private CameraCharacteristics info;

  Capture(FlutterPluginBinding binding) {
    manager = binding.getApplicationContext().getSystemService(CameraManager.class);
    registry = binding.getTextureRegistry();
    channel = new MethodChannel(binding.getBinaryMessenger(), "dev.swift_host/capture");
    channel.setMethodCallHandler((call, result) -> {
      if (!call.method.equals("geometry")) { result.notImplemented(); return; }
      long texture = ((Number) call.arguments).longValue();
      Stream s = null;
      for (Stream stream : streams.values()) if (stream.texture.id() == texture) s = stream;
      result.success(s == null ? null : Arrays.asList(s.size.getWidth(), s.size.getHeight(), s.angle() / 90));
    });
  }

  void attach(ActivityPluginBinding binding) {
    current = this;
    activity = binding.getActivity();
    binding.addRequestPermissionsResultListener(this);
    ((LifecycleOwner) activity).getLifecycle().addObserver(this);
  }

  @Override public void onStateChanged(LifecycleOwner owner, Lifecycle.Event event) {
    if (event == Lifecycle.Event.ON_RESUME) {
      resumed = true;
      for (Stream s : streams.values()) if (s.wanted) s.open();
    } else if (event == Lifecycle.Event.ON_PAUSE) {
      pause();
    }
  }

  private void pause() {
    resumed = false;
    for (Stream s : streams.values()) s.close();
  }

  void detach(ActivityPluginBinding binding) {
    ((LifecycleOwner) activity).getLifecycle().removeObserver(this);
    binding.removeRequestPermissionsResultListener(this);
    pause();
    activity = null;
  }

  void cancelPermission() {
    if (asking) permission(false);
  }

  void endSession() {
    cancelPermission();
    for (Stream s : streams.values()) s.release();
    streams.clear();
    if (current == this) current = null;
  }

  void dispose() {
    endSession();
    decoder.shutdownNow();
    channel.setMethodCallHandler(null);
  }

  private boolean allowed() { return activity.checkSelfPermission(CAMERA) == PackageManager.PERMISSION_GRANTED; }

  private void permission(boolean granted) {
    asking = false;
    MediaBridge.event(-1, granted ? 1 : 0, null);
  }

  @Override public boolean onRequestPermissionsResult(int code, String[] names, int[] grants) {
    if (code != REQUEST || !asking) return false;
    boolean granted = allowed();
    // Dismissing the prompt can return a denied grant without an explicit choice.
    if (grants.length > 0 && (granted || activity.shouldShowRequestPermissionRationale(CAMERA))) {
      activity.getPreferences(Context.MODE_PRIVATE).edit().putBoolean(CAMERA, !granted).apply();
    }
    permission(granted);
    return true;
  }

  private static byte[] value(long n) { return Long.toString(n).getBytes(StandardCharsets.US_ASCII); }

  static byte[] call(String action, JSONObject args) throws Exception {
    if (Looper.myLooper() != Looper.getMainLooper() || current == null) throw new IllegalStateException();
    return current.perform(action, args);
  }

  private byte[] perform(String action, JSONObject args) throws Exception {
    long id = args.getLong("id");
    Stream s = streams.get(id);
    switch (action) {
      case "camera.status":
        if (!findRear()) return value(3);
        if (allowed()) return value(1);
        if (!CameraOutput.declaresCamera(activity)) return value(3);
        // A first denial is already a decision, even when Android permits another request.
        boolean denied = activity.getPreferences(Context.MODE_PRIVATE).getBoolean(CAMERA, false)
            || activity.shouldShowRequestPermissionRationale(CAMERA);
        return value(denied ? 2 : 0);
      case "camera.request":
        if (!findRear()) permission(false);
        else if (allowed()) permission(true);
        else if (!CameraOutput.declaresCamera(activity)) {
          Log.w("swift_host", "AVCaptureDevice: the app manifest has no CAMERA permission");
          permission(false);
        } else if (!asking) {
          asking = true;
          try {
            activity.requestPermissions(new String[]{CAMERA}, REQUEST);
          } catch (RuntimeException error) {
            Log.w("swift_host", "AVCaptureDevice: could not ask for camera access");
            permission(false);
          }
        }
        return value(1);
      case "camera.available": return value(findRear() ? 1 : 0);
      case "camera.flash": return value(findRear() && Boolean.TRUE.equals(info.get(CameraCharacteristics.FLASH_INFO_AVAILABLE)) ? 1 : 0);
      case "camera.autoFlash":
        return value(findRear() && supports(CameraCharacteristics.CONTROL_AE_AVAILABLE_MODES, CaptureRequest.CONTROL_AE_MODE_ON_AUTO_FLASH) ? 1 : 0);
      case "camera.create":
        if (!findRear()) throw new IllegalStateException();
        Stream created = new Stream(id);
        streams.put(created.id, created);
        return value(created.texture.id());
      case "camera.release": streams.remove(id); s.release(); break;
      case "camera.start":
        s.qr = args.getBoolean("qr");
        s.wanted = true;
        if (resumed) s.open();
        break;
      case "camera.stop": s.wanted = false; s.close(); break;
      case "camera.angle": return value(s.orientation < 0 ? s.angle() : (s.sensor + s.orientation) % 360);
      case "camera.torch": return value(s.torch ? 1 : 0);
      case "camera.light": s.repeat(args.getBoolean("on")); break;
      case "camera.take": s.take(args.getInt("angle"), args.getBoolean("flash")); break;
      default: throw new IllegalArgumentException();
    }
    return value(1);
  }

  private boolean findRear() throws CameraAccessException {
    if (info != null) return true;
    for (String name : manager.getCameraIdList()) {
      CameraCharacteristics c = manager.getCameraCharacteristics(name);
      if (Objects.equals(c.get(CameraCharacteristics.LENS_FACING), CameraCharacteristics.LENS_FACING_BACK)) {
        rear = name;
        info = c;
        return true;
      }
    }
    Log.w("SwiftHost", "No rear camera");
    return false;
  }

  private boolean supports(CameraCharacteristics.Key<int[]> key, int mode) {
    int[] modes = info.get(key);
    if (modes != null) for (int v : modes) if (v == mode) return true;
    return false;
  }

  private static Size choose(Size[] sizes, int max, double aspect) {
    return Arrays.stream(sizes).filter(s -> (long)s.getWidth() * s.getHeight() <= max)
        .min(Comparator.comparingDouble(s -> Math.abs((double)s.getWidth() / s.getHeight() - aspect) * 5
            - (double)s.getWidth() * s.getHeight() / max)).orElseThrow(IllegalStateException::new);
  }

  private final class Stream {
    final StreamConfigurationMap map = info.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP);
    final Size size = choose(map.getOutputSizes(SurfaceTexture.class), 1280 * 960, 4.0 / 3);
    final int sensor = info.get(CameraCharacteristics.SENSOR_ORIENTATION);
    final TextureRegistry.SurfaceTextureEntry texture = registry.createSurfaceTexture();
    final long id;
    final Surface preview;
    final OrientationEventListener listener;
    int orientation = -1, generation;
    boolean wanted, qr, opening, torch, taking, decoding;
    long nextFrame;
    CameraDevice camera;
    CameraCaptureSession session;
    ImageReader reader;

    Stream(long id) {
      this.id = id;
      texture.surfaceTexture().setDefaultBufferSize(size.getWidth(), size.getHeight());
      preview = new Surface(texture.surfaceTexture());
      listener = new OrientationEventListener(activity.getApplicationContext()) {
        @Override public void onOrientationChanged(int degrees) {
          if (degrees != ORIENTATION_UNKNOWN) orientation = ((degrees + 45) / 90 * 90) % 360;
        }
      };
    }

    int angle() {
      int rotation = activity == null ? 0 : activity.getWindowManager().getDefaultDisplay().getRotation();
      return (sensor + 360 - rotation * 90) % 360;
    }

    void release() { close(); preview.release(); texture.release(); }

    void close() {
      generation++;
      opening = torch = taking = false;
      main.removeCallbacks(timeout);
      listener.disable();
      if (session != null) session.close();
      if (camera != null) camera.close();
      if (reader != null) reader.close();
      session = null;
      camera = null;
      reader = null;
      MediaBridge.event(id, 0, null);
    }

    void fail() {
      Log.w("SwiftHost", "Camera disconnected or configuration failed");
      close();
    }

    void open() {
      if (opening || camera != null) return;
      opening = true;
      int version = ++generation;
      try {
        if (!allowed()) { fail(); return; }
        manager.openCamera(rear, new CameraDevice.StateCallback() {
          @Override public void onOpened(CameraDevice device) {
            if (generation != version) { device.close(); return; }
            camera = device;
            opening = false;
            configure(version);
          }
          @Override public void onDisconnected(CameraDevice device) {
            device.close();
            if (generation == version) fail();
          }
          @Override public void onError(CameraDevice device, int error) { onDisconnected(device); }
        }, main);
      } catch (CameraAccessException | RuntimeException e) { fail(); }
    }

    void configure(int version) {
      try {
        int format = qr ? ImageFormat.YUV_420_888 : ImageFormat.JPEG;
        Size output = choose(map.getOutputSizes(format), qr ? 1280 * 960 : 13 * 1024 * 1024,
            (double)size.getWidth() / size.getHeight());
        reader = ImageReader.newInstance(output.getWidth(), output.getHeight(), format, 2);
        reader.setOnImageAvailableListener(source -> {
          if (version != generation) return;
          try (Image frame = source.acquireLatestImage()) {
            if (frame == null) return;
            if (qr) scan(frame, version);
            else if (taking) {
              ByteBuffer bytes = frame.getPlanes()[0].getBuffer();
              byte[] jpeg = new byte[bytes.remaining()];
              bytes.get(jpeg);
              finish(jpeg);
            }
          } catch (RuntimeException | OutOfMemoryError e) { fail(); }
        }, main);
        camera.createCaptureSession(Arrays.asList(preview, reader.getSurface()), new CameraCaptureSession.StateCallback() {
          @Override public void onConfigured(CameraCaptureSession configured) {
            if (version != generation) { configured.close(); return; }
            session = configured;
            try {
              repeat(false);
              if (!qr) listener.enable();
              MediaBridge.event(id, 1, null);
            } catch (CameraAccessException | RuntimeException e) { fail(); }
          }
          @Override public void onConfigureFailed(CameraCaptureSession failed) { if (version == generation) fail(); }
        }, main);
      } catch (CameraAccessException | RuntimeException e) { fail(); }
    }

    CaptureRequest.Builder request(int template, boolean light) throws CameraAccessException {
      CaptureRequest.Builder b = camera.createCaptureRequest(template);
      int focus = CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE;
      if (supports(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES, focus)) b.set(CaptureRequest.CONTROL_AF_MODE, focus);
      if (light) b.set(CaptureRequest.FLASH_MODE, CaptureRequest.FLASH_MODE_TORCH);
      return b;
    }

    void repeat(boolean light) throws CameraAccessException {
      CaptureRequest.Builder b = request(CameraDevice.TEMPLATE_PREVIEW, light);
      b.addTarget(preview);
      if (qr) b.addTarget(reader.getSurface());
      session.setRepeatingRequest(b.build(), null, main);
      torch = light;
    }

    final Runnable timeout = () -> { if (taking) { fail(); if (resumed && wanted) open(); } };

    void take(int angle, boolean auto) throws CameraAccessException {
      if (taking || qr || session == null) throw new IllegalStateException();
      CaptureRequest.Builder b = request(CameraDevice.TEMPLATE_STILL_CAPTURE, torch);
      b.addTarget(reader.getSurface());
      b.set(CaptureRequest.JPEG_ORIENTATION, angle);
      if (auto && !torch) b.set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON_AUTO_FLASH);
      int version = generation;
      session.capture(b.build(), new CameraCaptureSession.CaptureCallback() {
        @Override public void onCaptureFailed(CameraCaptureSession session, CaptureRequest request, CaptureFailure failure) {
          if (version == generation) finish(null);
        }
      }, main);
      taking = true;
      main.postDelayed(timeout, 10000);
    }

    void finish(byte[] jpeg) {
      if (!taking) return;
      taking = false;
      main.removeCallbacks(timeout);
      MediaBridge.event(id, 2, jpeg);
    }

    void scan(Image frame, int version) {
      long now = SystemClock.elapsedRealtime();
      if (decoding || now < nextFrame) return;
      int w = frame.getWidth(), h = frame.getHeight();
      Image.Plane plane = frame.getPlanes()[0]; // YUV_420_888 guarantees pixel stride 1 for Y.
      ByteBuffer bytes = plane.getBuffer();
      byte[] y = new byte[w * h];
      int offset = bytes.position();
      for (int row = 0; row < h; row++) {
        bytes.position(offset + row * plane.getRowStride());
        bytes.get(y, row * w, w);
      }
      nextFrame = now + 180;
      decoding = true;
      decoder.execute(() -> {
        try {
          LuminanceSource source = new PlanarYUVLuminanceSource(y, w, h, 0, 0, w, h, false);
          Result code = new QRCodeReader().decode(new BinaryBitmap(new HybridBinarizer(source)));
          main.post(() -> {
            if (version == generation) {
              nextFrame = SystemClock.elapsedRealtime() + 1500;
              MediaBridge.event(id, 3, code.getText().getBytes(StandardCharsets.UTF_8));
            }
          });
        } catch (ReaderException ignored) {
          // A frame without a readable code is expected.
        } finally { main.post(() -> decoding = false); }
      });
    }
  }
}
