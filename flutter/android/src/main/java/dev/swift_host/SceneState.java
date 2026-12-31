package dev.swift_host;

import android.content.Intent;
import android.os.Bundle;
import androidx.annotation.Keep;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.util.ArrayDeque;

/** One engine's saved scene and incoming shares. Android callbacks never enter Swift. */
@Keep final class SceneState implements ActivityPluginBinding.OnSaveInstanceStateListener, PluginRegistry.NewIntentListener {
  private static final String SCENE = "swift_host.scene";
  private static final String SNAPSHOT = "swift_host.snapshot.v1";
  private final ArrayDeque<Intent> pending = new ArrayDeque<>();
  private Intent launch;
  private Transfers receiver;
  private int scene;
  private byte[] snapshot;
  private boolean recreated, attached, ready;

  void observe(ActivityPluginBinding binding) {
    // onNewIntent can precede Dart setup. Capture the launch separately, before
    // an activity can call setIntent with a subsequent share.
    if (!attached) {
      Intent intent = binding.getActivity().getIntent();
      if (intent != null) {
        if ((intent.getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) recreated = true;
        if (!recreated && isShare(intent)) launch = intent;
      }
    }
    binding.addOnSaveStateListener(this);
    binding.addOnNewIntentListener(this);
  }

  private static boolean isShare(Intent intent) {
    String action = intent.getAction();
    return Intent.ACTION_SEND.equals(action) || Intent.ACTION_SEND_MULTIPLE.equals(action);
  }

  @Override public boolean onNewIntent(Intent intent) {
    // Flutter itself sends VIEW via pushRouteInformation.
    if (!isShare(intent)) return false;
    if (ready && receiver != null) return receiver.onNewIntent(intent);
    pending.add(intent);
    return true;
  }

  void connect(Transfers transfers) {
    receiver = transfers;
    if (ready) deliver();
  }

  void disconnect() { receiver = null; }

  void endSession() {
    ready = false;
    pending.clear();
    launch = null;
  }

  @Override public void onRestoreInstanceState(Bundle state) {
    // A retained engine can receive an older bundle on rotation.
    if (attached || state == null) return;
    recreated = true;
    launch = null;
    scene = state.getInt(SCENE);
    snapshot = state.getByteArray(SNAPSHOT);
  }

  @Override public void onSaveInstanceState(Bundle state) {
    state.putInt(SCENE, scene);
    if (snapshot != null) state.putByteArray(SNAPSHOT, snapshot);
  }

  /** Null for a fresh launch. A recreated scene can have no stored values. */
  @Keep static byte[] restore(int scene) {
    SceneState current = SwiftHostPlugin.activeScene();
    if (current == null) return null;
    current.recreated |= current.attached;
    current.attached = true;
    if (scene != current.scene) current.snapshot = null;
    current.scene = scene;
    if (current.snapshot == null && current.recreated) return new byte[0];
    return current.snapshot;
  }

  static boolean canDeliver() {
    SceneState current = SwiftHostPlugin.activeScene();
    return current != null && current.ready && current.receiver != null;
  }

  /** Swift has installed scene storage and run the first graph update. */
  @Keep static void ready() {
    SceneState current = SwiftHostPlugin.activeScene();
    if (current == null || !current.attached || current.ready) return;
    current.ready = true;
    if (current.receiver != null) current.deliver();
  }

  private void deliver() {
    if (launch != null) {
      receiver.onNewIntent(launch);
      launch = null;
    }
    while (!pending.isEmpty()) receiver.onNewIntent(pending.remove());
    Shortcuts.deliver();
    Notifications.sceneReady();
  }

  @Keep static void update(byte[] snapshot) {
    SceneState current = SwiftHostPlugin.activeScene();
    if (current == null) throw new IllegalStateException("SceneStorage has no active engine");
    current.snapshot = snapshot.length == 0 ? null : snapshot;
  }
}
