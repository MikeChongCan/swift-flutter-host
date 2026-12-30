package dev.swift_host;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.os.Bundle;
import org.json.JSONArray;
import org.json.JSONObject;

/** A private task entry below the Custom Tab. Back resumes this entry; a callback comes through WebCallback. */
public final class WebTab extends Activity {
  private static WebTabRequest request = new WebTabRequest(0);
  private static String scheme, host, path;
  private static Intent tab;
  private static WebTab current;

  static void launch(Activity owner, int id, JSONObject options) throws Exception {
    Uri url = Uri.parse(options.getJSONArray("url").getString(0)).normalizeScheme();
    if (!("http".equals(url.getScheme()) || "https".equals(url.getScheme())) ||
        url.getHost() == null || url.getHost().isEmpty()) throw new IllegalArgumentException();
    PackageManager pm = owner.getPackageManager();
    Intent generic = new Intent(Intent.ACTION_VIEW, Uri.parse("https://example.org/")).addCategory(Intent.CATEGORY_BROWSABLE);
    ResolveInfo preferred = pm.resolveActivity(generic, PackageManager.MATCH_DEFAULT_ONLY);
    String browser = null;
    for (ResolveInfo app : pm.queryIntentActivities(generic, PackageManager.MATCH_DEFAULT_ONLY)) {
      String pkg = app.activityInfo.packageName;
      if (pm.resolveService(new Intent("android.support.customtabs.action.CustomTabsService").setPackage(pkg), 0) == null) continue;
      if (browser == null) browser = pkg;
      if (preferred != null && pkg.equals(preferred.activityInfo.packageName)) { browser = pkg; break; }
    }
    if (browser == null) throw new IllegalStateException();
    scheme = options.getJSONArray("scheme").getString(0);
    host = options.getJSONArray("host").getString(0);
    path = options.getJSONArray("path").getString(0);
    Bundle extras = new Bundle();
    extras.putBinder("android.support.customtabs.extra.SESSION", null);
    tab = new Intent(Intent.ACTION_VIEW, url).setPackage(browser).putExtras(extras);
    request = new WebTabRequest(id);
    owner.startActivity(new Intent(owner, WebTab.class).putExtra("id", id));
  }

  static void clear() {
    request.take();
    tab = null;
    WebTab old = current;
    current = null;
    if (old != null) old.finish();
  }

  static void redirect(Uri uri) {
    if (uri == null || !request.owns(Activities.pending) || scheme.isEmpty() || !scheme.equalsIgnoreCase(uri.getScheme())) return;
    if (!host.isEmpty() && (!host.equalsIgnoreCase(uri.getHost()) || !path.equals(uri.getEncodedPath()) ||
        uri.getUserInfo() != null || (uri.getPort() != -1 && uri.getPort() != 443))) return;
    close(new JSONArray().put(uri.toString()));
  }

  static void close(JSONArray values) {
    int id = request.take();
    if (id == 0) return;
    if (Activities.owner != null) {
      Activity owner = Activities.owner.getActivity();
      // Return to the existing engine, including when the browser started a separate task.
      try {
        owner.startActivity(new Intent(owner, owner.getClass()).addFlags(
            Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP));
      } catch (RuntimeException error) { values = null; }
    }
    Activities.finish(id, values);
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    if (!request.owns(getIntent().getIntExtra("id", 0))) { finish(); return; }
    current = this;
  }

  @Override protected void onResume() {
    super.onResume();
    if (current != this) return;
    if (!request.openOnce()) { Activities.finish(request.take(), new JSONArray()); return; }
    try { startActivity(tab); }
    catch (RuntimeException error) { Activities.finish(request.take(), null); }
  }

  @Override protected void onDestroy() {
    if (current == this) {
      current = null;
      int removed = request.removed(isFinishing(), isChangingConfigurations());
      if (removed != 0) Activities.finish(removed, new JSONArray());
    }
    super.onDestroy();
  }
}
