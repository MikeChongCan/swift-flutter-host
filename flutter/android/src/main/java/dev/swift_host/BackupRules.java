package dev.swift_host;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.res.Resources;
import android.content.res.XmlResourceParser;
import android.os.Build;
import android.util.TypedValue;
import java.io.IOException;
import java.util.HashMap;
import java.util.Map;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** Read the installed application's merged manifest, including resource variants for this OS. */
final class BackupRules {
  private static final String ANDROID = "http://schemas.android.com/apk/res/android";
  private static BackupRules cached;
  private final boolean allowed, fullOnly, disabled;
  private final BackupPolicy policy;

  static synchronized BackupRules load(Context context) throws IOException {
    if (cached == null) {
      try {
        cached = new BackupRules(context);
      } catch (XmlPullParserException | RuntimeException error) {
        throw new IOException("Cannot read the application's backup rules", error);
      }
    }
    return cached;
  }

  private BackupRules(Context context) throws IOException, XmlPullParserException {
    allowed = (context.getApplicationInfo().flags & ApplicationInfo.FLAG_ALLOW_BACKUP) != 0;
    Resources resources = context.getResources();
    // An unqualified lookup can return a configuration split's manifest.
    TypedValue base = new TypedValue();
    resources.getValue(R.bool.swift_host_backup_base_apk, base, false);
    if (base.assetCookie <= 0) throw new IOException("Missing base APK resource cookie");
    try (XmlResourceParser manifest =
        resources.getAssets().openXmlResourceParser(base.assetCookie, "AndroidManifest.xml")) {
      findApplication(manifest, context.getPackageName());
      fullOnly = bool(resources, manifest, "fullBackupOnly", false);
      int xml = 0;
      if (Build.VERSION.SDK_INT >= 31 && manifest.getAttributeValue(ANDROID, "dataExtractionRules") != null) {
        xml = manifest.getAttributeResourceValue(ANDROID, "dataExtractionRules", 0);
        if (xml == 0) throw new IOException("Missing data extraction rules");
      }
      boolean modern = xml != 0;
      boolean forbidden = false;
      if (!modern) {
        xml = manifest.getAttributeResourceValue(ANDROID, "fullBackupContent", 0);
        if (xml == 0 || "bool".equals(resources.getResourceTypeName(xml))) {
          forbidden = !bool(resources, manifest, "fullBackupContent", true);
          xml = 0;
        }
      }
      disabled = forbidden;
      policy = new BackupPolicy(modern);
      if (xml != 0) read(resources, xml, policy);
    }
  }

  private static void findApplication(XmlResourceParser xml, String name)
      throws IOException, XmlPullParserException {
    while (xml.next() != XmlPullParser.END_DOCUMENT) {
      if (xml.getEventType() != XmlPullParser.START_TAG) continue;
      if (xml.getDepth() == 1 && (!"manifest".equals(xml.getName())
          || !name.equals(xml.getAttributeValue(null, "package"))
          || xml.getAttributeValue(null, "split") != null)) {
        throw new IOException("Expected the base application's manifest");
      }
      if (xml.getDepth() == 2 && "application".equals(xml.getName())) return;
    }
    throw new IOException("Missing application in AndroidManifest.xml");
  }

  private static boolean bool(Resources resources, XmlResourceParser xml, String name, boolean fallback)
      throws IOException {
    String value = xml.getAttributeValue(ANDROID, name);
    if (value == null) return fallback;
    int id = xml.getAttributeResourceValue(ANDROID, name, 0);
    if (id != 0) return resources.getBoolean(id);
    // Compiled booleans have a typed integer representation. Verify that
    // the reader consumed the attribute instead of returning its fallback.
    boolean result = xml.getAttributeBooleanValue(ANDROID, name, false);
    if (result == xml.getAttributeBooleanValue(ANDROID, name, true)) return result;
    throw new IOException("Invalid manifest value for " + name);
  }

  private static void read(Resources resources, int id, BackupPolicy policy)
      throws IOException, XmlPullParserException {
    try (XmlResourceParser xml = resources.getXml(id)) {
      while (xml.next() != XmlPullParser.END_DOCUMENT) {
        if (xml.getEventType() != XmlPullParser.START_TAG) continue;
        Map<String, String> attributes = new HashMap<>();
        for (int i = 0; i < xml.getAttributeCount(); i++) {
          String name = xml.getAttributeName(i);
          String namespace = xml.getAttributeNamespace(i);
          if ((namespace != null && !namespace.isEmpty()) || xml.getAttributeResourceValue(i, 0) != 0)
            throw new IOException("Unsupported backup rule attribute: " + name);
          attributes.put(name, xml.getAttributeValue(i));
        }
        policy.start(xml.getDepth(), xml.getName(), attributes);
      }
    }
  }

  boolean fullBackupOnly() { return fullOnly; }

  boolean excludesEverything() {
    // Some devices honor allowBackup=false only for cloud backup on Android 12+.
    return !allowed && (Build.VERSION.SDK_INT < 31 || policy.excludesEverything());
  }

  boolean excludes(BackupPolicy.Target item, boolean directory) throws IOException {
    return excludesEverything() || policy.excludes(item, directory, allowed, disabled, Build.VERSION.SDK_INT);
  }

  boolean allows(String domain, String relativePath, int transportFlags) throws IOException {
    return allowed && !disabled && policy.allows(domain, relativePath, transportFlags);
  }
}
