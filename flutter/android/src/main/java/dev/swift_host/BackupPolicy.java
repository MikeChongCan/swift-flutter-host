package dev.swift_host;

import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** Android's full-backup XML rules. The same logic runs against binary XML and JVM test fixtures. */
final class BackupPolicy {
  // BackupAgent.FLAG_CLIENT_SIDE_ENCRYPTION_ENABLED and FLAG_DEVICE_TO_DEVICE_TRANSFER.
  private static final int ENCRYPTED = 1, TRANSFER = 2;
  private static final List<String> DOMAINS = Arrays.asList("root", "file", "database", "sharedpref",
      "device_root", "device_file", "device_database", "device_sharedpref", "external");

  // Put overlapping domains in the same namespace for exclusions. For example
  // root/files/local and file/local must never yield different exclusion decisions.
  private static String location(String domain, String path) throws IOException {
    if (!DOMAINS.contains(domain)) throw new IOException("Unknown backup domain: " + domain);
    if (domain.equals("external")) return "external/" + path;
    boolean device = domain.startsWith("device_");
    String root = device ? "device/" : "app/";
    switch (device ? domain.substring(7) : domain) {
      case "file": return root + "files/" + path;
      case "database": return root + "databases/" + path;
      case "sharedpref": return root + "shared_prefs/" + path;
      default: return root + path;
    }
  }

  // Map a canonical path below a storage root to the domain used by fullBackupFile.
  static final class Target {
    final String domain, path;

    Target(String root, String relative) {
      String prefix = root.equals("device_root") ? "device_" : "";
      int slash = relative.indexOf('/');
      String first = slash < 0 ? relative : relative.substring(0, slash);
      switch (root.equals("external") ? "" : first) {
        case "files": domain = prefix + "file"; break;
        case "shared_prefs": domain = prefix + "sharedpref"; break;
        case "databases": domain = prefix + "database"; break;
        default: domain = root;
      }
      path = domain.equals(root) ? relative : slash < 0 ? "" : relative.substring(slash + 1);
    }
  }

  private static String relative(String path) throws IOException {
    if (path == null || path.startsWith("/") || path.indexOf('\0') >= 0)
      throw new IOException("Backup rules require a relative path");
    StringBuilder result = new StringBuilder();
    for (String part : path.split("/")) {
      if (part.isEmpty() || part.equals(".")) continue;
      if (part.equals("..")) throw new IOException("Parent path in backup rule");
      if (result.length() != 0) result.append('/');
      result.append(part);
    }
    return result.toString();
  }

  private static int requiredFlags(String value) throws IOException {
    if (value == null) return 0;
    int flags = 0;
    for (String name : value.split("\\|", -1)) {
      switch (name.trim()) {
        case "clientSideEncryption": flags |= ENCRYPTED; break;
        case "deviceToDeviceTransfer": flags |= TRANSFER; break;
        default: throw new IOException("Unknown backup requirement: " + name);
      }
    }
    return flags;
  }

  private static final class Rule {
    final String domain, path;
    final boolean include;
    final int flags;

    Rule(boolean include, Map<String, String> attributes) throws IOException {
      this.include = include;
      domain = attributes.get("domain");
      path = relative(attributes.get("path"));
      location(domain, path); // Validate the domain even if the backup is empty.
      flags = requiredFlags(attributes.get("requireFlags"));
    }

    boolean matches(String candidateDomain, String candidatePath) throws IOException {
      // An include in the root domain must not implicitly select databases or preferences.
      if (include && !domain.equals(candidateDomain)) return false;
      String root = location(domain, path);
      String value = location(candidateDomain, candidatePath);
      if (path.isEmpty()) {
        return value.startsWith(root) || root.equals(value + "/");
      }
      if (value.equals(root) || value.startsWith(root + "/")) return true;
      if (domain.endsWith("database") || (!include && candidateDomain.endsWith("database"))) {
        return value.equals(root + "-journal") || value.equals(root + "-wal")
            || (!include && value.equals(root + "-shm"));
      }
      if (domain.endsWith("sharedpref") || (!include && candidateDomain.endsWith("sharedpref"))) {
        String xml = root.endsWith(".xml") ? root : root + ".xml";
        return value.equals(xml) || (!include && value.equals(xml + ".bak"));
      }
      return false;
    }
  }

  private static final class Section {
    final List<Rule> rules = new ArrayList<>();
    final Set<String> excludedDomains = new HashSet<>();
    boolean hasIncludes, encryptionRequired;

