package dev.swift_host;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/**
 * The user has opened a notification or used one of its buttons. It shows nothing: it keeps the answer for the app and brings the app to the
 * front, as its icon does. Android lets an activity do that, but not a receiver.
 */
public final class NotificationActivity extends Activity {
  static final String NOTIFICATION = "notification", BUTTON = "button";

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    if (state == null && (getIntent().getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0) {
      Notifications.open(this, getIntent().getStringExtra(NOTIFICATION), getIntent().getStringExtra(BUTTON));
    }
    finish();
  }
}
