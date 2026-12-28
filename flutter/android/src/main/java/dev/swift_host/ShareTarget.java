package dev.swift_host;

import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.util.Base64;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.util.ArrayList;
import org.json.JSONArray;
import org.json.JSONObject;

/** Only the system chooser gets the one-shot sender. Selection does not imply delivery. */
public final class ShareTarget extends BroadcastReceiver {
  private static PendingIntent sender;

  static void clear() {
    if (sender != null) sender.cancel();
    sender = null;
  }

  @Override public void onReceive(Context context, Intent intent) {
    ComponentName target = intent.getParcelableExtra(Intent.EXTRA_CHOSEN_COMPONENT);
    if (target != null && sender != null)
      Activities.finish(intent.getIntExtra("request", 0), new JSONArray().put(target.flattenToString()));
  }

  static void prepare(int id, JSONObject options) {
    try {
      Context context = SystemServices.context;
      ArrayList<File> files = new ArrayList<>();
      JSONArray paths = options.optJSONArray("files");
      for (int i = 0; paths != null && i < paths.length(); i++) {
        File file = new File(paths.getString(i));
        if (!file.isFile() || !file.canRead()) throw new IOException();
        files.add(file);
      }
      JSONArray images = options.optJSONArray("images");
      for (int i = 0; images != null && i < images.length(); i++) {
        byte[] bytes = Base64.decode(images.getString(i), Base64.DEFAULT);
        String suffix = bytes[0] == -1 ? ".jpg" : bytes[0] == 'G' ? ".gif" : bytes[0] == 'R' ? ".webp" : ".png";
        File directory = new File(context.getCacheDir(), "swift-share");
        directory.mkdirs();
        File[] old = directory.listFiles();
        if (old != null) for (File entry : old)
          if (entry.lastModified() < System.currentTimeMillis() - 86400000L) entry.delete();
        File file = File.createTempFile("shared-", suffix, directory);
        Files.write(file.toPath(), bytes);
        files.add(file);
      }
      Intent send = new Intent(files.size() > 1 ? Intent.ACTION_SEND_MULTIPLE : Intent.ACTION_SEND);
      JSONArray texts = options.optJSONArray("text");
      if (texts == null && files.isEmpty()) throw new IOException();
      if (texts != null) {
        ArrayList<String> lines = new ArrayList<>();
        for (int i = 0; i < texts.length(); i++) lines.add(texts.getString(i));
        send.putExtra(Intent.EXTRA_TEXT, String.join("\n", lines));
      }
      if (options.has("subject")) send.putExtra(Intent.EXTRA_SUBJECT, options.getJSONArray("subject").getString(0));
      ArrayList<Uri> streams = new ArrayList<>();
      String type = null;
      ClipData clip = null;
      for (File file : files) {
        String mime = OpenedFiles.type(file.getName());
        if (type == null) type = mime;
        else if (!type.equals(mime)) type = mime.startsWith("image/") && type.startsWith("image/") ? "image/*" : "*/*";
        Uri uri = OpenedFiles.add(context, file);
        streams.add(uri);
        if (clip == null) clip = ClipData.newRawUri("file", uri);
        else clip.addItem(new ClipData.Item(uri));
      }
      send.setType(type == null ? "text/plain" : type);
      if (clip != null) {
        send.setClipData(clip);
        send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        if (streams.size() == 1) send.putExtra(Intent.EXTRA_STREAM, streams.get(0));
        else send.putParcelableArrayListExtra(Intent.EXTRA_STREAM, streams);
      }
      Activities.main.post(() -> {
        if (Activities.pending != id) return;
        try {
          Intent chosen = new Intent(context, ShareTarget.class).putExtra("request", id);
          sender = PendingIntent.getBroadcast(context, id, chosen, PendingIntent.FLAG_ONE_SHOT | PendingIntent.FLAG_MUTABLE);
          Activities.owner.getActivity().startActivityForResult(Intent.createChooser(send, null, sender.getIntentSender()), Activities.code(id));
        } catch (RuntimeException error) { Activities.finish(id, null); }
      });
    } catch (Exception error) { Activities.main.post(() -> Activities.finish(id, null)); }
  }
}
