package dev.swift_host;

import android.content.Context;
import androidx.annotation.Keep;
import androidx.annotation.NonNull;
import androidx.concurrent.futures.CallbackToFutureAdapter;
import androidx.work.ListenableWorker;
import androidx.work.WorkerParameters;
import com.google.common.util.concurrent.ListenableFuture;

/** Keep the WorkManager attempt active until Swift explicitly finishes it. */
@Keep public final class BackgroundTaskWorker extends ListenableWorker {
  public BackgroundTaskWorker(@NonNull Context context, @NonNull WorkerParameters params) {
    super(context, params);
  }

  @Override @NonNull public ListenableFuture<Result> startWork() {
    return CallbackToFutureAdapter.getFuture(reply -> {
      TaskRuntime.start(this, reply);
      return "BGTaskScheduler " + getId();
    });
  }

  @Override public void onStopped() {
    TaskRuntime.stop(this);
  }
}
