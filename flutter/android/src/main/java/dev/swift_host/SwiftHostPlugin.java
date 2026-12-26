package dev.swift_host;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Looper;
import android.os.Process;
import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

/**
 * Loads the app's Swift library on the main thread and tells it when the engine has gone. The app names its library in the manifest:
 * {@code <meta-data android:name="dev.swift_host.library" android:value="name" />}.
 */
public final class SwiftHostPlugin implements FlutterPlugin {
  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    if (Looper.myLooper() != Looper.getMainLooper() || Process.myTid() != Process.myPid()) {
      throw new IllegalStateException("The Swift library must be loaded on the process's main thread");
    }
    SystemServices.context = binding.getApplicationContext();
    System.loadLibrary(libraryName(binding.getApplicationContext()));
    TextChannel.register();
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    // Another engine may be attached already: the number says which one has gone.
    TextChannel.engineEnded(binding.getFlutterEngine().getEngineId());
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
