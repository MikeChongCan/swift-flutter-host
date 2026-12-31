package dev.swift_host;

import android.content.Context;
import android.util.Log;
import androidx.annotation.Keep;
import androidx.work.Constraints;
import androidx.work.Data;
import androidx.work.ExistingWorkPolicy;
import androidx.work.NetworkType;
import androidx.work.OneTimeWorkRequest;
import androidx.work.WorkInfo;
import androidx.work.WorkManager;
import androidx.work.WorkQuery;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

/** BGTaskScheduler's pending requests live in WorkManager. Only the Swift
 * launch registration and active attempts belong to this process. */
@Keep final class BackgroundTasks {
  private static final String GROUP = "dev.swift_host.background";
  private static final String METADATA = GROUP + ".request=";
  private static final String SLOT = GROUP + ".slot=";
  private static final byte OK = 0, UNAVAILABLE = 1, TOO_MANY = 2, NOT_PERMITTED = 3;

  private BackgroundTasks() {}

  private static native boolean register();

  static void attach(Context context) {
    if (!register()) throw new IllegalStateException("BGTaskScheduler registration failed");
    SwiftHostPlugin.taskSelection = TaskRuntime::select;
  }

  /** A null identifier expires one attempt. The native function only queues the Swift handler. */
  static native boolean event(long token, byte[] identifier, boolean processing);

  /** Called from Swift on the submitting thread, including app-owned dispatch queues. */
  static byte[] call(int operation, byte[] bytes) {
    try {
      String value = bytes == null ? "" : new String(bytes, StandardCharsets.UTF_8);
      switch (operation) {
        case 0:
          return new byte[] {TaskRuntime.canAttach(Long.parseLong(value)) ? OK : UNAVAILABLE};
        case 5:
          JSONObject reply = new JSONObject(value);
          TaskRuntime.complete(Long.parseLong(reply.getString("token")), reply.getBoolean("success"));
          return new byte[] {OK};
        case 6:
          TaskRuntime.expired(Long.parseLong(value));
          return new byte[] {OK};
        default:
          return scheduled(operation, value);
      }
    } catch (Exception error) {
      if (error instanceof InterruptedException) Thread.currentThread().interrupt();
      Log.e("SwiftHost", "BGTaskScheduler operation " + operation + " failed", error);
      return new byte[] {UNAVAILABLE};
    }
  }

  private static final class Pending {
    final UUID id;
    final String slot;
    final JSONObject request;

    Pending(WorkInfo info) throws JSONException {
      id = info.getId();
      String key = null, json = null;
      for (String tag : info.getTags()) {
        if (tag.startsWith(SLOT)) key = tag.substring(SLOT.length());
        if (tag.startsWith(METADATA)) json = tag.substring(METADATA.length());
      }
      if (key == null || json == null) throw new JSONException("Missing background request metadata");
      slot = key;
      request = new JSONObject(json);
    }
  }

  // Serialize limits and replacements. Completions must never have to wait for the database.
  private static synchronized byte[] scheduled(int operation, String value) throws Exception {
    WorkManager manager = WorkManager.getInstance(SystemServices.context);
    WorkQuery query = WorkQuery.Builder.fromTags(Collections.singletonList(GROUP))
        .addStates(Arrays.asList(WorkInfo.State.ENQUEUED, WorkInfo.State.BLOCKED)).build();
    List<Pending> pending = new ArrayList<>();
    for (WorkInfo work : manager.getWorkInfos(query).get(2, TimeUnit.SECONDS)) pending.add(new Pending(work));
    switch (operation) {
      case 1:
        return new byte[] {submit(manager, pending, new JSONObject(value))};
      case 2:
        JSONArray requests = new JSONArray();
        for (Pending job : pending) requests.put(job.request);
        return requests.toString().getBytes(StandardCharsets.UTF_8);
      case 3:
      case 4:
        for (Pending job : pending) {
          if (operation == 4 || job.request.getString("identifier").equals(value)) {
            manager.cancelWorkById(job.id).getResult().get(2, TimeUnit.SECONDS);
          }
        }
        return new byte[] {OK};
      default:
        return new byte[] {NOT_PERMITTED};
    }
  }

  private static byte submit(WorkManager manager, List<Pending> pending, JSONObject request) throws Exception {
    String identifier = request.getString("identifier");
    boolean processing = request.getBoolean("processing");
    if (identifier.isEmpty()) return NOT_PERMITTED;
    // Only replace queued work. A running handler may submit its own successor.
    String slot = null;
    int count = 0;
    for (Pending job : pending) {
      if (job.request.getString("identifier").equals(identifier)) slot = job.slot;
      else if (job.request.getBoolean("processing") == processing) count++;
    }
    if (count >= (processing ? 10 : 1)) return TOO_MANY;
    if (slot == null) slot = UUID.randomUUID().toString();

    long delay = 0;
    if (!request.isNull("earliest")) {
      double milliseconds = request.getDouble("earliest") * 1000;
      if (!Double.isFinite(milliseconds) || milliseconds >= Long.MAX_VALUE) return NOT_PERMITTED;
      delay = (long)Math.max(0, Math.ceil(milliseconds) - System.currentTimeMillis());
    }
    Constraints constraints = new Constraints.Builder()
        .setRequiredNetworkType(request.getBoolean("network") ? NetworkType.CONNECTED : NetworkType.NOT_REQUIRED)
        .setRequiresCharging(request.getBoolean("power")).build();
    Data input = new Data.Builder().putString("identifier", identifier).putBoolean("processing", processing).build();
    OneTimeWorkRequest task = new OneTimeWorkRequest.Builder(BackgroundTaskWorker.class)
        .setInputData(input).setInitialDelay(delay, TimeUnit.MILLISECONDS).setConstraints(constraints)
        .addTag(GROUP).addTag(SLOT + slot).addTag(METADATA + request).build();
    manager.enqueueUniqueWork(SLOT + slot, ExistingWorkPolicy.REPLACE, task).getResult().get(2, TimeUnit.SECONDS);
    return OK;
  }
}
