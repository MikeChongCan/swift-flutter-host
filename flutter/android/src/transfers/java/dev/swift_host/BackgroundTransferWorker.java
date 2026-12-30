package dev.swift_host;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.security.NetworkSecurityPolicy;
import androidx.annotation.Keep;
import androidx.annotation.NonNull;
import androidx.work.Worker;
import androidx.work.WorkerParameters;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.net.ConnectException;
import java.net.HttpURLConnection;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.net.UnknownHostException;
import java.nio.channels.FileLock;
import java.nio.channels.OverlappingFileLockException;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ForkJoinPool;
import javax.net.ssl.SSLPeerUnverifiedException;
import javax.net.ssl.SSLHandshakeException;

/** Runs with an Android application context even when Dart and Swift have not loaded. */
@Keep public final class BackgroundTransferWorker extends Worker {
  private static final int MAX_ATTEMPTS = 4;
  private static final ConcurrentHashMap<String, BackgroundTransferWorker> active = new ConcurrentHashMap<>();
  private volatile HttpURLConnection connection;
  private volatile boolean cancelled;

  public BackgroundTransferWorker(@NonNull Context context, @NonNull WorkerParameters parameters) {
    super(context, parameters);
  }

  @Override @NonNull public Result doWork() {
    BackgroundTransfers ledger = BackgroundTransfers.get(getApplicationContext());
    String key = getInputData().getString("job");
    if (key == null) {
      // The periodic check closes the transaction-to-enqueue interruption window.
      ledger.reconcile();
      return Result.success();
    }
    BackgroundTransfers.Job task = ledger.byKey(key);
    if (task == null) return Result.success();
    try (RandomAccessFile lockFile = new RandomAccessFile(ledger.file(task.id, ".lock"), "rw");
         FileLock lock = lockFile.getChannel().tryLock()) {
      if (lock == null) return Result.retry();
      return runLocked(ledger, key);
    } catch (OverlappingFileLockException overlap) {
      return Result.retry();
    } catch (Exception error) {
      BackgroundTransfers.report("worker", error);
      if (getRunAttemptCount() + 1 < MAX_ATTEMPTS) return Result.retry();
      ledger.fail(task, -3000);
      return Result.failure();
    }
  }

  private Result runLocked(BackgroundTransfers ledger, String key) throws Exception {
    BackgroundTransfers.Job task = ledger.byKey(key);
    if (task == null || isStopped()) return Result.success();
    if (task.state == BackgroundTransfers.PREPARED) {
      ledger.publish(key);
      return Result.success();
    }
    if (task.upload && task.state == BackgroundTransfers.RUNNING) {
      // claim records the ambiguous prior attempt, even with no network.
      ledger.claim(key);
      return Result.success();
    }
    if (getRunAttemptCount() >= MAX_ATTEMPTS) {
      ledger.fail(task, -1001);
      return Result.failure();
    }
    Network network = network(task);
    if (network == null) {
      if (getRunAttemptCount() + 1 < MAX_ATTEMPTS) return Result.retry();
      ledger.fail(task, -1009);
      return Result.failure();
    }
    JSONObject request = ledger.request(task);
    JSONObject previous = ledger.response(task);
    active.put(key, this);
    try {
      check();
      BackgroundTransfers.Job claimed = ledger.claim(key);
      if (claimed == null) return Result.success();
      File upload = task.upload ? ledger.file(task.id, ".upload") : null;
      File partial = ledger.file(task.id, ".part");
      if (upload != null && !upload.isFile()) throw new TransferHTTP.Refused(-1100, "missing staged upload");
      JSONObject response = TransferHTTP.transfer(request, upload, partial, previous, task.count, new TransferHTTP.Observer() {
        private long lastCount = -1;

        @Override public HttpURLConnection open(URL url) throws IOException {
          if ("http".equalsIgnoreCase(url.getProtocol())
              && !NetworkSecurityPolicy.getInstance().isCleartextTrafficPermitted(url.getHost())) {
            throw new TransferHTTP.Refused(-1022, "background cleartext is disabled");
          }
          connection = (HttpURLConnection) network.openConnection(url);
          try { check(); }
          catch (IOException error) { connection.disconnect(); throw error; }
          return connection;
        }

        @Override public void check() throws IOException { BackgroundTransferWorker.this.check(); }

        @Override public void progress(JSONObject received, long count, long expected) throws IOException, JSONException {
          if (upload != null && lastCount >= 0 && count < expected && count - lastCount < 256 * 1024) return;
          try { ledger.progress(task, received, count, expected); }
          catch (Exception error) { throw new IOException("cannot persist transfer progress", error); }
          lastCount = count;
        }
      });
      check();
      ledger.prepare(task, response, partial.length());
      ledger.publish(key);
      return Result.success();
    } catch (Exception error) {
      BackgroundTransfers.Job current = ledger.byKey(key);
      if (current == null) return Result.success();
      if (isStopped() || cancelled) {
        // A new WorkManager attempt will recover a prepared result or safe download.
        // An in-flight upload will be reported as ambiguous on its next claim.
        return Result.retry();
      }
      if (current.state == BackgroundTransfers.PREPARED) throw error;
      int code = errorCode(error);
      boolean retry = !task.upload && error instanceof IOException && !(error instanceof TransferHTTP.Refused)
          && !(error instanceof SSLPeerUnverifiedException) && !(error instanceof SSLHandshakeException);
      if (retry && getRunAttemptCount() + 1 < MAX_ATTEMPTS) return Result.retry();
      ledger.fail(task, code);
      BackgroundTransfers.report("transport", error);
      return Result.failure();
    } finally {
      connection = null;
      active.remove(key, this);
    }
  }

  private Network network(BackgroundTransfers.Job task) {
    ConnectivityManager manager = getApplicationContext().getSystemService(ConnectivityManager.class);
    if (manager == null) return null;
    Network network = getNetwork();
    if (network == null) network = manager.getActiveNetwork();
    if (network == null || !task.noCellular()) return network;
    NetworkCapabilities capabilities = manager.getNetworkCapabilities(network);
    // A VPN can conceal the underlying transports. An explicit no-cellular request needs a known link.
    return capabilities != null && (!capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
        && !capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) ? network : null;
  }

  private void check() throws IOException {
    if (isStopped() || cancelled || Thread.currentThread().isInterrupted()) {
      throw new IOException("background worker stopped");
    }
  }

  private static int errorCode(Exception error) {
    if (error instanceof TransferHTTP.Refused) return ((TransferHTTP.Refused) error).code;
    if (error instanceof SocketTimeoutException) return -1001;
    if (error instanceof UnknownHostException) return -1003;
    if (error instanceof ConnectException) return -1004;
    if (error instanceof SSLHandshakeException || error instanceof SSLPeerUnverifiedException) return -1200;
    if (error instanceof IOException) return -1005;
    return -3000;
  }

  static void stopTransport(String key) {
    BackgroundTransferWorker worker = active.get(key);
    if (worker != null) worker.abort();
  }

  @Override public void onStopped() { abort(); }

  private void abort() {
    cancelled = true;
    HttpURLConnection running = connection;
    if (running != null) ForkJoinPool.commonPool().execute(running::disconnect);
  }
}
