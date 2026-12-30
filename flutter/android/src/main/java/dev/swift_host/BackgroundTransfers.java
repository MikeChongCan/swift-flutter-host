package dev.swift_host;

import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.util.Log;
import androidx.annotation.Keep;
import androidx.work.BackoffPolicy;
import androidx.work.Constraints;
import androidx.work.Data;
import androidx.work.ExistingPeriodicWorkPolicy;
import androidx.work.ExistingWorkPolicy;
import androidx.work.NetworkType;
import androidx.work.OneTimeWorkRequest;
import androidx.work.PeriodicWorkRequest;
import androidx.work.WorkManager;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** The app-private ledger. Only WorkManager job IDs leave this directory. */
@Keep final class BackgroundTransfers {
  static final int SUSPENDED = 0, QUEUED = 1, RUNNING = 2, PREPARED = 3, COMPLETE = 4;
  private static final int CANCELLED = -999, RETRY_UNSAFE = -1005, STORE_FAILED = -3000;
  private static final int NO_CELLULAR = 1, DISCRETIONARY = 2;
  private static final String RECONCILE = "swift-host-urlsession-reconcile";
  private static final String KEY = "swift-host-urlsession-metadata-v1";
  private static final String[] TASK_COLUMNS = {
    "id", "session", "generation", "upload", "flags", "state", "job", "request", "response",
    "count", "expected", "error"
  };

  private static volatile BackgroundTransfers instance;
  final File directory;
  private final SQLiteOpenHelper ledger;
  private final Context context;
  private volatile SecretKey secret;
  private boolean reconcilerRegistered;

  private BackgroundTransfers(Context context) {
    this.context = context.getApplicationContext();
    directory = new File(this.context.getNoBackupFilesDir(), "urlsession");
    if (!directory.isDirectory() && !directory.mkdirs()) {
      throw new IllegalStateException("Cannot create the background transfer folder");
    }
    String path = new File(directory, "ledger.db").getAbsolutePath();
    ledger = new SQLiteOpenHelper(this.context, path, null, 1) {
      @Override public void onConfigure(SQLiteDatabase database) {
        database.execSQL("PRAGMA synchronous=FULL");
      }

      @Override public void onCreate(SQLiteDatabase database) {
        database.execSQL("CREATE TABLE sessions (name TEXT PRIMARY KEY, generation INTEGER NOT NULL)");
        database.execSQL("CREATE TABLE tasks (id INTEGER PRIMARY KEY AUTOINCREMENT, session TEXT NOT NULL, "
            + "generation INTEGER NOT NULL, upload INTEGER NOT NULL, flags INTEGER NOT NULL, state INTEGER NOT NULL, "
            + "job TEXT UNIQUE, request BLOB NOT NULL, response BLOB, count INTEGER NOT NULL DEFAULT 0, "
            + "expected INTEGER NOT NULL DEFAULT -1, error INTEGER NOT NULL DEFAULT 0)");
        database.execSQL("CREATE INDEX task_session ON tasks(session, generation, id)");
      }
      @Override public void onUpgrade(SQLiteDatabase database, int old, int next) {
        throw new IllegalStateException("No migration for background transfer ledger");
      }
    };
    ledger.setWriteAheadLoggingEnabled(true);
  }

  static synchronized BackgroundTransfers get(Context context) {
    if (instance == null) instance = new BackgroundTransfers(context);
    return instance;
  }

  static void attach(Context context) {
    // Some native clients use the plugin without linking the HostNet product.
    try {
      if (!register()) {
        Log.w("swift_host", "Background URLSession could not register its Android bridge");
        return;
      }
    } catch (UnsatisfiedLinkError olderNativeClient) {
      return;
    }
    BackgroundTransfers service = get(context);
    var executor = Executors.newSingleThreadExecutor();
    executor.execute(() -> {
      try { service.reconcile(); }
      catch (Exception error) { report("reconcile", error); }
    });
    executor.shutdown();
  }

  private static native boolean register();

  @Keep private static byte[] exchange(byte[] input) {
    JSONObject result;
    try {
      JSONObject command = new JSONObject(new String(input, StandardCharsets.UTF_8));
      result = instance == null ? new JSONObject().put("error", STORE_FAILED) : instance.handle(command);
    } catch (Exception error) {
      report("ledger request", error);
      int code = error instanceof TransferHTTP.Refused ? ((TransferHTTP.Refused) error).code : STORE_FAILED;
      result = new JSONObject();
      try { result.put("error", code); }
      catch (JSONException invalidConstant) { throw new AssertionError(invalidConstant); }
    }
    return result.toString().getBytes(StandardCharsets.UTF_8);
  }

