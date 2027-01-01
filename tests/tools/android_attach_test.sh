#!/bin/sh
# Exercise attach and both library loaders on a JVM, counting calls at the Android and JNI boundaries.
set -eu
cd "$(dirname "$0")/../.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
resources=flutter/android/src/main/java/dev/swift_host/PackageResources.java
javac -encoding UTF-8 -d "$dir" "$resources" tests/tools/PackageResourcesTest.java
LC_ALL=C.UTF-8 java -cp "$dir" dev.swift_host.PackageResourcesTest "$dir"
for variant in debug packaged; do
{
  sed -n '/^import /p' "$resources"
  cat <<'JAVA'
import java.io.File;
import java.nio.ByteBuffer;
import java.util.Locale;
import java.util.ArrayDeque;
import java.util.function.Predicate;
import java.nio.charset.StandardCharsets;

class SwiftHostPlugin {
  @interface NonNull {}
  @interface Nullable {}
  static class FlutterView extends View {
    boolean highlighted = true;
    FlutterEngine engine;
    FlutterEngine getAttachedFlutterEngine() { return engine; }
    FlutterView getContext() { return this; }
    <T> T getSystemService(Class<T> type) { return type.cast(new InputMethodManager()); }
    void setDefaultFocusHighlightEnabled(boolean enabled) { highlighted = enabled; }
  }
  static class InputMethodManager {
    boolean isActive(FlutterView view) { return view.engine.input.window.served; }
  }
  static class ViewCompat {
    static WindowInsetsCompat getRootWindowInsets(View view) { return new WindowInsetsCompat(view.visible); }
  }
  record WindowInsetsCompat(boolean visible) {
    static class Type { static int ime() { return 8; } }
    boolean isVisible(int mask) { return visible && mask == Type.ime(); }
  }
  static class ViewTreeObserver {
    interface OnWindowFocusChangeListener { void onWindowFocusChanged(boolean focused); }
    OnWindowFocusChangeListener listener;
    void addOnWindowFocusChangeListener(OnWindowFocusChangeListener value) {
      if (listener != null) throw new AssertionError("duplicate window listener");
      listener = value;
    }
    void removeOnWindowFocusChangeListener(OnWindowFocusChangeListener value) {
      if (listener != value) throw new AssertionError("wrong window listener");
      listener = null;
    }
  }
  static class View {
    boolean focused, served, visible, hardware;
    int requests;
    View current;
    View findFocus() { return current; }
    final ViewTreeObserver observer = new ViewTreeObserver();
    final ArrayDeque<Runnable> posted = new ArrayDeque<>();
    ViewTreeObserver getViewTreeObserver() { return observer; }
    boolean hasWindowFocus() { return focused; }
    void post(Runnable task) { posted.add(task); }
    void removeCallbacks(Runnable task) { posted.remove(task); }
    void drain() { while (!posted.isEmpty()) posted.remove().run(); }
    void windowFocus(boolean value) {
      focused = value;
      if (observer.listener != null) observer.listener.onWindowFocusChanged(value);
      // InputMethodManager serves the editor *after* window focus callbacks.
      served = value;
      if (!value) visible = false;
    }
  }
  interface PluginRegistry {
    interface NewIntentListener { boolean onNewIntent(Intent intent); }
  }
  static class Intent {
    static final int FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY = 0x100000;
    static final String ACTION_SEND = "send", ACTION_SEND_MULTIPLE = "multiple";
    final String action;
    final int flags;
    Intent(String action, int flags) { this.action = action; this.flags = flags; }
    String getAction() { return action; }
    int getFlags() { return flags; }
  }
  static class FlutterActivity extends Context {
    Intent launch;
    boolean finishing;
    boolean isFinishing() { return finishing; }
    Intent getIntent() { return launch; }
    static final int FLUTTER_VIEW_ID = 42;
    FlutterView view;
    final View decor = new View();
    FlutterActivity getWindow() { return this; }
    View getDecorView() { return decor; }
    FlutterView findViewById(int id) { return id == FLUTTER_VIEW_ID ? view : null; }
  }
  static class Bundle {
    boolean share;
    boolean getBoolean(String key) { return share; }
    void putBoolean(String key, boolean value) { share = value; }
    int scene;
    byte[] bytes;
    int getInt(String key) { return scene; }
    byte[] getByteArray(String key) { return bytes; }
    void putInt(String key, int value) { scene = value; }
    void putByteArray(String key, byte[] value) { bytes = value; }
  }
  static class ActivityPluginBinding {
    interface OnSaveInstanceStateListener {
      void onSaveInstanceState(Bundle state);
      void onRestoreInstanceState(Bundle state);
    }
    PluginRegistry.NewIntentListener entries;
    void addOnNewIntentListener(PluginRegistry.NewIntentListener value) {
      if (entries != null) throw new AssertionError("duplicate listener");
      entries = value;
    }
    void removeOnNewIntentListener(PluginRegistry.NewIntentListener value) {
      if (entries != value) throw new AssertionError("wrong entry listener");
      entries = null;
    }
    OnSaveInstanceStateListener listener;
    void addOnSaveStateListener(OnSaveInstanceStateListener value) {
      if (listener != null) throw new AssertionError("duplicate save listener");
      listener = value;
    }
    void removeOnSaveStateListener(OnSaveInstanceStateListener value) {
      if (value != listener) throw new AssertionError("wrong save listener");
      listener = null;
    }
    final FlutterActivity owner;
    ActivityPluginBinding() { this(new FlutterActivity()); }
    ActivityPluginBinding(FlutterActivity activity) { owner = activity; }
    FlutterActivity getActivity() { return owner; }
    void createView() {
      owner.view = new FlutterView();
      owner.decor.drain();
    }
  }
  static ActivityPluginBinding connected;
  static class MediaPicker {
    static void endWithoutChoice() {}
    static void attach(ActivityPluginBinding binding) {
      if (connected != null) throw new AssertionError("two activity owners");
      connected = binding;
    }
    static void detach(ActivityPluginBinding binding) {
      if (connected != binding) throw new AssertionError("wrong activity ended");
      connected = null;
    }
  }
  static class Activities {
    static final Activities main = new Activities();
    final ArrayDeque<Runnable> pending = new ArrayDeque<>();
    void post(Runnable task) { pending.add(task); }
    void drain() { while (!pending.isEmpty()) pending.remove().run(); }
    static void cancelPermission() {}
    static void cancelPending() {}
    static void attach(ActivityPluginBinding binding) {}
    static void detach(ActivityPluginBinding binding) {}
  }
  static class Networks extends Activities {
    static Networks prepare() { return null; }
    static void begin(Networks startup) {}
    static void select(Networks active) {}
    void endStartup() {}
  }
  static class StartupTrace {
    static boolean enabled;
    static void mark(String label) {}
    static void enableNative() {}
  }
  interface FlutterUiDisplayListener {
    void onFlutterUiDisplayed();
    void onFlutterUiNoLongerDisplayed();
  }
  static class FlutterRenderer {
    void addIsDisplayingFlutterUiListener(FlutterUiDisplayListener listener) {}
    void removeIsDisplayingFlutterUiListener(FlutterUiDisplayListener listener) {}
  }
  static class AudioPlayback { static void endSession() {} }
  static class JSONObject {
    long id;
    JSONObject() {}
    JSONObject(long id) { this.id = id; }
    JSONObject put(String key, int value) { return this; }
    int getInt(String key) { return 1; }
    int optInt(String key) { return 1; }
    long optLong(String key) { return id; }
    String optString(String key) { return "Test"; }
  }
  static final java.util.List<String> prompts = new java.util.ArrayList<>();
  static class MediaBridge {
    static void event(long id, int code, byte[] bytes) { prompts.add(id + " result " + code); }
  }
  static class DeviceAuthentication {
JAVA
# Run the real dispatch and lifecycle methods. Record which request reaches Android's prompt.
sed -n '
  /^  private static final int SUCCESS/,/^  @SuppressWarnings/ { /^  @SuppressWarnings/d; p; }
  /^  private static void start(/,/^  }/p
' flutter/android/src/main/java/dev/swift_host/DeviceAuthentication.java
cat <<'JAVA'
    static int status(Context context, int policy) { return SUCCESS; }
    static int biometry(Context context) { return 0; }
    static class Request {
      final long id;
      final ActivityPluginBinding binding;
      Request(long id, ActivityPluginBinding binding) { this.id = id; this.binding = binding; }
      void show(int policy, String reason, String cancel, String fallback) { prompts.add(id + " show"); }
      void cancel(int result) { finish(result); }
      void finish(int result) { active = null; MediaBridge.event(id, result, null); }
    }
  }
  static class Transfers extends Capture implements PluginRegistry.NewIntentListener {
    final java.util.List<Intent> received = new java.util.ArrayList<>();
    Transfers(FlutterPluginBinding binding) { super(binding); }
    public boolean onNewIntent(Intent intent) { received.add(intent); return true; }
  }
  static class SystemGestureExclusions {
    FlutterActivity owner;
    boolean disposed;
    SystemGestureExclusions(FlutterPluginBinding binding) {}
    void attach(FlutterActivity activity) {
      if (disposed || owner != null) throw new AssertionError("duplicate exclusion registration");
      owner = activity;
    }
    void detach() { owner = null; }
    void dispose() {
      if (owner != null) throw new AssertionError("gesture exclusions still attached");
      disposed = true;
    }
  }
  static class Capture {
    Capture(FlutterPluginBinding binding) {}
    void attach(ActivityPluginBinding binding) {}
    void detach(ActivityPluginBinding binding) {}
    void cancelPermission() {}
    void endSession() {}
    void dispose() {}
  }
  static class Shortcuts { static void listen(int id) {} static void deliver() {} }
  static class ApplicationInfo {
    static final int FLAG_DEBUGGABLE = 2;
    int flags = FLAG_DEBUGGABLE;
  }
  static File noBackup;
  static class Assets {
    String[] list(String name) { return new String[] {"a".repeat(64) + ".zip"}; }
    InputStream open(String name) throws IOException {
      var output = new java.io.ByteArrayOutputStream();
      try (var zip = new java.util.zip.ZipOutputStream(output)) {
        zip.putNextEntry(new ZipEntry("Notes_Routes.bundle/Record.txt"));
        zip.write(7);
      }
      return new java.io.ByteArrayInputStream(output.toByteArray());
    }
  }
  static class Context {
    Assets getAssets() { return new Assets(); }
    final ApplicationInfo info = new ApplicationInfo();
    ApplicationInfo getApplicationInfo() { return info; }
    String getPackageName() { return "dev.gate.preferences"; }
    File getFilesDir() { return new File("."); }
    File getNoBackupFilesDir() { return noBackup; }
    File getCacheDir() { return new File("cache"); }
    Resources getResources() { return new Resources(); }
  }
  static class Resources {
    Configuration getConfiguration() { return new Configuration(); }
  }
  static class Configuration {
    LocaleList getLocales() { return new LocaleList(); }
  }
  static class LocaleList {
    boolean isEmpty() { return false; }
    Locale get(int index) { return Locale.forLanguageTag("pt-BR"); }
  }
  static class FlutterEngine extends Context {
    static final java.util.Map<Long, FlutterEngine> engines = new java.util.HashMap<>();
    FlutterEngine() { engines.put(id, this); }
    static FlutterEngine engineForId(long number) { return engines.get(number); }
    final TextInputChannel input = new TextInputChannel();
    TextInputChannel getTextInputChannel() { return input; }
    static long serial;
    final long id = ++serial;
    long getEngineId() { return id; }
  }
  static class FlutterPluginBinding extends FlutterEngine {
    FlutterPluginBinding getFlutterEngine() { return this; }
    FlutterRenderer getRenderer() { return new FlutterRenderer(); }
    Context getApplicationContext() { return this; }
  }
  static class Looper {
    static int myLooper() { return 1; }
    static int getMainLooper() { return 1; }
  }
  static class Process {
    static int myTid() { return 1; }
    static int myPid() { return 1; }
  }
  static String transferClass, taskClass;
  static long chosen;
  static class BackgroundTasks {
    static int count;
    static void attach(Context context) {
      if (packagedLoads == 0) throw new AssertionError("tasks attached before native load");
      count++;
      taskSelection = id -> chosen = id;
    }
  }
  static class BackgroundTransfers {
    static int count;
    static void attach(Context context) {
      if (packagedLoads == 0) throw new AssertionError("transfers attached before native load");
      count++;
    }
  }
JAVA
  sed -n '/^@Keep final class SceneState /,$p' flutter/android/src/main/java/dev/swift_host/SceneState.java |
    sed 's/@Keep final class SceneState /static final class SceneState /; s/@Keep //g'
  cat <<'JAVA'
  static class SystemServices { static Context context; }
  static class SystemTimeZone {
    static void detach(ActivityPluginBinding binding) {}
    static void attach(ActivityPluginBinding binding) {}
    static void prepare(Object context) {}
    static void watch(Object context) {}
  }
  static String overridePath, environment, loadedLog, localeTag, applicationId, resourcesPath;
  static int packagedLoads, overrideLoads;
  static boolean rejectOverride;
  static class ErrnoException extends Exception {}
  static class Os {
    static void setenv(String name, String value, boolean replace) throws ErrnoException {
      if (name.equals("HOME")) folders++;
      if (name.equals("SWIFT_HOST_PACKAGE_RESOURCES")) resourcesPath = value;
      if (name.equals("SWIFT_HOST_APPLICATION_ID")) applicationId = value;
      if (name.equals("SWIFT_HOST_LOCALE")) {
        localeWrites++;
        localeTag = value;
      }
      if (name.startsWith("SWIFT_HOST_DEBUG_LIBRARY_")) environment = name + "=" + value;
    }
  }
  static class Log {
    static void w(String tag, String message) { throw new AssertionError(message); }
    static void i(String tag, String message) { loadedLog = tag + " " + message; }
    static void e(String tag, String message, Throwable error) {}
    static void e(String tag, String message) { throw new AssertionError(message); }
  }
  static class System {
    static void loadLibrary(String name) {
      if (!"dev.gate.preferences".equals(applicationId)) throw new AssertionError("defaults domain missing at native load");
      if (!"pt-BR".equals(localeTag)) throw new AssertionError("locale missing at native load");
      if (!new File(resourcesPath, "Notes_Routes.bundle/Record.txt").isFile())
        throw new AssertionError("Swift package resources missing at native load");
      packagedLoads++;
    }
    static void load(String path) {
      overrideLoads++;
      if (rejectOverride) throw new UnsatisfiedLinkError(path);
      overridePath = path;
    }
    static String mapLibraryName(String name) { return "lib" + name + ".so"; }
  }
  static String libraryName(Object context) { return "test"; }
  static int folders, registrations, refreshes, localeWrites;
  // Exercise the real direct text channel. Only the codec, Flutter's input
  // plugin and the window are test doubles.
  static class Handler {
    Handler(int looper) {}
    void postAtFrontOfQueue(Runnable task) { throw new AssertionError("unexpected edit"); }
  }
  static class MethodCall {
    final String method;
    final Object arguments;
    MethodCall(String name, Object args) { method = name; arguments = args; }
  }
  record JSONArray(int client) { int optInt(int index, int fallback) { return index == 0 ? client : fallback; } }
  interface MethodChannel {
    interface Result {
      void success(Object value);
      void error(String code, String text, Object details);
      void notImplemented();
    }
  }
  static class JSONMethodCodec {
    static final JSONMethodCodec INSTANCE = new JSONMethodCodec();
    MethodCall decodeMethodCall(ByteBuffer data) {
      String[] parts = StandardCharsets.UTF_8.decode(data).toString().split(":");
      return new MethodCall("TextInput." + parts[0], parts.length == 1 ? null : new JSONArray(Integer.parseInt(parts[1])));
    }
    ByteBuffer encodeSuccessEnvelope(Object result) { return ByteBuffer.allocate(1); }
    ByteBuffer encodeErrorEnvelope(Object code, Object text, Object details) { throw new AssertionError(text); }
  }
  static class TextInputChannel {
    final TextInputChannel parsingMethodHandler = this;
    View window;
    boolean client;
    void onMethodCall(MethodCall call, MethodChannel.Result result) {
      switch (call.method) {
        case "TextInput.setClient" -> client = true;
        case "TextInput.clearClient" -> client = false;
        case "TextInput.hide" -> window.visible = false;
        case "TextInput.show" -> {
          window.requests++;
          if (client && window.focused && window.served && !window.hardware) window.visible = true;
        }
      }
      result.success(null);
    }
  }
  static void text(FlutterEngine engine, String method) {
    if (TextChannel.send(engine.id, StandardCharsets.UTF_8.encode(method), false) == null)
      throw new AssertionError("text channel lost its engine");
  }
  static View editor(FlutterEngine engine, ActivityPluginBinding activity) {
    activity.createView();
    activity.owner.view.engine = engine;
    View window = engine.input.window = activity.owner.decor;
    window.current = activity.owner.view;
    return window;
  }
  static void cover(View window) {
    window.windowFocus(false);
    window.windowFocus(true);
    window.drain();
  }
  static void keyboardChecks(FlutterEngine engine, View window) {
    text(engine, "setClient:1");
    text(engine, "show");
    if (window.visible) throw new AssertionError("keyboard before window focus");
    window.windowFocus(true);
    window.drain();
    if (!window.visible) throw new AssertionError("focused field lost its early keyboard request, attempts=" + window.requests);
    if (window.requests != 1) throw new AssertionError("early or duplicate show");
    // A dialog covers the window with the keyboard open. Hidden insets
    // while covered do not count as Back.
    cover(window);
    if (!window.visible || window.requests != 2) throw new AssertionError("keyboard lost after dialog");
    window.visible = false;
    cover(window);
    if (window.visible || window.requests != 2) throw new AssertionError("Back undone on return");
    text(engine, "show");
    if (!window.visible || window.requests != 3) throw new AssertionError("tap in a served editor waited");
    // A different field takes focus while the picker owns the window.
    window.windowFocus(false);
    text(engine, "setClient:2");
    text(engine, "show");
    text(engine, "show");
    window.windowFocus(true);
    window.drain();
    if (!window.visible || window.requests != 4) throw new AssertionError("picker did not deliver exactly once");
    for (String cancel : new String[] {"hide", "clearClient", "setPlatformViewClient", "setClient:4"}) {
      window.windowFocus(false);
      text(engine, "setClient:3");
      text(engine, "show");
      window.windowFocus(true);
      text(engine, cancel);
      window.drain();
      if (window.visible || window.requests != 4) throw new AssertionError("stale show after " + cancel);
    }
    // Window focus has been dispatched but the IME does not serve the view yet.
    window.served = false;
    text(engine, "setClient:5");
    text(engine, "show");
    if (window.requests != 4) throw new AssertionError("show before IME ready");
    window.served = true;
    window.drain();
    if (!window.visible || window.requests != 5) throw new AssertionError("missed input focus");
    window.hardware = true;
    cover(window);
    cover(window);
    if (window.requests != 6 || window.visible) throw new AssertionError("retried a hardware-only refusal");
    window.hardware = false;
    // A detached view can no longer remove a post from its former handler.
    window.windowFocus(false);
    text(engine, "show");
    window.windowFocus(true);
    Runnable late = window.posted.remove();
    text(engine, "clearClient");
    window.windowFocus(false);
    text(engine, "setClient:7");
    text(engine, "show");
    window.windowFocus(true);
    late.run();
    if (window.requests != 6) throw new AssertionError("old post consumed the new client's show");
    window.drain();
    if (!window.visible || window.requests != 7) throw new AssertionError("replacement editor lost its show");
    text(engine, "clearClient");
    text(engine, "hide");
  }
JAVA
  src=flutter/android/src/main/java
  sed -n '/^final class Keyboard /,$p' "$src/dev/swift_host/Keyboard.java" | sed 's/^final class /static final class /'
  sed -n '/^public final class DirectTextInput /,$p' "$src/io/flutter/embedding/engine/systemchannels/DirectTextInput.java" |
    sed 's/^public final class /static final class /'
  sed -n '/^final class TextChannel /,$p' "$src/dev/swift_host/TextChannel.java" |
    sed 's/^final class /static final class /; /@Keep/d; /static void session(/,/^  }/d;
      s/native void register();/void register() { registrations++; }/;
      s/native void engineEnded(long engine);/void engineEnded(long engine) {}/'
  cat <<'JAVA'
  static class Notifications extends Activities { static void sceneReady() {} static void attach(ActivityPluginBinding binding) {} static void refresh(Object context) { refreshes++; } }
JAVA
  sed -n '/^final class PackageResources /,$p' "$resources" | sed 's/^final class /static final class /'
  sed -n '/^public final class SwiftHostPlugin /,/^  private static String libraryName(/ {
    /^public final class/d
    /^  private static String libraryName(/d
    /@Override/d
    s/"dev.swift_host.BackgroundTransfers"/transferClass/
    s/"dev.swift_host.BackgroundTasks"/taskClass/
    p
  }' flutter/android/src/main/java/dev/swift_host/SwiftHostPlugin.java
  sed -n '/^final class SwiftLibraryLoader /,$p' \
    "flutter/android/src/$variant/java/dev/swift_host/SwiftLibraryLoader.java" |
    sed 's/^final class SwiftLibraryLoader /static final class SwiftLibraryLoader /'
  cat <<'JAVA'
  public static void main(String[] args) throws Exception {
    noBackup = new File(args[1], "no-backup");
    boolean enabled = args[2].equals("enabled");
    boolean tasks = args[3].equals("enabled");
    taskClass = tasks ? BackgroundTasks.class.getName() : "MissingTasks";
    transferClass = enabled ? BackgroundTransfers.class.getName() : "MissingTransfers";
    var activity = new ActivityPluginBinding();
    var initial = new SwiftHostPlugin();
    initial.onAttachedToActivity(activity);
    activity.createView();
    if (activity.owner.view.highlighted) throw new AssertionError("Flutter view still highlights focus");
    initial.onDetachedFromActivity();
    var first = new FlutterPluginBinding();
    var second = new FlutterPluginBinding();
    var a = new SwiftHostPlugin();
    var b = new SwiftHostPlugin();
    a.onAttachedToEngine(first);
    var original = new Intent(Intent.ACTION_SEND, 0);
    activity.owner.launch = original;
    a.onAttachedToActivity(activity);
    activity.listener.onRestoreInstanceState(null);
    select(a);
    View window = editor(first, activity);
    keyboardChecks(first, window);
    if (chosen != (tasks ? first.id : 0)) throw new AssertionError("task engine missing");
    if (SceneState.restore(12) != null) throw new AssertionError("fresh scene reused state");
    Bundle empty = new Bundle();
    activity.listener.onSaveInstanceState(empty);
    if (activity.entries == null) throw new AssertionError("no early entry listener");
    if (!a.transfers.received.isEmpty()) throw new AssertionError("original share before restoration");
    SceneState.ready();
    SceneState.ready();
    if (!a.transfers.received.equals(java.util.List.of(original))) throw new AssertionError("fresh share lost or repeated");
    SceneState.update(new byte[] {7});
    Bundle saved = new Bundle();
    activity.listener.onSaveInstanceState(saved);
    b.onAttachedToEngine(second);
    var next = new ActivityPluginBinding();
    next.owner.launch = original;
    b.onAttachedToActivity(next);
    next.listener.onRestoreInstanceState(saved);
    var incoming = new Intent(Intent.ACTION_SEND_MULTIPLE, 0);
    if (next.entries == null || !next.entries.onNewIntent(incoming)) throw new AssertionError("early new share lost");
    if (next.entries.onNewIntent(new Intent("view", 0))) throw new AssertionError("stole a Flutter route");
    if (connected != activity) throw new AssertionError("plugin stole services before Swift attached");
    if (a.systemGestures.owner != activity.owner || b.systemGestures.owner != null)
      throw new AssertionError("gesture region moved before Swift selected its engine");
    window.windowFocus(false);
    text(first, "setClient:6");
    text(first, "show");
    window.windowFocus(true);
    select(b);
    window.drain();
    if (window.observer.listener != null || window.visible) throw new AssertionError("keyboard crossed engines");
    View secondWindow = editor(second, next);
    text(second, "setClient:6");
    text(second, "show");
    if (chosen != (tasks ? second.id : 0)) throw new AssertionError("task engine did not change");
    if (a.systemGestures.owner != null || b.systemGestures.owner != next.owner)
      throw new AssertionError("gesture region did not follow the selected engine");
    if (SceneState.restore(12)[0] != 7) throw new AssertionError("lost scene during process recreation");
    if (!b.transfers.received.isEmpty()) throw new AssertionError("new share before restoration");
    SceneState.ready();
    if (!b.transfers.received.equals(java.util.List.of(incoming))) throw new AssertionError("wrong restored share");
    next.entries.onNewIntent(incoming);
    if (b.transfers.received.size() != 2) throw new AssertionError("deduplicated a real second share");
    SceneState.update(new byte[] {8});
    a.onDetachedFromActivity();
    a.onDetachedFromEngine(first);
    secondWindow.windowFocus(true);
    secondWindow.drain();
    if (!secondWindow.visible || secondWindow.requests != 1) throw new AssertionError("old engine cancelled the new keyboard");
    if (chosen != (tasks ? second.id : 0)) throw new AssertionError("late detach lost task engine");
    if (connected != next) throw new AssertionError("late detach lost the new owner");
    if (!a.systemGestures.disposed || b.systemGestures.owner != next.owner)
      throw new AssertionError("late detach removed another engine's gesture exclusions");
    DeviceAuthentication.call("auth.start", new JSONObject(10));
    b.onDetachedFromActivityForConfigChanges();
    if (secondWindow.observer.listener != null) throw new AssertionError("keyboard listener survived rotation");
    if (b.systemGestures.owner != null) throw new AssertionError("stale gesture region during rotation");
    if (next.listener != null || next.entries != null) throw new AssertionError("old listener survived rotation");
    b.onReattachedToActivityForConfigChanges(activity);
    window.windowFocus(false);
    editor(second, activity);
    second.input.client = false;
    int requests = window.requests;
    window.windowFocus(true);
    window.drain();
    if (window.requests != requests) throw new AssertionError("show before the new view restored the editor");
    text(second, "setClient:6"); // Flutter restores the same editing connection without another show.
    window.drain();
    if (!window.visible) throw new AssertionError("rotation lost the visible keyboard");
    window.visible = false; // Back with the field still focused.
    window.windowFocus(false);
    b.onDetachedFromActivityForConfigChanges();
    b.onReattachedToActivityForConfigChanges(activity);
    editor(second, activity);
    text(second, "setClient:6");
    window.windowFocus(true);
    window.drain();
    if (window.visible) throw new AssertionError("rotation undid Back");
    activity.listener.onRestoreInstanceState(saved);
    Activities.main.drain();
    if (!prompts.equals(java.util.List.of("10 result -4")))
      throw new AssertionError("prompt followed a different activity " + prompts);
    prompts.clear();
    if (b.transfers.received.size() != 2) throw new AssertionError("rotation replayed a share");
    if (SceneState.restore(12)[0] != 8) throw new AssertionError("rotation overwrote newer state");
    if (!java.util.Arrays.equals(SceneState.restore(13), new byte[0]))
      throw new AssertionError("another scene reused state or replayed the launch intent");
    if (connected != activity) throw new AssertionError("missing owner after rotation");
    if (b.systemGestures.owner != activity.owner) throw new AssertionError("no gesture owner after rotation");
    // Hot restart reuses the engine and the activity before the old main-queue post runs.
    DeviceAuthentication.call("auth.start", new JSONObject(1));
    window.windowFocus(false);
    text(second, "show");
    window.windowFocus(true);
    select(null);
    select(b);
    window.drain();
    if (window.visible) throw new AssertionError("hot restart kept the previous keyboard request");
    DeviceAuthentication.call("auth.start", new JSONObject(2));
    Activities.main.drain();
    select(null);
    if (!prompts.equals(java.util.List.of("1 result -4", "2 show", "2 result -4")))
      throw new AssertionError("prompt crossed session boundary " + prompts);
    if (chosen != (tasks ? -1 : 0)) throw new AssertionError("task engine survived close");
    if (BackgroundTasks.count != (tasks ? 1 : 0)) throw new AssertionError("task bridge attachment");
    if (b.systemGestures.owner != null) throw new AssertionError("gesture region survived close");
    if (connected != null) throw new AssertionError("owner after close");
    if (BackgroundTransfers.count != (enabled ? 1 : 0)) throw new AssertionError("transfer bridge attachment");
    if (folders != 1 || localeWrites != 1 || registrations != 1)
      throw new AssertionError("folder setup " + folders + ", locale setup " + localeWrites + ", native registration " + registrations);
    if (SystemServices.context != second || refreshes != 2)
      throw new AssertionError("second engine did not attach");
    if (packagedLoads != 1 || overrideLoads != 0) throw new AssertionError("missing override did not use the packaged library");
    for (boolean history : new boolean[] {false, true}) {
      var restored = new SwiftHostPlugin();
      restored.onAttachedToEngine(new FlutterPluginBinding());
      var resumed = new ActivityPluginBinding();
      resumed.owner.launch = new Intent(Intent.ACTION_SEND, history ? Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY : 0);
      restored.onAttachedToActivity(resumed);
      resumed.listener.onRestoreInstanceState(history ? null : empty);
      select(restored);
      if (!java.util.Arrays.equals(SceneState.restore(12), new byte[0]))
        throw new AssertionError("empty restoration would replay the old route");
      SceneState.ready();
      if (!restored.transfers.received.isEmpty()) throw new AssertionError("old share replayed");
      select(null);
      restored.onDetachedFromActivity();
    }
    // Both hosts can cache a Flutter engine. Only a screen visit ends its
    // Swift scene when the activity finishes. A rotation ends neither.
    class Screen extends FlutterActivity implements ScreenHost {}
    for (boolean screen : new boolean[] {false, true}) {
      var plugin = new SwiftHostPlugin();
      var engine = new FlutterPluginBinding();
      plugin.onAttachedToEngine(engine);
      var firstVisit = new ActivityPluginBinding(screen ? new Screen() : new FlutterActivity());
      plugin.onAttachedToActivity(firstVisit);
      select(plugin);
      if (SceneState.restore(12) != null) throw new AssertionError("unexpected initial snapshot");
      SceneState.update(new byte[] {41});
      plugin.onDetachedFromActivityForConfigChanges();
      var rotated = new ActivityPluginBinding(screen ? new Screen() : new FlutterActivity());
      plugin.onReattachedToActivityForConfigChanges(rotated);
      rotated.listener.onRestoreInstanceState(saved);
      if (!java.util.Arrays.equals(SceneState.restore(12), new byte[] {41}))
        throw new AssertionError("rotation discarded the current snapshot");
      rotated.owner.finishing = true;
      plugin.onDetachedFromActivity();
      if (rotated.listener != null || rotated.entries != null) throw new AssertionError("finished activity still connected");
      select(null);
      var revisit = new ActivityPluginBinding(screen ? new Screen() : new FlutterActivity());
      plugin.onAttachedToActivity(revisit);
      revisit.listener.onRestoreInstanceState(saved);
      select(plugin);
      if (!java.util.Arrays.equals(SceneState.restore(12), new byte[] {(byte) (screen ? 7 : 41)}))
        throw new AssertionError("wrong snapshot on cached engine, screen=" + screen);
      revisit.owner.finishing = true;
      plugin.onDetachedFromActivity();
      select(null);
      var fresh = new ActivityPluginBinding(screen ? new Screen() : new FlutterActivity());
      plugin.onAttachedToActivity(fresh);
      fresh.listener.onRestoreInstanceState(null);
      select(plugin);
      if (!java.util.Arrays.equals(SceneState.restore(12), screen ? null : new byte[] {41}))
        throw new AssertionError("unexpected fresh visit snapshot, screen=" + screen);
      plugin.onDetachedFromActivity();
      plugin.onDetachedFromEngine(engine);
    }
    Context context = new Context() {
      @Override public File getFilesDir() { return new File(args[1]); }
    };
    File override = new File(context.getFilesDir(), "swift-host-dev/libtest.so");
    if (!override.getParentFile().mkdir() || !override.createNewFile()) throw new AssertionError("test fixture exists");
    SwiftLibraryLoader.load(context, "test");
    if (args[0].equals("debug")) {
      if (!override.getAbsolutePath().equals(overridePath)
          || !("SWIFT_HOST_DEBUG_LIBRARY_test=" + overridePath).equals(environment)
          || !("SwiftHostDev Java loaded " + overridePath).equals(loadedLog)
          || registrations != 2 || packagedLoads != 1)
        throw new AssertionError("the registered override and its path must be visible to Dart");
      rejectOverride = true;
      try {
        SwiftLibraryLoader.load(context, "test");
        throw new AssertionError("failed override must stop startup");
      } catch (LinkageError expected) {
        if (packagedLoads != 1) throw new AssertionError("failed override loaded the packaged library");
      }
      context.info.flags = 0;
      SwiftLibraryLoader.load(context, "test");
      if (packagedLoads != 2 || overrideLoads != 2) throw new AssertionError("non-debuggable app tried the override");
    } else if (packagedLoads != 2 || overrideLoads != 0 || environment != null || loadedLog != null) {
      throw new AssertionError("packaged variant used the override");
    }
    if (!override.delete() || !override.getParentFile().delete()) throw new AssertionError("test fixture cleanup failed");
  }
}
JAVA
} > "$dir/SwiftHostPlugin.java"
for transfers in enabled disabled; do
  for tasks in enabled disabled; do
    java "$dir/SwiftHostPlugin.java" "$variant" "$dir" "$transfers" "$tasks"
  done
