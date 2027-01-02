package dev.swift_host;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.LocaleList;
import android.os.Looper;
import android.os.Process;
import android.system.ErrnoException;
import android.system.Os;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.android.FlutterView;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.embedding.engine.renderer.FlutterRenderer;
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener;

/**
 * Loads the app's Swift library on the main thread and tells it when the engine has gone. The app names its library in the manifest:
 * {@code <meta-data android:name="dev.swift_host.library" android:value="name" />}.
 */
public final class SwiftHostPlugin implements FlutterPlugin, ActivityAware {
  /** This activity starts a distinct Swift scene on each visit to a cached engine. */
  public interface ScreenHost {}

  // Engine attachment is restricted to the process main thread below.
  private static boolean libraryReady;
  // A plugin can attach before its Dart isolate runs, or outlive its graph.
  // Only Swift's selected engine owns the activity listeners and camera.
  private static SwiftHostPlugin selected;
  @Nullable static java.util.function.LongConsumer taskSelection;
  private long engineId;
  private Capture capture;
  private Transfers transfers;
  private SystemGestureExclusions systemGestures;
  private Keyboard keyboard;
  private SceneState sceneState = new SceneState();

  @Nullable static SceneState activeScene() {
    return selected == null ? null : selected.sceneState;
  }

  @Nullable private Networks startupNetworks;

  @Nullable static ActivityPluginBinding activeActivity() {
    return selected == null ? null : selected.activity;
  }

  @Nullable static Keyboard keyboard(long engine) {
    return selected != null && selected.engineId == engine ? selected.keyboard : null;
  }

  static void select(@Nullable SwiftHostPlugin next) {
    if (selected != null) {
      selected.disconnect();
      endRequests();
      AudioPlayback.endSession();
      selected.capture.endSession();
      selected.transfers.endSession();
      selected.sceneState.endSession();
      Shortcuts.listen(0);
    }
    if (next == null) {
      Networks.select(null);
    } else {
      Networks.begin(next.startupNetworks);
      next.startupNetworks = null;
    }
    selected = next;
    if (taskSelection != null) taskSelection.accept(next == null ? -1 : next.engineId);
    if (next != null && next.activity != null) next.connect(next.activity);
  }

