package dev.swift_host;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/** The application declares its own scheme or verified HTTPS filter on this activity. */
public final class WebCallback extends Activity {
  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    if (state == null && (getIntent().getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0) {
      WebTab.redirect(getIntent().getData());
    }
    finish();
  }
}
