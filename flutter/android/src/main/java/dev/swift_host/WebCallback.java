package dev.swift_host;

import android.app.Activity;
import android.os.Bundle;

/** The application declares its own scheme or verified HTTPS filter on this activity. */
public final class WebCallback extends Activity {
  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    WebTab.redirect(getIntent().getData());
    finish();
  }
}
