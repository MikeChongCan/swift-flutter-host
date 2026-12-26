package dev.swift_host;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** An alarm for a notification, or something after which the alarms must be set again: a restart, an update of the app, another time zone. */
public final class NotificationReceiver extends BroadcastReceiver {
  @Override
  public void onReceive(Context context, Intent intent) {
    Notifications.refresh(context.getApplicationContext());
  }
}
