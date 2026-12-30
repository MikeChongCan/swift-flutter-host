package dev.swift_host;

import java.time.Instant;
import java.time.ZoneId;
import java.util.Map;

final class NotificationRecurrenceTest {
  private static final ZoneId UTC = ZoneId.of("UTC");
  private static final ZoneId EAST = ZoneId.of("America/New_York");

  static long time(String date) { return Instant.parse(date).toEpochMilli(); }

  static void next(Map<String, Integer> fields, ZoneId zone, String after, String expected) {
    Long actual = NotificationRecurrence.nextDate(fields, zone, time(after));
    if (actual == null || actual != time(expected)) {
      throw new AssertionError(fields + " after " + after + ": expected " + expected +
          ", got " + (actual == null ? "no date" : Instant.ofEpochMilli(actual)));
    }
  }

  public static void main(String[] args) {
    if (NotificationRecurrence.nextInterval(30_000, 60_000, 210_121) != 270_000) throw new AssertionError("lost interval phase");
    next(Map.of("hour", 8, "minute", 30), UTC, "2026-12-01T08:30:00Z", "2026-12-02T08:30:00Z");
    next(Map.of("minute", 14), UTC, "2026-02-01T12:14:10Z", "2026-02-01T13:14:00Z");
    next(Map.of("weekday", 1), UTC, "2026-02-01T12:14:10Z", "2026-02-08T00:00:00Z");
    next(Map.of("day", 31, "hour", 9), UTC, "2026-02-01T12:14:10Z", "2026-03-01T00:00:00Z");
    next(Map.of("month", 2, "day", 29, "hour", 9), UTC, "2026-02-01T12:14:10Z", "2026-03-01T00:00:00Z");
    next(Map.of("month", 2), UTC, "2026-02-01T12:14:10Z", "2027-02-01T00:00:00Z");
    next(Map.of("month", 2, "hour", 9), UTC, "2026-02-01T12:14:10Z", "2027-02-01T09:00:00Z");
    next(Map.of("day", 1, "minute", 14), UTC, "2026-02-01T12:14:10Z", "2026-03-01T00:14:00Z");
    next(Map.of("hour", 12, "second", 11), UTC, "2026-02-01T12:14:10Z", "2026-02-02T12:00:11Z");
    next(Map.of("weekday", 2, "weekdayOrdinal", 2), UTC, "2026-02-10T00:00:00Z", "2026-03-09T00:00:00Z");
    next(Map.of("hour", 2, "minute", 30), EAST, "2026-03-07T07:31:00Z", "2026-03-08T07:00:00Z");
    next(Map.of("hour", 1, "minute", 30), EAST, "2026-11-01T05:31:00Z", "2026-11-02T06:30:00Z");
    System.out.println("Notification recurrence passed 13 checks");
  }
}