  private JSONObject handle(JSONObject command) throws Exception {
    String op = command.getString("op");
    String session = command.getString("session");
    if (session.isEmpty() || session.getBytes(StandardCharsets.UTF_8).length > 512) {
      throw new TransferHTTP.Refused(-1000, "invalid background session identifier");
    }
    JSONObject result = new JSONObject();
    if (op.equals("attach")) return result.put("generation", attachSession(session));
    long generation = command.getLong("generation");
    if (op.equals("create")) {
      return result.put("task", snapshot(create(session, generation, command.getJSONObject("request"))));
    }
    if (op.equals("list")) {
      JSONArray tasks = new JSONArray();
      String[] parameters = {session, Long.toString(generation), Long.toString(command.optLong("id", 0))};
      for (Job task : tasks("session=? AND generation=? AND id>?", parameters, "64")) {
        tasks.put(snapshot(task));
      }
      return result.put("tasks", tasks);
    }
    if (op.equals("invalidate")) {
      invalidate(session, generation);
      return result;
    }

    Job task = task("id=? AND session=? AND generation=?",
        Long.toString(command.getLong("id")), session, Long.toString(generation));
    if (task == null) return result;
    switch (op) {
      case "snapshot": return result.put("task", snapshot(task));
      case "resume": resume(task); break;
      case "suspend": stop(task, false); break;
      case "cancel": stop(task, true); break;
      case "ack": acknowledge(task); break;
      default: throw new IllegalArgumentException("unknown background transfer operation");
    }
    return result;
  }

  private long attachSession(String session) {
    SQLiteDatabase db = ledger.getWritableDatabase();
    try (Transaction transaction = new Transaction(db)) {
      long generation = sessionGeneration(db, session);
      if (generation == 0) {
        ContentValues row = new ContentValues();
        row.put("name", session);
        row.put("generation", ++generation);
        db.insertOrThrow("sessions", null, row);
      }
      transaction.commit();
      return generation;
    }
  }

  private static long sessionGeneration(SQLiteDatabase db, String session) {
    try (Cursor cursor = db.query("sessions", new String[]{"generation"}, "name=?",
        new String[]{session}, null, null, null)) {
      return cursor.moveToFirst() ? cursor.getLong(0) : 0;
    }
  }

  private Job create(String session, long generation, JSONObject request) throws Exception {
    boolean upload = request.has("file");
    TransferHTTP.validate(request, upload);
    ContentValues row = new ContentValues();
    row.put("session", session); row.put("generation", generation); row.put("upload", upload);
    row.put("state", SUSPENDED);
    row.put("flags", (request.getBoolean("allowsCellular") ? 0 : NO_CELLULAR)
                    | (request.getBoolean("discretionary") ? DISCRETIONARY : 0));
    row.put("request", seal(request, "request"));
    SQLiteDatabase db = ledger.getWritableDatabase();
    try (Transaction transaction = new Transaction(db)) {
      if (sessionGeneration(db, session) != generation) {
        throw new TransferHTTP.Refused(CANCELLED, "background session was invalidated");
      }
      long id = db.insertOrThrow("tasks", null, row);
      Job task = task("id=?", Long.toString(id));
      transaction.commit();
      return task;
    }
  }

  private void resume(Job task) throws Exception {
    if (task.state != SUSPENDED) return;
    File temporary = null;
    boolean queued = false;
    try {
      // Persist recovery work before we can leave a queued row without its own job.
      registerReconciler();
      if (task.upload && !file(task.id, ".upload").isFile()) {
        JSONObject request = request(task);
        temporary = file(task.id, ".stage-" + UUID.randomUUID());
        stage(new File(request.getString("file")), temporary);
      }
      SQLiteDatabase db = ledger.getWritableDatabase();
      try (Transaction transaction = new Transaction(db)) {
        Job current = task("id=?", Long.toString(task.id));
        if (current == null || current.state != SUSPENDED) return;
        ContentValues row = new ContentValues();
        row.put("state", QUEUED);
        row.put("job", UUID.randomUUID().toString());
        if (temporary != null) {
          if (!temporary.renameTo(file(task.id, ".upload"))) throw new IOException("upload staging rename failed");
          syncDirectory();
          row.put("expected", file(task.id, ".upload").length());
        }
        update(db, current.id, row);
        transaction.commit();
        queued = true;
      }
    } catch (Exception failure) {
      int code = failure instanceof TransferHTTP.Refused ? ((TransferHTTP.Refused) failure).code : STORE_FAILED;
      ContentValues failed = terminal(code);
      ledger.getWritableDatabase().update("tasks", failed, "id=? AND state=?",
          new String[]{Long.toString(task.id), Integer.toString(SUSPENDED)});
      report("stage", failure);
    } finally {
      if (temporary != null) temporary.delete();
    }
    if (queued) {
      try { enqueue(task("id=?", Long.toString(task.id))); }
      catch (RuntimeException error) { report("enqueue; reconciliation will retry", error); }
    }
  }

