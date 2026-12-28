package dev.swift_host;

import java.io.IOException;
import java.io.StringReader;
import java.util.HashMap;
import java.util.Map;
import javax.xml.stream.XMLInputFactory;
import javax.xml.stream.XMLStreamConstants;
import javax.xml.stream.XMLStreamReader;

/** Plain Java, using the JDK XML reader in place of Android's binary resource reader. */
public final class BackupPolicyTest {
  private static int checks;

  private static BackupPolicy parse(String rules, boolean modern) throws Exception {
    String tag = modern ? "data-extraction-rules" : "full-backup-content";
    String xml = "<" + tag + ">" + rules + "</" + tag + ">";
    XMLStreamReader reader = XMLInputFactory.newFactory().createXMLStreamReader(new StringReader(xml));
    BackupPolicy policy = new BackupPolicy(modern);
    int depth = 0;
    try {
      while (reader.hasNext()) {
        switch (reader.next()) {
          case XMLStreamConstants.START_ELEMENT:
            Map<String, String> attributes = new HashMap<>();
            for (int i = 0; i < reader.getAttributeCount(); i++)
              attributes.put(reader.getAttributeLocalName(i), reader.getAttributeValue(i));
            policy.start(++depth, reader.getLocalName(), attributes);
            break;
          case XMLStreamConstants.END_ELEMENT:
            depth--;
            break;
        }
      }
    } finally {
      reader.close();
    }
    return policy;
  }

  private static void expect(boolean result) {
    if (!result) throw new AssertionError("Failed backup policy check " + (checks + 1));
    checks++;
  }

  interface Action { void run() throws Exception; }

  private static void refuses(Action action) throws Exception {
    try {
      action.run();
    } catch (IOException expected) {
      checks++;
      return;
    }
    throw new AssertionError("Expected unsafe backup policy to be refused");
  }