done
done
echo "Queued and active system prompts stayed with their activity and session"
echo "Keyboard requests followed editor, engine and window focus and respected dismissal"
bash tests/tools/android_entries_test.sh

# Flutter apps omit the standalone Kotlin host. Run the real JNI class lookup
# on a JVM without it. Reaching the native registration table must fail here.
bridge=engine/Sources/CSwiftUIAndroid/bridge.c
jdk=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
{
  echo '#include <jni.h>'
  sed -n '/^static void check(/,/^}/p' "$bridge"
  cat <<'C'
JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved) {
    JNIEnv *e;
    if ((*vm)->GetEnv(vm, (void **)&e, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
C
  sed -n '/^    jclass native = /,/^    static const JNINativeMethod /{ /static const/!p; }' "$bridge"
  echo '    return JNI_ERR;'
  echo '}'
} > "$dir/load.c"
platform=$(uname -s | tr '[:upper:]' '[:lower:]')
cc -shared -fPIC -I"$jdk/include" -I"$jdk/include/$platform" "$dir/load.c" -o "$dir/load.so"
cat > "$dir/Load.java" <<'JAVA'
class Load {
  public static void main(String[] args) { System.load(args[0]); }
}
JAVA
if ! java -Xcheck:jni "$dir/Load.java" "$dir/load.so" > "$dir/load.log" 2>&1 ||
    grep -Eq 'ClassNotFoundException|NoClassDefFoundError|dev[./]v57[./]swiftui[./]Native' "$dir/load.log"; then
  cat "$dir/load.log" >&2
  exit 1
fi
