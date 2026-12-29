#!/bin/bash
# Run the plugin's actual callbacks with a deterministic main looper and JVM
# substitutes for Android services. Replace only the native event sink.
set -euo pipefail
cd "$(dirname "$0")/../.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
{
  cat <<'JAVA'
import java.net.InetAddress;
import java.util.*;

class NetworkTest {
  static int checks, acquired, released, discoveries, stops;
  static final List<String> events = new ArrayList<>();
  static void check(boolean value) {
    if (!value) throw new AssertionError("check " + (checks + 1) + ", events " + events);
    checks++;
  }
  static class Handler {
    static final Queue<Runnable> pending = new ArrayDeque<>();
    Handler(Looper main) {}
    void post(Runnable task) { pending.add(task); }
  }
  static void drain() { while (!Handler.pending.isEmpty()) Handler.pending.remove().run(); }
  static class Looper { static Looper getMainLooper() { return null; } }
  static class Log { static void i(String tag, String message) {} static void w(String tag, String message) {} }
  static class Build { static class VERSION { static int SDK_INT = 31; } }
  static class ApplicationInfo { static final int FLAG_DEBUGGABLE = 2; int flags, targetSdkVersion; }
  static class PackageManager {
    static final int GET_PERMISSIONS = 1, PERMISSION_GRANTED = 0;
    static class NameNotFoundException extends Exception {}
    String[] requestedPermissions;
    PackageManager getPackageInfo(String name, int flags) throws NameNotFoundException { return this; }
  }
  static class Context {
    ApplicationInfo getApplicationInfo() { return new ApplicationInfo(); }
    PackageManager getPackageManager() { return new PackageManager(); }
    String getPackageName() { return "test"; }
    int checkSelfPermission(String permission) { return -1; }
    <T> T getSystemService(Class<T> type) {
      return type.cast(type == WifiManager.class ? wifi : nsd);
    }
  }
  static class SystemServices { static Context context = new Context(); }
  static class Network {}
  static class ConnectivityManager {
    static class NetworkCallback {
      public void onAvailable(Network network) {}
      public void onLost(Network network) {}
    }
    void registerDefaultNetworkCallback(NetworkCallback callback, Handler handler) {}
    void unregisterNetworkCallback(NetworkCallback callback) {}
    Network getActiveNetwork() { return null; }
  }
  interface PluginRegistry {
    interface RequestPermissionsResultListener {
      boolean onRequestPermissionsResult(int code, String[] permissions, int[] grants);
    }
  }
  interface LifecycleEventObserver { void onStateChanged(LifecycleOwner owner, Lifecycle.Event event); }
  static class Lifecycle {
    enum Event { ON_START, ON_PAUSE, ON_STOP, ON_DESTROY }
    LifecycleEventObserver observer;
    void addObserver(LifecycleEventObserver next) { observer = next; }
    void removeObserver(LifecycleEventObserver old) { check(observer == old); observer = null; }
    void send(Event event) { observer.onStateChanged(null, event); }
  }
  static class LifecycleOwner {
    Lifecycle lifecycle = new Lifecycle();
    Lifecycle getLifecycle() { return lifecycle; }
    boolean isFinishing() { return false; }
    void requestPermissions(String[] permissions, int code) {}
  }
  static class ActivityPluginBinding {
    LifecycleOwner activity = new LifecycleOwner();
    LifecycleOwner getActivity() { return activity; }
    void addRequestPermissionsResultListener(Networks listener) {}
    void removeRequestPermissionsResultListener(Networks listener) {}
  }
  static class SwiftHostPlugin { static ActivityPluginBinding activeActivity() { return binding; } }
  static final ActivityPluginBinding binding = new ActivityPluginBinding();
  static final WifiManager wifi = new WifiManager();
  static class WifiManager {
    boolean denied;
    MulticastLock createMulticastLock(String tag) { return new MulticastLock(); }
    static class MulticastLock {
      boolean held;
      void setReferenceCounted(boolean value) { check(!value); }
      void acquire() {
        if (wifi.denied) throw new SecurityException();
        check(acquired == released);
        held = true;
        acquired++;
      }
      boolean isHeld() { return held; }
      void release() { check(held); held = false; released++; }
    }
  }
  static class NsdServiceInfo {
    String name;
    void setServiceName(String value) { name = value; }
    void setServiceType(String value) {}
    String getServiceName() { return name; }
    InetAddress getHost() { return InetAddress.getLoopbackAddress(); }
    int getPort() { return 1234; }
  }
  static final NsdManager nsd = new NsdManager();
  static class NsdManager {
    static final int PROTOCOL_DNS_SD = 1;
    interface DiscoveryListener {
      void onDiscoveryStarted(String type);
      void onDiscoveryStopped(String type);
      void onStartDiscoveryFailed(String type, int error);
      void onStopDiscoveryFailed(String type, int error);
      void onServiceFound(NsdServiceInfo service);
      void onServiceLost(NsdServiceInfo service);
    }
    interface ResolveListener {
      void onResolveFailed(NsdServiceInfo service, int error);
      void onServiceResolved(NsdServiceInfo service);
    }
    DiscoveryListener browser;
    ResolveListener resolver;
    boolean fail;
    void discoverServices(String type, int protocol, DiscoveryListener listener) {
      if (fail) throw new SecurityException();
      discoveries++;
      browser = listener;
    }
    void stopServiceDiscovery(DiscoveryListener listener) {
      stops++;
      if (fail) throw new IllegalStateException();
    }
    void resolveService(NsdServiceInfo service, ResolveListener listener) {
      if (fail) throw new IllegalArgumentException();
      resolver = listener;
    }
  }
JAVA
  sed -n '/^final class Networks /,$p' flutter/android/src/main/java/dev/swift_host/Networks.java |
    sed -e 's/^final class Networks/static final class Networks/' \
        -e 's/private static native void event(.*);/private static void event(long id, int kind, String name, int value) { events.add(id + "-" + kind); }/'
  cat <<'JAVA'
  static void watch(long id, String name) { Networks.watch(id, "_test._tcp", name); drain(); }
  static void stop(long id) { Networks.stop(id); drain(); }
  static void balanced() { check(acquired == released); }
  public static void main(String[] args) {
    var startup = Networks.prepare();
    check(startup != null && Networks.prepare() == null);
    watch(1, null);
    Networks.begin(startup);
    Networks.attach(binding);
    var life = binding.activity.lifecycle;
    var service = new NsdServiceInfo();
    service.setServiceName("instance");
    balanced();
    life.send(Lifecycle.Event.ON_START);
    var first = nsd.browser;
    first.onDiscoveryStarted("");
    drain();
    life.send(Lifecycle.Event.ON_PAUSE);
    check(acquired == 1 && released == 0);
    life.send(Lifecycle.Event.ON_STOP);
    balanced();
    life.send(Lifecycle.Event.ON_START);
    first.onServiceFound(service);
    drain();
    check(discoveries == 1 && stops == 0 && acquired == 2);
    check(events.equals(List.of("1-2", "1-3")));
    watch(2, null);
    watch(3, "instance");
    watch(4, "queued");
    check(acquired == 2);
    stop(4);
    stop(1);
    stop(1);
    nsd.browser.onStartDiscoveryFailed("", 3);
    drain();
    check(released == 1);
    nsd.resolver.onServiceResolved(service);
    drain();
    balanced();
    check(events.contains("2-8") && events.contains("3-5"));
    first.onServiceFound(service);
    drain();
    check(Collections.frequency(events, "1-3") == 1);

    watch(5, "instance");
    watch(6, "queued");
    stop(5);
    balanced();
    nsd.resolver.onServiceResolved(service);
    drain();
    check(!events.contains("5-5") && acquired == released + 1);
    nsd.resolver.onResolveFailed(service, 3);
    drain();
    balanced();
    watch(7, null);
    nsd.fail = true;
    stop(7);
    watch(8, null);
    watch(9, "instance");
    balanced();
    check(events.contains("8-7") && events.contains("9-8"));
    nsd.fail = false;
    wifi.denied = true;
    watch(10, null);
    stop(10);
    balanced();
    wifi.denied = false;
    watch(11, null);
    Networks.detach(binding);
    balanced();
    Networks.attach(binding);
    life.send(Lifecycle.Event.ON_START);
    check(acquired == released + 1);
    life.send(Lifecycle.Event.ON_DESTROY);
    balanced();
    Networks.detach(binding);
    Networks.attach(binding);
    life.send(Lifecycle.Event.ON_START);
    watch(12, "instance");
    Networks.watch(13, "_test._tcp", null);
    Networks.detach(binding);
    Networks.begin(null);
    Networks.attach(binding);
    life.send(Lifecycle.Event.ON_START);
    nsd.resolver.onServiceResolved(service);
    nsd.browser.onServiceFound(service);
    drain();
    balanced();
    check(!events.contains("11-3") && !events.contains("12-5") && events.contains("13-8"));
    watch(14, null);
    nsd.browser.onDiscoveryStopped("");
    drain();
    balanced();
    Networks.detach(binding);
    Networks.select(null);
    var abandoned = Networks.prepare();
    watch(15, null);
    Networks.watch(16, "_test._tcp", null);
    abandoned.endStartup();
    Networks.begin(abandoned);
    drain();
    check(events.contains("15-8") && events.contains("16-8"));
    Networks.select(null);
    balanced();
    System.out.println("Network lifecycle passed " + checks + " checks");
  }
}
JAVA
} > "$dir/NetworkTest.java"
java "$dir/NetworkTest.java"
