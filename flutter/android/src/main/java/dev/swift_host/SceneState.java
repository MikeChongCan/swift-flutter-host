package dev.swift_host;

import android.os.Bundle;
import androidx.annotation.Keep;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;

/** One activity's saved scene. Android callbacks never enter Swift. */
@Keep final class SceneState implements ActivityPluginBinding.OnSaveInstanceStateListener {
  private static final String SCENE = "swift_host.scene";
  private static final String SNAPSHOT = "swift_host.snapshot.v1";
  private static final String SHARE = "swift_host.share";
  boolean receivedShare;
  private int scene;
  private byte[] snapshot;
  private boolean attached;

  @Override public void onRestoreInstanceState(Bundle state) {
    // A retained engine can receive an older bundle on rotation.
    if (attached || state == null) return;
    receivedShare = state.getBoolean(SHARE);
    scene = state.getInt(SCENE);
    snapshot = state.getByteArray(SNAPSHOT);
  }

  @Override public void onSaveInstanceState(Bundle state) {
    state.putBoolean(SHARE, receivedShare);
    if (snapshot != null) {
      state.putInt(SCENE, scene);
      state.putByteArray(SNAPSHOT, snapshot);
    }
  }

  @Keep static byte[] restore(int scene) {
    SceneState current = SwiftHostPlugin.activeScene();
    if (current == null) return null;
    current.attached = true;
    if (scene != current.scene) current.snapshot = null;
    current.scene = scene;
    return current.snapshot;
  }

  @Keep static void update(byte[] snapshot) {
    SceneState current = SwiftHostPlugin.activeScene();
    if (current == null) throw new IllegalStateException("SceneStorage has no active engine");
    current.snapshot = snapshot.length == 0 ? null : snapshot;
  }
}
