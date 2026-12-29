package dev.swift_host;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import androidx.annotation.Keep;
import androidx.lifecycle.Lifecycle;
import androidx.lifecycle.LifecycleEventObserver;
import androidx.lifecycle.LifecycleOwner;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.net.InetAddress;
import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;

/** Network.framework events. IDs belong to Swift. All mutable state is on the main looper. */
@Keep
final class Networks implements PluginRegistry.RequestPermissionsResultListener, LifecycleEventObserver {
  private static final Handler main = new Handler(Looper.getMainLooper());
  // JNI requests may be posted by a worker just as its engine is replaced.
  private static volatile Networks session;
  private static final int PERMISSION_CODE = 0x5E09;
  private static final int PATH = 1, STARTED = 2, FOUND = 3, LOST = 4, RESOLVED = 5,
      ALLOWED = 6, DENIED = 7, FAILED = 8;
  private final Map<Long, Runnable> stops = new LinkedHashMap<>();
  private final Map<Long, Runnable> requests = new LinkedHashMap<>();
  private boolean asking;
  private final Set<Long> multicast = new HashSet<>();
  private WifiManager.MulticastLock lock;
  private boolean started;

  static native boolean verify(byte[] chain);
  private static native void event(long id, int kind, String name, int value);

  // A library can start a monitor while Flutter is still opening its first
  // view. A second engine must not take over an existing session on attach.
  static Networks prepare() {
    if (session != null) return null;
    session = new Networks();
    return session;
  }

  static void begin(Networks startup) {
    // Another engine may already have replaced this startup session.
    if (startup == null || startup != session) select(new Networks());
  }

  static void select(Networks next) {
    Networks old = session;
    if (old == next) return;
    session = next;
    if (old == null) return;
    old.visible(false);
    old.finishPermission(false);
    for (long id : new HashSet<>(old.stops.keySet())) {
      old.cancel(id);
      event(id, FAILED, null, 0);
    }
    old.current = null;
  }

  void endStartup() {
    if (session == this) select(null);
  }

  static void attach(ActivityPluginBinding binding) {
    binding.addRequestPermissionsResultListener(session);
    ((LifecycleOwner) binding.getActivity()).getLifecycle().addObserver(session);
  }

  static void detach(ActivityPluginBinding binding) {
    ((LifecycleOwner) binding.getActivity()).getLifecycle().removeObserver(session);
    binding.removeRequestPermissionsResultListener(session);
    session.visible(false);
  }

  static void cancelPermission() {
    if (session != null && session.asking) session.finishPermission(false);
  }

  @Override public void onStateChanged(LifecycleOwner owner, Lifecycle.Event event) {
    if (event == Lifecycle.Event.ON_START) visible(true);
    if (event == Lifecycle.Event.ON_STOP || event == Lifecycle.Event.ON_DESTROY) visible(false);
  }

  // Keep the NSD listeners across activity stops and rotation. Restarting them
  // would discard late answers and give the same Swift browser two starts.
  private void visible(boolean value) {
    started = value;
    updateLock();
  }

  private void updateLock() {
    boolean needed = started && !multicast.isEmpty();
    if (needed == (lock != null)) return;
    try {
      if (needed) {
        WifiManager wifi = SystemServices.context.getSystemService(WifiManager.class);
        if (wifi == null) {
          Log.w("swift_host", "Wi-Fi unavailable for Bonjour multicast");
          return;
        }
        WifiManager.MulticastLock next = wifi.createMulticastLock("swift_host:Bonjour");
        next.setReferenceCounted(false);
        next.acquire();
        lock = next;
      } else {
        lock.release();
        lock = null;
      }
    } catch (RuntimeException error) {
      // NSD can still work over Ethernet or with the system's multicast lock.
      Log.w("swift_host", "Cannot " + (needed ? "acquire" : "release")
          + " Bonjour multicast lock: " + error.getClass().getSimpleName());
      if (lock != null && !lock.isHeld()) lock = null;
    }
  }