  public static void main(String[] args) throws Exception {
    BackupPolicy defaults = parse("", false);
    expect(defaults.allows("file", "notes/a", 0));
    expect(defaults.allows("device_root", "", 2));
    expect(!defaults.excludesEverything());

    BackupPolicy legacy = parse("""
        <exclude domain="root" path="files/reports/private"/>
        <include domain="file" path="reports/" requireFlags="clientSideEncryption|deviceToDeviceTransfer"/>
        <include domain="sharedpref" path="settings"/>
        <include domain="device_database" path="records.db"/>
        """, false);
    expect(!legacy.allows("file", "reports/a", 1));
    expect(!legacy.allows("file", "reports/a", 2));
    expect(legacy.allows("file", "reports/a", 3));
    expect(!legacy.allows("file", "reports2/a", 3));
    expect(!legacy.allows("file", "reports/private/a", 3));
    expect(legacy.allows("file", "reports/private2/a", 3));
    expect(!legacy.allows("external", "reports/a", 3));
    expect(legacy.allows("sharedpref", "settings.xml", 0));
    expect(!legacy.allows("sharedpref", "settings.xml.bak", 0));
    expect(legacy.allows("device_database", "records.db-wal", 0));
    expect(legacy.allows("device_database", "records.db-journal", 0));
    expect(!legacy.allows("database", "records.db", 0));

    BackupPolicy extraction = parse("""
        <cloud-backup disableIfNoEncryptionCapabilities="true">
          <exclude domain="file" path="local"/>
          <exclude domain="database" path="local.db"/>
          <exclude domain="device_sharedpref" path="prefs"/>
        </cloud-backup>
        <device-transfer><include domain="file" path="."/></device-transfer>
        """, true);
    expect(!extraction.allows("file", "a", 0));
    expect(extraction.allows("file", "a", 1));
    expect(extraction.allows("file", "local/a", 2));
    expect(!extraction.allows("root", "files/local/a", 1));
    expect(!extraction.allows("database", "local.db-shm", 1));
    expect(!extraction.allows("root", "databases/local.db-wal", 1));
    expect(!extraction.allows("device_root", "shared_prefs/prefs.xml", 1));
    expect(extraction.allows("sharedpref", "prefs.xml", 1));
    expect(!extraction.allows("database", "anything", 3));
    expect(!extraction.allows("device_file", "a", 3));

    String list = "<include domain='file' path='public/books/'/>";
    BackupPolicy old = parse(list, false);
    BackupPolicy both = parse("<cloud-backup>" + list + "</cloud-backup><device-transfer>"
        + list + "</device-transfer>", true);
    BackupPolicy.Target local = new BackupPolicy.Target("root", "files/public/bookshelf");
    for (BackupPolicy policy : new BackupPolicy[]{old, both}) {
      int api = policy == old ? 30 : 31;
      expect(policy.excludes(local, true, true, false, api));
      expect(policy.excludes(new BackupPolicy.Target("root", "files/private"), true, true, false, api));
      expect(policy.excludes(new BackupPolicy.Target("device_root", "files/public/books"), true, true, false, api));
      for (String name : new String[]{"", "files", "files/public", "files/public/books", "files/public/books/a"})
        expect(!policy.excludes(new BackupPolicy.Target("root", name), true, true, false, api));
    }
    expect(!parse("<cloud-backup>" + list + "</cloud-backup>", true).excludes(local, true, true, false, 31));
    expect(!parse("<device-transfer>" + list + "</device-transfer>", true).excludes(local, true, true, false, 31));
    expect(parse("<device-transfer>" + list + "</device-transfer>", true).excludes(local, true, false, false, 31));
    expect(defaults.excludes(local, false, false, false, 30));
    expect(!defaults.excludes(local, false, false, false, 31));
    expect(defaults.excludes(local, false, true, true, 30));
    expect(parse("<exclude domain='file' path='public'/>", false).excludes(local, true, true, false, 30));
    expect(!legacy.excludes(new BackupPolicy.Target("device_root", "databases/records.db-wal"), false, true, false, 30));
    expect(!legacy.excludes(new BackupPolicy.Target("root", "shared_prefs/settings.xml"), false, true, false, 30));

    expect(!parse("<exclude domain='root' path='.'/>", false)
        .excludes(new BackupPolicy.Target("root", ""), true, true, false, 30));

    StringBuilder all = new StringBuilder();
    for (String domain : new String[]{"root", "file", "sharedpref", "database", "external",
        "device_root", "device_file", "device_sharedpref", "device_database"})
      all.append("<exclude domain=\"").append(domain).append("\" path=\".\"/>");
    String cloud = "<cloud-backup>" + all + "</cloud-backup>";
    expect(!parse(all.toString(), false).excludesEverything());
    expect(!parse(cloud, true).excludesEverything());
    expect(parse(cloud, true).allows("file", "a", 2));
    expect(parse(cloud + "<device-transfer>" + all + "</device-transfer>", true).excludesEverything());
    expect(!parse("<exclude domain=\"root\" path=\".\"/>", false).excludesEverything());

    refuses(() -> legacy.allows("file", "../outside", 3));
    refuses(() -> defaults.allows("file", "note", 4));
    refuses(() -> parse("<include domain=\"file\" path=\".\" requireFlags=\"unknown\"/>", false));
    refuses(() -> parse("<exclude domain=\"wrong\" path=\".\"/>", false));
    refuses(() -> parse("<exclude domain=\"root\" path=\"/tmp\"/>", false));
    refuses(() -> parse("<exclude domain=\"root\" path=\"a/../b\"/>", false));
    refuses(() -> parse("<cloud-backup/><cloud-backup/>", true));
    refuses(() -> parse("<device-transfer><unknown/></device-transfer>", true));
    refuses(() -> parse("<cloud-backup disableIfNoEncryptionCapabilities=\"typo\"/>", true));
    System.out.println("Backup policy passed " + checks + " checks");
  }
}
