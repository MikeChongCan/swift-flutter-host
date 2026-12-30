package dev.swift_host;

import android.content.ClipData;
import android.content.ClipDescription;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** A content URI is an Android grant. Never expose it as a path or open a sender's file URI. */
final class TransferItems {
  private final ArrayList<ClipData.Item> source = new ArrayList<>();
  private final String fallback;
  String subject;

  private TransferItems(String fallback) { this.fallback = fallback; }

  static TransferItems fromClip(ClipData clip) throws IOException {
    if (clip == null) throw new IOException("Missing drag content");
    TransferItems items = new TransferItems(null);
    for (int i = 0; i < clip.getItemCount(); i++) items.source.add(clip.getItemAt(i));
    return items;
  }

  @SuppressWarnings("deprecation") // getParcelableExtra(String, Class) needs API 33.
  static TransferItems fromIntent(Intent intent) throws IOException {
    TransferItems items = new TransferItems(intent.getType());
    items.subject = intent.getStringExtra(Intent.EXTRA_SUBJECT);
    LinkedHashSet<Uri> files = new LinkedHashSet<>();
    LinkedHashSet<String> texts = new LinkedHashSet<>();
    if (Intent.ACTION_SEND_MULTIPLE.equals(intent.getAction())) {
      ArrayList<Uri> uris = intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM);
      if (uris != null) files.addAll(uris);
      ArrayList<CharSequence> list = intent.getCharSequenceArrayListExtra(Intent.EXTRA_TEXT);
      if (list != null) for (CharSequence text : list) if (text != null) texts.add(text.toString());
    } else {
      Uri uri = intent.getParcelableExtra(Intent.EXTRA_STREAM);
      if (uri != null) files.add(uri);
    }
    if (texts.isEmpty()) {
      CharSequence text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT);
      if (text != null) texts.add(text.toString());
    }
    // Android and some share sheets mirror the extras to ClipData.
    ClipData clip = intent.getClipData();
    if (clip != null) for (int i = 0; i < clip.getItemCount(); i++) {
      ClipData.Item item = clip.getItemAt(i);
      if (item.getUri() != null) files.add(item.getUri());
      if (item.getText() != null) texts.add(item.getText().toString());
    }
    for (String text : texts) items.source.add(new ClipData.Item(text));
    for (Uri uri : files) if (uri != null) items.source.add(new ClipData.Item(uri));
    if (items.source.isEmpty()) throw new IOException("Empty share");
    return items;
  }

  static List<Map<String, String>> offered(ClipDescription description) {
    List<Map<String, String>> items = new ArrayList<>();
    if (description != null) for (int i = 0; i < description.getMimeTypeCount(); i++) {
      String mime = description.getMimeType(i);
      Map<String, String> item = new LinkedHashMap<>();
      item.put("mime", mime);
      // The system withholds URIs and bytes until ACTION_DROP.
      if (!"text/uri-list".equals(mime)) item.put("file", "");
      items.add(item);
    }
    return items;
  }

  /** Called on an I/O thread while the activity still holds the read grant. */
  List<Map<String, String>> read(Context context) throws IOException {
    List<Map<String, String>> items = new ArrayList<>();
    File batch = null;
    try {
      for (ClipData.Item entry : source) {
        Map<String, String> item = new LinkedHashMap<>();
        Uri uri = entry.getUri();
        if (uri != null && "content".equals(uri.getScheme())) {
          if (batch == null) batch = Documents.newBatch();
          File file = Documents.receive(uri, batch, items.size());
          String type = context.getContentResolver().getType(uri);
          if (type == null || type.contains("*")) type = fallback;
          if (type == null || type.contains("*")) type = OpenedFiles.type(file.getName());
          item.put("mime", type);
          item.put("file", file.getPath());
        } else if (uri != null && ("https".equalsIgnoreCase(uri.getScheme()) || "http".equalsIgnoreCase(uri.getScheme()))) {
          item.put("mime", "text/uri-list");
          item.put("link", uri.toString());
        } else if (entry.getText() != null) {
          item.put("mime", "text/plain");
          item.put("text", entry.getText().toString());
        } else {
          throw new IOException("Unsupported clip item");
        }
        items.add(item);
      }
      if (items.isEmpty()) throw new IOException("Empty clip");
      return items;
    } catch (IOException | RuntimeException error) {
      if (batch != null) Documents.remove(batch);
      throw error;
    }
  }

  static ClipData export(Context context, List<Map<String, String>> items) throws IOException {
    if (items == null || items.isEmpty()) throw new IOException("Empty drag");
    LinkedHashSet<String> types = new LinkedHashSet<>();
    List<ClipData.Item> data = new ArrayList<>();
    for (Map<String, String> item : items) {
      String type = item.get("mime");
      if (type == null) throw new IOException("Missing MIME type");
      types.add(type);
      if (item.containsKey("file")) {
        File file = new File(item.get("file")).getCanonicalFile();
        if (!file.isFile() || !file.canRead()) throw new IOException("Unreadable drag file");
        data.add(new ClipData.Item(OpenedFiles.add(context, file)));
      } else if (item.containsKey("link")) {
        Uri link = Uri.parse(item.get("link"));
        if (link.getScheme() == null || "file".equalsIgnoreCase(link.getScheme()) || "content".equalsIgnoreCase(link.getScheme()))
          throw new IOException("A local link needs a read grant");
        data.add(new ClipData.Item(link.toString(), null, link));
        types.add("text/plain");
      } else if (item.containsKey("text")) {
        data.add(new ClipData.Item(item.get("text")));
      } else {
        throw new IOException("Missing drag content");
      }
    }
    ClipData clip = new ClipData("Selection", types.toArray(new String[0]), data.get(0));
    for (int i = 1; i < data.size(); i++) clip.addItem(data.get(i));
    return clip;
  }
}