  @Nullable private ActivityPluginBinding activity;
  @Nullable private FlutterUiDisplayListener startupDisplay;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    if (Looper.myLooper() != Looper.getMainLooper() || Process.myTid() != Process.myPid()) {
      throw new IllegalStateException("The Swift library must be loaded on the process's main thread");
    }
    StartupTrace.mark("engine_attach_begin");
    engineId = binding.getFlutterEngine().getEngineId();
    SystemServices.context = binding.getApplicationContext();
    // Both process setup and native registration write process-wide environment values.
    // Leave a failed initialization retryable, but never rewrite them on reattach.
    if (!libraryReady) setProcessEnvironment(binding.getApplicationContext());
    StartupTrace.mark("time_zone_begin");
    SystemTimeZone.prepare(binding.getApplicationContext());
    StartupTrace.mark("time_zone_end");
    if (!libraryReady) {
      StartupTrace.enableNative();
      SwiftLibraryLoader.load(binding.getApplicationContext(), libraryName(binding.getApplicationContext()));
      for (String bridge : new String[] {"dev.swift_host.BackgroundTransfers", "dev.swift_host.BackgroundTasks"}) {
        try {
          Class.forName(bridge).getDeclaredMethod("attach", Context.class).invoke(null, binding.getApplicationContext());
        } catch (ClassNotFoundException disabled) {
          // Omitted by the host. Swift reports unsupportedURL or BGTaskScheduler.Error.unavailable.
        } catch (ReflectiveOperationException error) {
          throw new IllegalStateException("Cannot attach " + bridge, error);
        }
      }
      libraryReady = true;
    }
    startupNetworks = Networks.prepare();
    SystemTimeZone.watch(binding.getApplicationContext());
    // Android has forgotten the alarms if the user has stopped the app in the settings.
    capture = new Capture(binding);
    transfers = new Transfers(binding);
    systemGestures = new SystemGestureExclusions(binding);
    keyboard = new Keyboard(binding.getFlutterEngine());
    Notifications.refresh(binding.getApplicationContext());
    if (StartupTrace.enabled) traceFirstPicture(binding.getFlutterEngine().getRenderer());
    StartupTrace.mark("engine_attach_end");
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    if (startupDisplay != null) {
      binding.getFlutterEngine().getRenderer().removeIsDisplayingFlutterUiListener(startupDisplay);
      startupDisplay = null;
    }
    // Another engine may be attached already: the number says which one has gone.
    if (selected == this) select(null);
    if (startupNetworks != null) startupNetworks.endStartup();
    capture.dispose();
    transfers.dispose();
    systemGestures.dispose();
    TextChannel.engineEnded(binding.getFlutterEngine().getEngineId());
  }

  @Override
  public void onAttachedToActivity(@NonNull ActivityPluginBinding binding) {
    StartupTrace.mark("activity_attach");
    activity = binding;
    sceneState.observe(binding);
    // FlutterActivity attaches plugins before installing its content view.
    // Let Flutter draw focus on individual controls, not the Android surface.
    binding.getActivity().getWindow().getDecorView().post(() -> {
      if (activity != binding) return;
      FlutterView view = binding.getActivity().findViewById(FlutterActivity.FLUTTER_VIEW_ID);
      if (view != null) view.setDefaultFocusHighlightEnabled(false);
    });
    if (selected == this) connect(binding);
  }

  private void connect(ActivityPluginBinding binding) {
    keyboard.attach(binding.getActivity().getWindow().getDecorView());
    MediaPicker.attach(binding);
    Activities.attach(binding);
    Networks.attach(binding);
    Notifications.attach(binding);
    capture.attach(binding);
    transfers.attach(binding);
    sceneState.connect(transfers);
    systemGestures.attach(binding.getActivity());
    SystemTimeZone.attach(binding);
  }

  @Override
  public void onDetachedFromActivity() {
    detachFromActivity(false);
  }

  private void detachFromActivity(boolean comesBack) {
    if (selected == this) {
      disconnect();
      if (!comesBack) {
        endRequests();
        capture.cancelPermission();
      }
    }
    if (activity != null) {
      activity.removeOnSaveStateListener(sceneState);
      activity.removeOnNewIntentListener(sceneState);
      // A finished screen hands its engine back for a new visit, whose own
      // bundle must win. Other hosts keep the scene for the engine's lifetime.
      if (!comesBack && activity.getActivity() instanceof ScreenHost && activity.getActivity().isFinishing()) {
        sceneState = new SceneState();
      }
    }
    activity = null;
  }

  // A configuration change moves the requests to the same engine's new
  // activity. Replacement can also happen while there is no activity.
  private static void endRequests() {
    selected.keyboard.clear();
    DeviceAuthentication.endSession();
    MediaPicker.endWithoutChoice();
    Activities.cancelPending();
    Networks.cancelPermission();
    Notifications.cancelPermission();
  }

  private void disconnect() {
    if (activity != null) {
      keyboard.detach();
      DeviceAuthentication.detach(activity);
      MediaPicker.detach(activity);
      Activities.detach(activity);
      Networks.detach(activity);
      Notifications.detach(activity);
      capture.detach(activity);
      sceneState.disconnect();
      transfers.detach(activity);
      systemGestures.detach();
      SystemTimeZone.detach(activity);
    }
  }

  @Override
  public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding binding) {
    onAttachedToActivity(binding);
  }

  @Override
  public void onDetachedFromActivityForConfigChanges() {
    detachFromActivity(true);
  }

  private void traceFirstPicture(FlutterRenderer renderer) {
    startupDisplay = new FlutterUiDisplayListener() {
      @Override
      public void onFlutterUiDisplayed() {
        StartupTrace.mark("flutter_first_picture");
        renderer.removeIsDisplayingFlutterUiListener(this);
        startupDisplay = null;
      }

      @Override
      public void onFlutterUiNoLongerDisplayed() {}
    };
    renderer.addIsDisplayingFlutterUiListener(startupDisplay);
  }

  /** Set the app's private directories and locale before Swift starts. */
  private static void setProcessEnvironment(Context context) {
    try {
      java.io.File resources = PackageResources.install(context.getNoBackupFilesDir(),
          context.getAssets().list(PackageResources.DIRECTORY), context.getAssets()::open);
      if (resources != null) Os.setenv("SWIFT_HOST_PACKAGE_RESOURCES", resources.getAbsolutePath(), true);
      String home = context.getFilesDir().getAbsolutePath();
      Os.setenv("SWIFT_HOST_APPLICATION_ID", context.getPackageName(), true);
      Os.setenv("SWIFT_HOST_NO_BACKUP", context.getNoBackupFilesDir().getAbsolutePath(), true);
      Os.setenv("HOME", home, true);
      Os.setenv("XDG_DATA_HOME", home + "/.local/share", true);
      Os.setenv("TMPDIR", context.getCacheDir().getAbsolutePath(), false);
      LocaleList locales = context.getResources().getConfiguration().getLocales();
      if (!locales.isEmpty()) Os.setenv("SWIFT_HOST_LOCALE", locales.get(0).toLanguageTag(), true);
    } catch (ErrnoException | java.io.IOException error) {
      throw new IllegalStateException(error);
    }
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