  private static void stage(File input, File output) throws IOException {
    if (!input.isFile()) throw new TransferHTTP.Refused(-1100, "background upload source is missing");
    if (input.length() > TransferHTTP.LIMIT) throw new TransferHTTP.Refused(-1103, "background upload exceeds byte limit");
    try (FileInputStream in = new FileInputStream(input); FileOutputStream out = new FileOutputStream(output)) {
      byte[] buffer = new byte[64 * 1024];
      long bytes = 0;
      for (int count; (count = in.read(buffer)) != -1;) {
        bytes += count;
        if (bytes > TransferHTTP.LIMIT) throw new TransferHTTP.Refused(-1103, "background upload exceeds byte limit");
        out.write(buffer, 0, count);
      }
      out.getFD().sync();
    }
  }

  private void stop(Job supplied, boolean cancelling) {
    SQLiteDatabase db = ledger.getWritableDatabase();
    Job stopped;
    try (Transaction transaction = new Transaction(db)) {
      stopped = task("id=?", Long.toString(supplied.id));
      if (stopped == null || stopped.state == COMPLETE || (!cancelling && stopped.state == SUSPENDED)) return;
      boolean ambiguous = stopped.upload && stopped.state == RUNNING;
      ContentValues row;
      if (cancelling || ambiguous) {
        row = terminal(cancelling ? CANCELLED : RETRY_UNSAFE);
      } else {
        row = new ContentValues();
        row.put("state", SUSPENDED);
        row.putNull("job");
      }
      // A prepared result can survive suspension and needs no second HTTP request.
      if (!cancelling && stopped.state == PREPARED) return;
      update(db, stopped.id, row);
      transaction.commit();
    }
    stopWork(stopped);
    if (cancelling || (stopped.upload && stopped.state == RUNNING)) cleanupTransfer(stopped.id);
  }

  private void invalidate(String session, long generation) {
    SQLiteDatabase db = ledger.getWritableDatabase();
    List<Job> stopped;
    try (Transaction transaction = new Transaction(db)) {
      if (sessionGeneration(db, session) != generation) return;
      ContentValues next = new ContentValues();
      next.put("generation", generation + 1);
      db.update("sessions", next, "name=?", new String[]{session});
      String where = "session=? AND generation=?";
      String[] parameters = new String[]{session, Long.toString(generation)};
      stopped = tasks(where, parameters);
      // A sign-out also retires successful results which have not been delivered yet.
      db.update("tasks", terminal(CANCELLED), where, parameters);
      transaction.commit();
    }
    for (Job task : stopped) {
      stopWork(task);
      cleanupTransfer(task.id);
    }
  }

  private void stopWork(Job task) {
    if (task.job == null) return;
    BackgroundTransferWorker.stopTransport(task.job);
    try { WorkManager.getInstance(context).cancelUniqueWork(workName(task.job)); }
    catch (RuntimeException error) { report("stop work after cancellation", error); }
  }

  void reconcile() {
    for (Job job : tasks("state IN (1,2,3)")) enqueue(job);
    // Remove files left if a process died after the final row was acknowledged.
    File[] files = directory.listFiles();
    if (files == null) return;
    for (File file : files) {
      String[] parts = file.getName().split("\\.", 2);
      if (parts.length == 2 && parts[0].matches("[0-9]+")
          && (task("id=?", parts[0]) == null || ((parts[1].startsWith("stage-") || parts[1].startsWith("delivery-"))
              && file.lastModified() < System.currentTimeMillis() - TimeUnit.DAYS.toMillis(1)))) {
        file.delete();
      }
    }
  }

  private synchronized void registerReconciler() throws Exception {
    if (reconcilerRegistered) return;
    PeriodicWorkRequest request = new PeriodicWorkRequest.Builder(BackgroundTransferWorker.class, 15, TimeUnit.MINUTES)
        .build();
    WorkManager.getInstance(context)
        .enqueueUniquePeriodicWork(RECONCILE, ExistingPeriodicWorkPolicy.KEEP, request)
        .getResult().get();
    reconcilerRegistered = true;
  }

  private static String workName(String job) { return "swift-host-urlsession-" + job; }

