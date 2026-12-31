package dev.swift_host;

import android.content.ContentResolver;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.security.MessageDigest;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.Locale;
import org.json.JSONArray;
import org.json.JSONObject;

/** Android document providers need not have paths. Only private copies are handed to Foundation. */
final class Documents {
  static void pick(int id, String kind, JSONObject options) throws Exception {
    boolean save = kind.equals("save");
    Intent dialog = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
    if (save || kind.equals("open")) {
      dialog = new Intent(save ? Intent.ACTION_CREATE_DOCUMENT : Intent.ACTION_OPEN_DOCUMENT);
      dialog.addCategory(Intent.CATEGORY_OPENABLE);
      JSONArray types = options.getJSONArray("mime");
      dialog.setType(types.length() == 1 ? types.getString(0) : save ? "application/octet-stream" : "*/*");
      if (types.length() > 1) {
        String[] filters = new String[types.length()];
        for (int i = 0; i < filters.length; i++) filters[i] = types.getString(i);
        dialog.putExtra(Intent.EXTRA_MIME_TYPES, filters);
      }
      if (save) dialog.putExtra(Intent.EXTRA_TITLE, options.getJSONArray("name").getString(0));
      else dialog.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, options.getJSONArray("multiple").getBoolean(0));
    }
    Activities.owner.getActivity().startActivityForResult(dialog, Activities.code(id));
  }

  private static ContentResolver resolver() { return SystemServices.context.getContentResolver(); }

  private static String name(String value) throws IOException {
    if (value == null || value.isEmpty() || value.equals(".") || value.equals("..") ||
        value.contains("/") || value.contains("\\") || value.indexOf(0) >= 0) throw new IOException();
    return value;
  }

  private static void copy(Uri uri, File file) throws IOException {
    if (!"content".equals(uri.getScheme())) throw new IOException();
    try (InputStream input = resolver().openInputStream(uri)) {
      if (input == null) throw new IOException();
      Files.copy(input, file.toPath());
    }
  }

  private static File tree(Uri root, String id, File parent, int depth) throws IOException {
    if (depth > 64) throw new IOException();
    Uri item = DocumentsContract.buildDocumentUriUsingTree(root, id);
    File folder = new File(parent, displayName(item));
    if (!folder.mkdir()) throw new IOException();
    Uri children = DocumentsContract.buildChildDocumentsUriUsingTree(root, id);
    String[] columns = {Document.COLUMN_DOCUMENT_ID, Document.COLUMN_MIME_TYPE, Document.COLUMN_DISPLAY_NAME};
    try (Cursor c = resolver().query(children, columns, null, null, null)) {
      if (c == null) throw new IOException();
      while (c.moveToNext()) {
        String child = c.getString(0);
        if (Document.MIME_TYPE_DIR.equals(c.getString(1))) tree(root, child, folder, depth + 1);
        else copy(DocumentsContract.buildDocumentUriUsingTree(root, child), new File(folder, name(c.getString(2))));
      }
    }
    return folder;
  }

  private static String displayName(Uri uri) throws IOException {
    try (Cursor c = resolver().query(uri, new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null)) {
      if (c == null || !c.moveToFirst()) throw new IOException();
      return name(c.getString(0));
    }
  }

  static void remove(File file) {
    File[] children = Files.isSymbolicLink(file.toPath()) ? null : file.listFiles();
    if (children != null) for (File child : children) remove(child);
    file.delete();
  }

  static File newBatch() throws IOException {
    File cache = new File(SystemServices.context.getCacheDir(), "swift-import");
    cache.mkdirs();
    File[] old = cache.listFiles();
    if (old != null) for (File entry : old)
      if (entry.lastModified() < System.currentTimeMillis() - 86400000L) remove(entry);
    return Files.createTempDirectory(cache.toPath(), "pick").toFile();
  }

  static File receive(Uri uri, File directory, int index) throws IOException {
    if (!"content".equals(uri.getScheme())) throw new IOException("A shared file must have a content URI");
    File parent = new File(directory, Integer.toString(index));
    if (!parent.mkdir()) throw new IOException();
    String label = "attachment";
    try (Cursor c = resolver().query(uri, new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null)) {
      if (c != null && c.moveToFirst() && !c.isNull(0)) label = name(c.getString(0));
    }
    File file = new File(parent, label);
    copy(uri, file);
    return file;
  }

  static void read(int id, String kind, Intent data) {
    File batch = null;
    try {
      LinkedHashSet<Uri> selected = new LinkedHashSet<>();
      if (data.getData() != null) selected.add(data.getData());
      if (data.getClipData() != null)
        for (int i = 0; i < data.getClipData().getItemCount(); i++) selected.add(data.getClipData().getItemAt(i).getUri());
      if (selected.isEmpty()) throw new IOException();
      JSONArray values = new JSONArray();
      for (Uri uri : selected) {
        if (!"content".equals(uri.getScheme())) throw new IOException();
        if (kind.equals("save") || kind.equals("exportFolder")) {
          values.put(uri.toString());
          continue;
        }
        if (batch == null) {
          batch = newBatch();
        }
        File parent = new File(batch, Integer.toString(values.length()));
        if (!parent.mkdir()) throw new IOException();
        if (kind.equals("folder")) values.put(tree(uri, DocumentsContract.getTreeDocumentId(uri), parent, 0).getPath());
        else {
          File file = new File(parent, displayName(uri));
          copy(uri, file);
          values.put(file.getPath());
        }
      }
      Activities.main.post(() -> Activities.finish(id, values));
    } catch (Exception error) {
      if (batch != null) remove(batch);
      Activities.main.post(() -> Activities.finish(id, null));
    }
  }

  static JSONArray write(JSONObject options) {
    JSONArray checked = options.optJSONArray("strictMove");
    boolean strict = checked != null && checked.optBoolean(0);
    try {
      Uri target = Uri.parse(options.getJSONArray("destination").getString(0));
      boolean folder = options.getJSONArray("folder").getBoolean(0);
      JSONArray files = options.getJSONArray("files"), values = new JSONArray();
      if (strict) {
        if (!folder) throw new IOException();
        return verifiedFolderCopy(target, files);
      }
      for (int i = 0; i < files.length(); i++) {
        File file = new File(files.getString(i));
        Uri uri = target;
        if (folder) {
          Uri parent = DocumentsContract.buildDocumentUriUsingTree(target, DocumentsContract.getTreeDocumentId(target));
          uri = DocumentsContract.createDocument(resolver(), parent, OpenedFiles.type(file.getName()), file.getName());
        }
        if (uri == null) throw new IOException();
        write(file, uri);
        values.put(uri.toString());
      }
      return values;
    } catch (FileAlreadyExistsException collision) {
      return strict ? new JSONArray().put("collision") : null;
    } catch (Exception error) { return null; }
  }

  private static void write(File file, Uri uri) throws IOException {
    // Opening the provider for writing can truncate an existing document.
    // A directory can open as a stream and fail only on the first read.
    try (InputStream in = Files.newInputStream(file.toPath())) {
      byte[] buffer = new byte[16 * 1024];
      int count = in.read(buffer);
      try (OutputStream out = resolver().openOutputStream(uri, "wt")) {
        if (out == null) throw new IOException();
        while (count != -1) {
          out.write(buffer, 0, count);
          count = in.read(buffer);
        }
      }
    }
  }

  /** A move may remove its source only after a new document contains the staged bytes. */
  private static JSONArray verifiedFolderCopy(Uri tree, JSONArray files) throws Exception {
    String root = DocumentsContract.getTreeDocumentId(tree);
    Uri children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, root);
    Uri parent = DocumentsContract.buildDocumentUriUsingTree(tree, root);
    HashSet<String> names = new HashSet<>(), ids = new HashSet<>();
    ids.add(root);
    try (Cursor cursor = resolver().query(children, new String[]{Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME}, null, null, null)) {
      if (cursor == null) throw new IOException();
      while (cursor.moveToNext()) {
        ids.add(cursor.getString(0));
        names.add(name(cursor.getString(1)).toLowerCase(Locale.ROOT));
      }
    }
    File[] sources = new File[files.length()];
    for (int i = 0; i < files.length(); i++) {
      File source = new File(files.getString(i));
      if (!Files.isRegularFile(source.toPath(), LinkOption.NOFOLLOW_LINKS)) throw new IOException();
      if (!names.add(name(source.getName()).toLowerCase(Locale.ROOT))) throw new FileAlreadyExistsException("");
      sources[i] = source;
    }
    JSONArray verified = new JSONArray();
    for (File source : sources) {
      String displayName = source.getName();
      Uri document = DocumentsContract.createDocument(resolver(), parent, OpenedFiles.type(displayName), displayName);
      if (document == null || !"content".equals(document.getScheme()) || !tree.getAuthority().equals(document.getAuthority())) throw new IOException();
      if (!ids.add(DocumentsContract.getDocumentId(document)) || !displayName.equals(displayName(document))) {
        throw new FileAlreadyExistsException("");
      }
      write(source, document);
      try (InputStream local = Files.newInputStream(source.toPath()); InputStream remote = resolver().openInputStream(document)) {
        if (remote == null || !MessageDigest.isEqual(digest(local), digest(remote))) throw new IOException();
      }
      verified.put(document.toString());
    }
    return verified;
  }

  private static byte[] digest(InputStream input) throws Exception {
    MessageDigest digest = MessageDigest.getInstance("SHA-256");
    byte[] buffer = new byte[16 * 1024];
    int count;
    while ((count = input.read(buffer)) != -1) digest.update(buffer, 0, count);
    return digest.digest();
  }
}
