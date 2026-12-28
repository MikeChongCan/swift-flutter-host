package dev.swift_host;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import androidx.annotation.Keep;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.net.InetAddress;
import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Map;

/** Network.framework events. IDs belong to Swift. All mutable state is on the main looper. */
@Keep
final class Networks implements PluginRegistry.RequestPermissionsResultListener {
  private static final Handler main = new Handler(Looper.getMainLooper());
  private static final Networks listener = new Networks();
  private static final int PERMISSION_CODE = 0x5E09;
  private static final int PATH = 1, STARTED = 2, FOUND = 3, LOST = 4, RESOLVED = 5,
      ALLOWED = 6, DENIED = 7, FAILED = 8;
  private static final Map<Long, Runnable> stops = new LinkedHashMap<>();
  private static final Map<Long, Runnable> requests = new LinkedHashMap<>();
  private static ActivityPluginBinding activity;
  private static boolean asking;

  static native boolean verify(byte[] chain);
  private static native void event(long id, int kind, String name, int value);

  static void attach(ActivityPluginBinding binding) {
    activity = binding;
    binding.addRequestPermissionsResultListener(listener);
  }

  static void detach(ActivityPluginBinding binding, boolean changing) {
    binding.removeRequestPermissionsResultListener(listener);
    if (activity == binding) {
      activity = null;
      if (!changing && asking) finishPermission(false);
    }
  }

  // Android 16 testing uses the legacy permission only if the app explicitly opts in.
  private static String localPermission(Context context) {
    if (Build.VERSION.SDK_INT >= 37 && context.getApplicationInfo().targetSdkVersion >= 37) {
      return "android.permission.ACCESS_LOCAL_NETWORK";
    }
    if (Build.VERSION.SDK_INT == 36) {
      try {
        String[] declared = context.getPackageManager().getPackageInfo(context.getPackageName(),
            PackageManager.GET_PERMISSIONS).requestedPermissions;
        String permission = "android.permission.NEARBY_WIFI_DEVICES";
        if (declared != null && Arrays.asList(declared).contains(permission)) return permission;
      } catch (PackageManager.NameNotFoundException e) {
        throw new IllegalStateException(e);
      }
    }
    return null;
  }

  @Override public boolean onRequestPermissionsResult(int code, String[] permissions, int[] grants) {
    if (code != PERMISSION_CODE) return false;
    finishPermission(grants.length == 1 && grants[0] == PackageManager.PERMISSION_GRANTED);
    return true;
  }

  private static void finishPermission(boolean allowed) {
    asking = false;
    Map<Long, Runnable> pending = new LinkedHashMap<>(requests);
    requests.clear();
    pending.forEach((id, run) -> {
      if (allowed) run.run();
      else event(id, DENIED, null, 0);
    });
  }