  private void enqueue(Job task) {
    if (task == null || task.job == null) return;
    Constraints.Builder constraints = new Constraints.Builder().setRequiresBatteryNotLow(true)
        .setRequiredNetworkType(task.noCellular() || task.discretionary() ? NetworkType.UNMETERED : NetworkType.CONNECTED);
    if (task.discretionary()) constraints.setRequiresCharging(true);
    OneTimeWorkRequest request = new OneTimeWorkRequest.Builder(BackgroundTransferWorker.class)
        .setInputData(new Data.Builder().putString("job", task.job).build())
        .setConstraints(constraints.build())
        .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.SECONDS)
        .build();
    WorkManager.getInstance(context).enqueueUniqueWork(workName(task.job), ExistingWorkPolicy.KEEP, request);
  }

  Job claim(String key) {
    SQLiteDatabase db = ledger.getWritableDatabase();
    try (Transaction transaction = new Transaction(db)) {
      Job job = byKey(key);
      if (job == null || job.state == PREPARED) return job;
      if (job.upload && job.state == RUNNING) {
        update(db, job.id, terminal(RETRY_UNSAFE));
        transaction.commit();
        cleanupTransfer(job.id);
        return null;
      }
      if (job.state != QUEUED && job.state != RUNNING) return null;
      ContentValues row = new ContentValues();
      row.put("state", RUNNING);
      update(db, job.id, row);
      transaction.commit();
      return job;
    }
  }

  Job byKey(String key) { return task("job=?", key); }

  void progress(Job job, JSONObject response, long count, long expected) throws Exception {
    ContentValues row = new ContentValues();
    if (response != null) row.put("response", seal(response, "response"));
    row.put("count", count);
    row.put("expected", expected);
    if (!updateRunning(job, row)) throw new IOException("background transfer was stopped");
  }

  void prepare(Job job, JSONObject response, long count) throws Exception {
    ContentValues row = new ContentValues();
    row.put("response", seal(response, "response"));
    row.put("state", PREPARED);
    if (!job.upload) row.put("count", count);
    if (!updateRunning(job, row)) throw new IOException("background transfer was stopped");
  }

  void publish(String key) throws IOException {
    SQLiteDatabase db = ledger.getWritableDatabase();
    try (Transaction transaction = new Transaction(db)) {
      Job job = byKey(key);
      if (job == null || job.state != PREPARED) return;
      File ready = file(job.id, ".ready");
      if (!ready.isFile() && !file(job.id, ".part").renameTo(ready)) {
        throw new IOException("background transfer result rename failed");
      }
      syncDirectory();
      ContentValues terminal = new ContentValues();
      terminal.put("state", COMPLETE);
      terminal.put("error", 0);
      terminal.putNull("job");
      update(db, job.id, terminal);
      transaction.commit();
      file(job.id, ".upload").delete();
    }
  }

  void fail(Job job, int error) {
    int changed = ledger.getWritableDatabase().update("tasks", terminal(error), "id=? AND job=?",
        new String[]{Long.toString(job.id), job.job});
    if (changed > 0) cleanupTransfer(job.id);
  }

  private static ContentValues terminal(int error) {
    ContentValues row = new ContentValues();
    row.put("state", COMPLETE);
    row.put("error", error);
    row.putNull("job");
    row.putNull("response");
    return row;
  }

  private boolean updateRunning(Job job, ContentValues row) {
    return ledger.getWritableDatabase().update("tasks", row, "id=? AND job=? AND state=?",
      new String[]{Long.toString(job.id), job.job, Integer.toString(RUNNING)}) == 1;
  }

  private static void update(SQLiteDatabase db, long id, ContentValues row) {
    db.update("tasks", row, "id=?", new String[]{Long.toString(id)});
  }

  private void acknowledge(Job task) {
    if (task.state != COMPLETE) return;
    ledger.getWritableDatabase().delete("tasks", "id=? AND state=?",
        new String[]{Long.toString(task.id), Integer.toString(COMPLETE)});
    cleanupTransfer(task.id);
  }

  private void cleanupTransfer(long id) {
    file(id, ".part").delete();
    file(id, ".upload").delete();
    file(id, ".ready").delete();
  }

  File file(long id, String suffix) { return new File(directory, id + suffix); }

  private void syncDirectory() throws IOException {
    try {
      FileDescriptor descriptor = Os.open(directory.getAbsolutePath(), OsConstants.O_RDONLY | OsConstants.O_DIRECTORY, 0);
      try { Os.fsync(descriptor); }
      finally { Os.close(descriptor); }
    } catch (ErrnoException error) { throw new IOException("background transfer directory sync failed", error); }
  }

  private Job task(String where, String... args) {
    try (Cursor cursor = ledger.getReadableDatabase().query("tasks", TASK_COLUMNS, where, args, null, null, null, "1")) {
      return cursor.moveToFirst() ? read(cursor) : null;
    }
  }

  private List<Job> tasks(String where, String... args) {
    return tasks(where, args, null);
  }

  private List<Job> tasks(String where, String[] args, String limit) {
    List<Job> found = new ArrayList<>();
    try (Cursor cursor = ledger.getReadableDatabase().query("tasks", TASK_COLUMNS, where, args, null, null, "id", limit)) {
      while (cursor.moveToNext()) found.add(read(cursor));
    }
    return found;
  }

  private static Job read(Cursor cursor) {
    return new Job(cursor.getLong(0), cursor.getString(1), cursor.getLong(2), cursor.getInt(3) != 0,
        cursor.getInt(4), cursor.getInt(5), cursor.getString(6), cursor.getBlob(7), cursor.getBlob(8),
        cursor.getLong(9), cursor.getLong(10), cursor.getInt(11));
  }

  private JSONObject snapshot(Job task) throws Exception {
    JSONObject original = request(task);
    original.remove("file");
    return new JSONObject().put("id", task.id).put("state", task.state).put("upload", task.upload)
        .put("request", original).put("response", response(task))
        .put("count", task.count).put("expected", task.expected).put("error", task.error)
        .put("file", task.state == COMPLETE && task.error == 0 ? file(task.id, ".ready").getAbsolutePath() : null);
  }

  JSONObject request(Job task) throws Exception { return open(task.request, "request"); }
  JSONObject response(Job task) throws Exception { return open(task.response, "response"); }

  static final class Job {
    final long id;
    final String session;
    final long generation;
    final boolean upload;
    final int flags, state;
    final String job;
    final byte[] request, response;
    final long count, expected;
    final int error;
    Job(long id, String session, long generation, boolean upload, int flags, int state, String job,
        byte[] request, byte[] response, long count, long expected, int error) {
      this.id = id; this.session = session; this.generation = generation; this.upload = upload;
      this.flags = flags; this.state = state; this.job = job; this.request = request; this.response = response;
      this.count = count; this.expected = expected; this.error = error;
    }
    boolean noCellular() { return (flags & NO_CELLULAR) != 0; }
    boolean discretionary() { return (flags & DISCRETIONARY) != 0; }
  }

  private static final class Transaction implements AutoCloseable {
    private final SQLiteDatabase database;
    Transaction(SQLiteDatabase database) {
      this.database = database;
      database.beginTransactionNonExclusive();
    }
    void commit() { database.setTransactionSuccessful(); }
    @Override public void close() { database.endTransaction(); }
  }

  private synchronized SecretKey key() throws Exception {
    if (secret != null) return secret;
    KeyStore store = KeyStore.getInstance("AndroidKeyStore");
    store.load(null);
    if (store.containsAlias(KEY)) return secret = (SecretKey) store.getKey(KEY, null);
    KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
    generator.init(new KeyGenParameterSpec.Builder(KEY, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
        .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
        .build());
    return secret = generator.generateKey();
  }

  private byte[] seal(JSONObject data, String domain) throws Exception {
    Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
    cipher.init(Cipher.ENCRYPT_MODE, key());
    cipher.updateAAD(domain.getBytes(StandardCharsets.UTF_8));
    byte[] encrypted = cipher.doFinal(data.toString().getBytes(StandardCharsets.UTF_8));
    byte[] iv = cipher.getIV();
    if (iv.length != 12) throw new IOException("invalid background metadata nonce");
    byte[] combined = Arrays.copyOf(iv, iv.length + encrypted.length);
    System.arraycopy(encrypted, 0, combined, iv.length, encrypted.length);
    return combined;
  }

  private JSONObject open(byte[] data, String domain) throws Exception {
    if (data == null) return null;
    if (data.length < 28) throw new IOException("invalid background metadata envelope");
    Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
    cipher.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(128, data, 0, 12));
    cipher.updateAAD(domain.getBytes(StandardCharsets.UTF_8));
    return new JSONObject(new String(cipher.doFinal(data, 12, data.length - 12), StandardCharsets.UTF_8));
  }

  static void report(String action, Exception error) {
    // Exception messages can contain credentials or a private file path.
    String detail = error instanceof TransferHTTP.Refused ? error.getMessage() : error.getClass().getSimpleName();
    Log.w("swift_host", "Background URLSession " + action + " failed (" + detail + ")");
  }
}