  private boolean finish(long id) {
    boolean active = stops.remove(id) != null;
    if (multicast.remove(id)) updateLock();
    return active;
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

  private void finishPermission(boolean allowed) {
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
    Networks owner = session;
    main.post(() -> {
      if (owner == null || owner != session) {
        event(id, FAILED, null, 0);
        return;
      }
      owner.watchOnMain(id, type, name);
    });
  }

  private void watchOnMain(long id, String type, String name) {
    Context context = SystemServices.context;
    try {
      if (type == null) {
        monitor(id, context.getSystemService(ConnectivityManager.class));
        return;
      }
      ActivityPluginBinding activity = SwiftHostPlugin.activeActivity();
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
      cancel(id);
      trace(id, error.getClass().getSimpleName());
      event(id, FAILED, null, 0);
    }
  }

  private static void stop(long id) {
    Networks owner = session;
    if (owner != null) main.post(() -> owner.cancel(id));
  }

  private void cancel(long id) {
    requests.remove(id);
    Runnable stop = stops.get(id);
    if (!finish(id)) return;
    try { stop.run(); }
    catch (RuntimeException error) { Log.w("swift_host", "Network callback cleanup failed"); }
  }

  private void monitor(long id, ConnectivityManager manager) {
    ConnectivityManager.NetworkCallback callback = new ConnectivityManager.NetworkCallback() {
      private Network network;
      private boolean initialized;
      @Override public void onAvailable(Network next) {
        if (!stops.containsKey(id) || (initialized && next.equals(network))) return;
        initialized = true;
        network = next;
        event(id, PATH, null, 1);
      }
      @Override public void onLost(Network lost) {
        if (!stops.containsKey(id) || (initialized && !java.util.Objects.equals(lost, network))) return;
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

  private void start(long id, String type, String name) {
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
      multicast.add(id);
      updateLock();
      NsdManager.DiscoveryListener browser = new NsdManager.DiscoveryListener() {
        private void report(int kind, String name, int value) {
          main.post(() -> {
            if (kind == FAILED ? finish(id) : multicast.contains(id)) event(id, kind, name, value);
          });
        }
        @Override public void onDiscoveryStarted(String type) {
          trace(id, "onDiscoveryStarted");
          report(STARTED, null, 0);
        }
        @Override public void onDiscoveryStopped(String type) {
          trace(id, "onDiscoveryStopped");
          report(FAILED, null, 0); // Ignored after an explicit stop.
        }
        @Override public void onStartDiscoveryFailed(String type, int error) {
          trace(id, "onStartDiscoveryFailed error=" + error);
          report(FAILED, null, error);
        }
        @Override public void onStopDiscoveryFailed(String type, int error) {
          Log.w("swift_host", "NsdManager #" + id + " onStopDiscoveryFailed error=" + error);
          report(FAILED, null, error);
        }
        @Override public void onServiceFound(NsdServiceInfo info) {
          trace(id, "onServiceFound");
          report(FOUND, info.getServiceName(), 0);
        }
        @Override public void onServiceLost(NsdServiceInfo info) {
          trace(id, "onServiceLost");
          report(LOST, info.getServiceName(), 0);
        }
      };
      trace(id, "discoverServices");
      manager.discoverServices(type, NsdManager.PROTOCOL_DNS_SD, browser);
      stops.put(id, () -> manager.stopServiceDiscovery(browser));
    } catch (SecurityException denied) {
      finish(id);
      trace(id, "permission denied");
      event(id, DENIED, null, 0);
    } catch (RuntimeException error) {
      finish(id);
      trace(id, error.getClass().getSimpleName());
      event(id, FAILED, null, 0);
    }
  }

  // A connection can target a service without a browser. Older versions allow one resolution at a time.
  private final ArrayDeque<Resolution> resolutions = new ArrayDeque<>();
  private Resolution current;

  @SuppressWarnings("deprecation")
  private void resolveNext() {
    if (current != null || resolutions.isEmpty()) return;
    current = resolutions.removeFirst();
    multicast.add(current.id);
    updateLock();
    trace(current.id, "resolveService");
    try { current.manager.resolveService(current.info, current); }
    catch (SecurityException denied) { current.finish(DENIED, null, 0); }
    catch (RuntimeException error) { current.finish(FAILED, null, 0); }
  }

  private final class Resolution implements NsdManager.ResolveListener {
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
        if (Networks.this.finish(id)) event(id, kind, host, port);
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