  // A service name, TXT record or resolved address can identify a nearby device.
  private static void trace(long id, String message) {
    Context context = SystemServices.context;
    if (context != null && (context.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0)
      Log.i("swift_host", "NsdManager #" + id + " " + message);
  }

  private static void watch(long id, String type, String name) {
    main.post(() -> {
      Context context = SystemServices.context;
      try {
        if (type == null) {
          monitor(id, context.getSystemService(ConnectivityManager.class));
          return;
        }
        String permission = localPermission(context);
        if (permission == null || context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
          start(id, type, name);
        } else if (activity == null || activity.getActivity().isFinishing()) {
          event(id, DENIED, null, 0);
        } else {
          trace(id, "waiting for local network permission");
          requests.put(id, () -> start(id, type, name));
          if (asking) return;
          asking = true;
          try {
            activity.getActivity().requestPermissions(new String[] {permission}, PERMISSION_CODE);
          } catch (RuntimeException error) {
            finishPermission(false);
          }
        }
      } catch (RuntimeException error) {
        trace(id, error.getClass().getSimpleName());
        event(id, FAILED, null, 0);
      }
    });
  }

  private static void stop(long id) {
    main.post(() -> {
      requests.remove(id);
      Runnable stop = stops.remove(id);
      if (stop == null) return;
      try { stop.run(); }
      catch (RuntimeException error) { Log.w("swift_host", "Network callback cleanup failed"); }
    });
  }

  private static void monitor(long id, ConnectivityManager manager) {
    ConnectivityManager.NetworkCallback callback = new ConnectivityManager.NetworkCallback() {
      private Network network;
      private boolean initialized;
      @Override public void onAvailable(Network next) {
        if (initialized && next.equals(network)) return;
        initialized = true;
        network = next;
        event(id, PATH, null, 1);
      }
      @Override public void onLost(Network lost) {
        if (initialized && !java.util.Objects.equals(lost, network)) return;
        initialized = true;
        network = null;
        event(id, PATH, null, 0);
      }
    };
    manager.registerDefaultNetworkCallback(callback, main);
    stops.put(id, () -> manager.unregisterNetworkCallback(callback));
    Network network = manager.getActiveNetwork();
    if (network == null) callback.onLost(null);
    else callback.onAvailable(network);
  }

  private static void start(long id, String type, String name) {
    try {
      if (type.isEmpty()) {
        event(id, ALLOWED, null, 0);
        return;
      }
      NsdManager manager = SystemServices.context.getSystemService(NsdManager.class);
      if (name != null) {
        trace(id, "resolve queued");
        Resolution resolution = new Resolution(manager, id, name, type);
        resolutions.addLast(resolution);
        stops.put(id, () -> resolutions.remove(resolution));
        resolveNext();
        return;
      }
      NsdManager.DiscoveryListener browser = new NsdManager.DiscoveryListener() {
        @Override public void onDiscoveryStarted(String type) {
          trace(id, "onDiscoveryStarted");
          event(id, STARTED, null, 0);
        }
        @Override public void onDiscoveryStopped(String type) { trace(id, "onDiscoveryStopped"); }
        @Override public void onStartDiscoveryFailed(String type, int error) {
          trace(id, "onStartDiscoveryFailed error=" + error);
          event(id, FAILED, null, error);
        }
        @Override public void onStopDiscoveryFailed(String type, int error) {
          Log.w("swift_host", "NsdManager #" + id + " onStopDiscoveryFailed error=" + error);
        }
        @Override public void onServiceFound(NsdServiceInfo info) {
          trace(id, "onServiceFound");
          event(id, FOUND, info.getServiceName(), 0);
        }
        @Override public void onServiceLost(NsdServiceInfo info) {
          trace(id, "onServiceLost");
          event(id, LOST, info.getServiceName(), 0);
        }
      };
      trace(id, "discoverServices");
      manager.discoverServices(type, NsdManager.PROTOCOL_DNS_SD, browser);
      stops.put(id, () -> manager.stopServiceDiscovery(browser));
    } catch (SecurityException denied) {
      trace(id, "permission denied");
      event(id, DENIED, null, 0);
    } catch (RuntimeException error) {
      trace(id, error.getClass().getSimpleName());
      event(id, FAILED, null, 0);
    }
  }

  // A connection can target a service without a browser. Older versions allow one resolution at a time.
  private static final ArrayDeque<Resolution> resolutions = new ArrayDeque<>();
  private static Resolution current;

  @SuppressWarnings("deprecation")
  private static void resolveNext() {
    if (current != null || resolutions.isEmpty()) return;
    current = resolutions.removeFirst();
    trace(current.id, "resolveService");
    try { current.manager.resolveService(current.info, current); }
    catch (SecurityException denied) { current.finish(DENIED, null, 0); }
    catch (RuntimeException error) { current.finish(FAILED, null, 0); }
  }

  private static final class Resolution implements NsdManager.ResolveListener {
    final NsdManager manager;
    final long id;
    final NsdServiceInfo info = new NsdServiceInfo();

    Resolution(NsdManager manager, long id, String name, String type) {
      this.manager = manager;
      this.id = id;
      info.setServiceName(name);
      info.setServiceType(type);
    }

    void finish(int kind, String host, int port) {
      trace(id, kind == RESOLVED ? "resolved" : kind == DENIED ? "resolve denied" : "resolve failed error=" + port);
      main.post(() -> {
        if (current != this) return;
        current = null;
        if (stops.remove(id) != null) event(id, kind, host, port);
        resolveNext();
      });
    }

    @Override public void onResolveFailed(NsdServiceInfo ignored, int error) {
      trace(id, "onResolveFailed error=" + error);
      finish(FAILED, null, error);
    }
    @SuppressWarnings("deprecation")
    @Override public void onServiceResolved(NsdServiceInfo resolved) {
      InetAddress address = resolved.getHost();
      trace(id, "onServiceResolved hasAddress=" + (address != null) + " validPort=" + (resolved.getPort() > 0));
      if (address == null) finish(FAILED, null, 0);
      else finish(RESOLVED, address.getHostAddress(), resolved.getPort());
    }
  }
}
