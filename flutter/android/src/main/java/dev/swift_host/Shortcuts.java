package dev.swift_host;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.os.Bundle;
import android.util.Log;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;

/** A dynamic launcher shortcut starts a separate, invisible task, just like a notification tap. */
public final class Shortcuts extends Activity {
  private static final String PREFIX = "swift_host.";
  private static final ArrayDeque<JSONArray> taps = new ArrayDeque<>();
  private static int listening;

  static void listen(int id) {
    if (listening != 0) Activities.result(listening, null);
    listening = id;
    deliver();
  }

  static void deliver() {
    if (listening == 0 || taps.isEmpty() || !SceneState.canDeliver()) return;
    Activities.result(listening, taps.remove().toString().getBytes(StandardCharsets.UTF_8));
    listening = 0;
  }

  static boolean set(Activity activity, JSONObject options) throws Exception {
    ShortcutManager manager = activity.getSystemService(ShortcutManager.class);
    JSONArray types = options.getJSONArray("types"), titles = options.getJSONArray("titles");
    JSONArray subtitles = options.getJSONArray("subtitles");
    List<ShortcutInfo> items = new ArrayList<>();
    // Preserve shortcuts published by the native part of the application.
    for (ShortcutInfo item : manager.getDynamicShortcuts()) {
      if (!item.getId().startsWith(PREFIX)) items.add(item);
    }
    for (int i = 0; i < types.length(); i++) {
      String type = types.getString(i);
      Intent open = new Intent(activity, Shortcuts.class).setAction(PREFIX + type);
      ShortcutInfo.Builder item = new ShortcutInfo.Builder(activity, PREFIX + type)
          .setActivity(activity.getComponentName()).setShortLabel(titles.getString(i)).setRank(i).setIntent(open);
      if (!subtitles.getString(i).isEmpty()) item.setLongLabel(subtitles.getString(i));
      items.add(item.build());
    }
    return manager.setDynamicShortcuts(items);
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    try {
      String action = getIntent().getAction();
      if (state != null || (getIntent().getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0 ||
          action == null || !action.startsWith(PREFIX)) return;
      ShortcutManager manager = getSystemService(ShortcutManager.class);
      for (ShortcutInfo item : manager.getDynamicShortcuts()) {
        if (!item.getId().equals(action)) continue;
        taps.add(new JSONArray().put(action.substring(PREFIX.length())).put(item.getShortLabel().toString())
            .put(item.getLongLabel() == null ? "" : item.getLongLabel().toString()));
        Activities.showApp(this);
        deliver();
        return;
      }
    } catch (RuntimeException error) { Log.w("SwiftHost", "Launcher action unavailable"); }
    finally { finish(); }
  }
}
