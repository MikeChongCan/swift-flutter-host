package dev.swift_host;

import android.content.Context;
import java.util.TimeZone;

/** Inject into this test process only. Exercise the same path as a new engine
 * attaching after a change. A null ID resumes following the phone. */
public final class ZoneProbe {
  private ZoneProbe() {}

  public static void select(Context context, String id) {
    TimeZone.setDefault(id == null ? null : TimeZone.getTimeZone(id));
    SystemTimeZone.prepare(context);
  }
}
