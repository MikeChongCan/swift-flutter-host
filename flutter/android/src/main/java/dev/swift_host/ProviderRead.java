package dev.swift_host;

import android.content.ContentResolver;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.net.Uri;
import android.os.CancellationSignal;
import android.util.Log;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.StandardOpenOption;
import java.util.Set;
import java.util.concurrent.Callable;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.FutureTask;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/** One private batch per request. A provider may ignore cancellation, even in open or close.
 * Never wait for it on the UI thread, the timer or the local cleanup thread. */
class ProviderRead<T> {
  private static ThreadPoolExecutor pool() {
    return new ThreadPoolExecutor(0, 4, 30, TimeUnit.SECONDS, new SynchronousQueue<>());
  }

  private static final ExecutorService readers = pool();
  private static final ExecutorService interrupts = pool();
  private static final ExecutorService cleanup = Executors.newSingleThreadExecutor();
  private static final ScheduledThreadPoolExecutor clock = new ScheduledThreadPoolExecutor(1);
  static { clock.setRemoveOnCancelPolicy(true); }

  // File writes do not refresh the enclosing directory's modification time.
  private static final Set<File> batches = ConcurrentHashMap.newKeySet();
  static boolean copying(File batch) { return batches.contains(batch); }

  private final long idle;
  private final CancellationSignal signal = new CancellationSignal();
  private final AtomicReference<InputStream> source = new AtomicReference<>();
  private final CompletableFuture<T> result = new CompletableFuture<>();
  private FutureTask<Void> task;
  private ScheduledFuture<?> alarm;
  private long deadline;
  private volatile boolean ended;

  // Only local file operations hold this lock. Late opens cannot recreate a discarded file.
  private final Object files = new Object();
  private File partial;
  private OutputStream destination;

  ProviderRead() { this(60_000); }
  ProviderRead(long idleMillis) { idle = TimeUnit.MILLISECONDS.toNanos(idleMillis); }

  CompletableFuture<T> start(Callable<T> work) {
    task = new FutureTask<>(() -> {
      try {
        T value = work.call();
        if (value != null) releaseBatch();
        progress();
        finish(value);
      } catch (Exception error) {
        if (!ended) Log.w("SwiftHost", "Cannot read selection: " + error.getClass().getSimpleName());
        finish(null);
      }
    }, null);
    deadline = System.nanoTime() + idle;
    alarm = clock.schedule(this::check, idle, TimeUnit.NANOSECONDS);
    try {
      readers.execute(task);
    } catch (RejectedExecutionException busy) {
      Log.w("SwiftHost", "All document readers are busy");
      finish(null);
    }
    return result;
  }

  // At most one alarm, even while reading a large file in small chunks.
  private synchronized void check() {
    if (ended) return;
    long remaining = deadline - System.nanoTime();
    if (remaining > 0) {
      alarm = clock.schedule(this::check, remaining, TimeUnit.NANOSECONDS);
      return;
    }
    Log.w("SwiftHost", "Document provider stopped responding");
    cancel();
  }

  synchronized void progress() throws IOException {
    long now = System.nanoTime();
    if (ended || deadline - now <= 0) throw new IOException("Provider read expired");
    deadline = now + idle;
  }

  private synchronized void finish(T value) {
    if (ended) return;
    ended = true;
    alarm.cancel(false);
    if (value != null) result.complete(value);
    else cleanup.execute(() -> {
      try { discard(); }
      finally { result.complete(null); }
    });
  }

  // A success queued on the main thread still belongs to the old window until delivery.
  synchronized void cancel() {
    if (ended) {
      cleanup.execute(this::discard);
      return;
    }
    finish(null);
    try {
      interrupts.execute(() -> {
        task.cancel(true);
        closeSource();
        try { signal.cancel(); }
        catch (RuntimeException error) { Log.w("SwiftHost", "Cannot cancel provider operation"); }
      });
    } catch (RejectedExecutionException busy) {
      Log.w("SwiftHost", "Provider cancellation is blocked");
    }
  }

  File batch() throws IOException {
    synchronized (files) {
      if (ended) throw new IOException();
      if (partial == null) {
        partial = Documents.newBatch();
        batches.add(partial);
      }
      return partial;
    }
  }

  private void releaseBatch() {
    synchronized (files) {
      if (partial == null || !copying(partial)) return;
      if (!partial.setLastModified(System.currentTimeMillis()))
        Log.w("SwiftHost", "Cannot refresh import cache date");
      batches.remove(partial);
    }
  }

  private void discard() {
    synchronized (files) {
      if (destination != null) {
        try { destination.close(); } catch (IOException | RuntimeException ignored) {}
        destination = null;
      }
      if (partial != null) {
        try {
          Documents.remove(partial);
          if (partial.exists()) Log.w("SwiftHost", "Import cleanup left a partial file");
        } catch (RuntimeException error) {
          Log.w("SwiftHost", "Cannot discard incomplete import");
        } finally {
          batches.remove(partial);
          partial = null;
        }
      }
    }
  }

  Cursor query(Uri uri, String[] columns) throws IOException {
    progress();
    Cursor cursor = resolver().query(uri, columns, null, null, null, signal);
    try {
      progress();
      return cursor;
    } catch (IOException expired) {
      if (cursor != null) cursor.close();
      throw expired;
    }
  }

  private static ContentResolver resolver() { return SystemServices.context.getContentResolver(); }

  InputStream open(Uri uri) throws IOException {
    AssetFileDescriptor asset = resolver().openAssetFileDescriptor(uri, "r", signal);
    if (asset == null) throw new IOException();
    try { return asset.createInputStream(); }
    catch (IOException | RuntimeException error) {
      asset.close();
      throw error;
    }
  }

  private void closeSource() {
    InputStream input = source.getAndSet(null);
    if (input != null) {
      try { input.close(); } catch (IOException | RuntimeException ignored) {
        // The provider can throw after EOF. Only the output close commits our copy.
      }
    }
  }

  void copy(Uri uri, File file) throws IOException, InterruptedException {
    if (!"content".equals(uri.getScheme())) throw new IOException();
    progress();
    InputStream input = open(uri);
    source.set(input);
    try {
      progress();
      synchronized (files) {
        if (ended) throw new IOException();
        destination = Files.newOutputStream(file.toPath(), StandardOpenOption.CREATE_NEW);
        if (partial == null) partial = file; // media has a caller-supplied private path
      }
      byte[] buffer = new byte[64 * 1024];
      for (;;) {
        int count = input.read(buffer);
        if (count < 0) break;
        if (count == 0) {
          if (ended) throw new IOException();
          Thread.sleep(5);
          continue;
        }
        progress();
        synchronized (files) {
          if (ended) throw new IOException();
          destination.write(buffer, 0, count);
        }
      }
      progress();
      synchronized (files) {
        if (ended) throw new IOException();
        destination.close();
        destination = null;
      }
    } finally {
      closeSource();
    }
  }
}
