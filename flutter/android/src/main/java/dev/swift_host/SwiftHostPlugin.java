package dev.swift_host;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Looper;
import android.os.Process;
import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.systemchannels.TextInputChannel;
import io.flutter.plugin.common.MethodChannel;

/**
 * Loads the app's Swift library on the main thread and gives it the text input channel. The app names its library in the manifest:
 * {@code <meta-data android:name="dev.swift_host.library" android:value="name" />}.
 */
public final class SwiftHostPlugin implements FlutterPlugin {
  private MethodChannel methods;
  private TextInputChannel textInput;
  private int session;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    if (Looper.myLooper() != Looper.getMainLooper() || Process.myTid() != Process.myPid()) {
      throw new IllegalStateException("The Swift library must be loaded on the process's main thread");
    }
    System.loadLibrary(libraryName(binding.getApplicationContext()));
    TextChannel.register();
    textInput = binding.getFlutterEngine().getTextInputChannel();
    TextChannel.channel = textInput;
    methods = new MethodChannel(binding.getBinaryMessenger(), "swift_host");
    methods.setMethodCallHandler(
        (call, result) -> {
          if (!call.method.equals("attached")) {
            result.notImplemented();
            return;
          }
          session = (Integer) call.arguments;
          result.success(null);
        });
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    methods.setMethodCallHandler(null);
    // Another engine may be attached already.
    if (TextChannel.channel == textInput) TextChannel.channel = null;
    TextChannel.detach(session);
  }

  private static String libraryName(Context context) {
    try {
      ApplicationInfo info = context.getPackageManager().getApplicationInfo(context.getPackageName(), PackageManager.GET_META_DATA);
      String name = info.metaData == null ? null : info.metaData.getString("dev.swift_host.library");
      if (name == null) throw new IllegalStateException("The manifest has no meta-data dev.swift_host.library");
      return name;
    } catch (PackageManager.NameNotFoundException error) {
      throw new IllegalStateException(error);
    }
  }
}