    void add(Rule rule) {
      rules.add(rule);
      if (rule.include) hasIncludes = true;
      else if (rule.path.isEmpty()) excludedDomains.add(rule.domain);
    }

    // Consider every possible transport capability. A directory must also
    // protect children selected by a more specific include, even across domains.
    boolean maySave(Target item, boolean directory) throws IOException {
      String here = location(item.domain, item.path);
      if (!here.endsWith("/")) here += "/";
      boolean selected = !hasIncludes;
      for (Rule rule : rules) {
        if (!rule.include) {
          // Android restarts traversal at files, databases and preferences.
          if (item.domain.endsWith("root") && item.path.isEmpty()) continue;
          if (rule.domain.equals(item.domain)
              && (rule.path.isEmpty() || item.path.equals(rule.path)
                  || item.path.startsWith(rule.path + "/"))) return false;
          continue;
        }
        String included = location(rule.domain, rule.path);
        if (!included.endsWith("/")) included += "/";
        if (here.startsWith(included) || (directory && included.startsWith(here))
            || rule.matches(item.domain, item.path)) selected = true;
      }
      return selected;
    }

    boolean allows(String domain, String path, int flags) throws IOException {
      if (encryptionRequired && (flags & ENCRYPTED) == 0) return false;
      boolean selected = !hasIncludes;
      for (Rule rule : rules) {
        if (!rule.matches(domain, path)) continue;
        if (!rule.include) return false;
        if ((flags & rule.flags) == rule.flags) selected = true;
      }
      return selected;
    }
  }

  private final boolean modern;
  private final Section cloud = new Section();
  private final Section transfer = new Section();
  private Section current;
  private boolean sawCloud, sawTransfer;

  BackupPolicy(boolean modern) {
    this.modern = modern;
  }

  private static void only(Map<String, String> attributes, String... names) throws IOException {
    if (!Arrays.asList(names).containsAll(attributes.keySet()))
      throw new IOException("Unsupported backup rule attributes: " + attributes.keySet());
  }

  /** The XML reader validates nesting. Each policy consumes the opening tags of one document. */
  void start(int depth, String tag, Map<String, String> attributes) throws IOException {
    if (depth == 1 && tag.equals(modern ? "data-extraction-rules" : "full-backup-content")) {
      only(attributes);
      if (!modern) current = cloud;
      return;
    }
    if (modern && depth == 2) {
      if (tag.equals("cloud-backup") && !sawCloud) {
        only(attributes, "disableIfNoEncryptionCapabilities");
        String value = attributes.get("disableIfNoEncryptionCapabilities");
        if (value != null && !"true".equals(value) && !"false".equals(value))
          throw new IOException("Invalid cloud encryption setting");
        cloud.encryptionRequired = Boolean.parseBoolean(value);
        current = cloud;
        sawCloud = true;
        return;
      }
      if (tag.equals("device-transfer") && !sawTransfer) {
        only(attributes);
        current = transfer;
        sawTransfer = true;
        return;
      }
    }
    if (depth == (modern ? 3 : 2) && current != null && (tag.equals("include") || tag.equals("exclude"))) {
      if (!modern && tag.equals("include")) only(attributes, "domain", "path", "requireFlags");
      else only(attributes, "domain", "path");
      current.add(new Rule(tag.equals("include"), attributes));
      return;
    }
    throw new IOException("Unsupported or repeated backup rule: " + tag);
  }

  boolean allows(String domain, String path, int flags) throws IOException {
    if ((flags & ~(ENCRYPTED | TRANSFER)) != 0) throw new IOException("Unknown backup transport flags");
    path = relative(path);
    location(domain, path);
    Section section = modern && (flags & TRANSFER) != 0 ? transfer : cloud;
    return section.allows(domain, path, flags);
  }

  boolean excludes(Target item, boolean directory, boolean allowed, boolean disabled, int api)
      throws IOException {
    if (api < 31 && (!allowed || disabled)) return true;
    if (allowed && cloud.maySave(item, directory)) return false;
    // Some Android 12+ devices still perform transfers with allowBackup=false.
    return api < 31 || !(modern ? transfer : cloud).maySave(item, directory);
  }

  // This is a proof about the platform's own traversal, independent of the plugin agent.
  // Android can start a new traversal at each nested domain, even below a root exclusion.
  boolean excludesEverything() {
    return modern && cloud.excludedDomains.containsAll(DOMAINS)
        && transfer.excludedDomains.containsAll(DOMAINS);
  }
}
