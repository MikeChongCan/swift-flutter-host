package dev.swift_host;

import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.zone.ZoneOffsetTransition;
import java.util.Map;

/** Computes the next occurrence in the alarm receiver, even if Flutter has never started. */
final class NotificationRecurrence {
  private NotificationRecurrence() {}

  static long nextInterval(long first, long interval, long now) {
    if (interval <= 0) throw new IllegalArgumentException("invalid repeat interval");
    if (now < first) return first;
    long elapsed = Math.subtractExact(now, first);
    long skips = Math.addExact(elapsed / interval, 1);
    return Math.addExact(first, Math.multiplyExact(skips, interval));
  }

  static Long nextDate(Map<String, Integer> fields, ZoneId zone, long after) {
    LocalDate day = Instant.ofEpochMilli(after).atZone(zone).toLocalDate();
    Integer year = fields.get("year"), month = fields.get("month"), monthDay = fields.get("day"), weekday = fields.get("weekday");
    Integer ordinal = fields.get("weekdayOrdinal");
    Integer hour = fields.get("hour"), minute = fields.get("minute"), second = fields.get("second");
    boolean hasTime = hour != null || minute != null || second != null;
    if (year != null && month == null) month = 1;
    boolean fixedDate = month != null || monthDay != null;
    if (year != null && year > day.getYear()) day = LocalDate.of(year, 1, 1);
    // A leap day on a particular weekday can be decades away. All date
    // and weekday combinations repeat over the Gregorian 400-year cycle.
    LocalDate end = day.plusYears(400);
    for (; day.isBefore(end); day = day.plusDays(1)) {
      if (year != null && day.getYear() > year + 1) break;
      if (weekday != null && weekday != day.getDayOfWeek().getValue() % 7 + 1) continue;
      if (ordinal != null) {
        int occurrence = ordinal > 0 ? 1 + (day.getDayOfMonth() - 1) / 7 : -1 - (day.lengthOfMonth() - day.getDayOfMonth()) / 7;
        if (ordinal != occurrence) continue;
      }
      if (monthDay != null && day.getDayOfMonth() == 1) {
        // Foundation's nextTime policy uses the start of the next valid month
        // if a day such as February 31 is missing.
        LocalDate prior = day.minusDays(1);
        if (monthDay > prior.getDayOfMonth() &&
            (year == null || year == prior.getYear()) && (month == null || month == prior.getMonthValue())) {
          long value = timestamp(day.atStartOfDay(), zone);
          if (value > after) return value;
        }
      }
      if (year != null && year != day.getYear()) continue;
      if (month != null && month != day.getMonthValue()) continue;
      if (monthDay != null && monthDay != day.getDayOfMonth()) continue;
      // A month alone chooses its first day. A weekday chooses its first
      // occurrence in that month unless the request gives an ordinal.
      if (month != null && monthDay == null && ordinal == null && day.getDayOfMonth() > (weekday == null ? 1 : 7)) continue;
      if (monthDay == null && weekday == null && !hasTime) {
        if (day.getDayOfMonth() != 1) continue;
        if (month == null && year != null && day.getMonthValue() != 1) continue;
      }
      int firstHour = hour == null ? 0 : hour;
      int lastHour = hour == null && !fixedDate && (minute != null || second != null) ? 23 : firstHour;
      int firstMinute = minute == null ? 0 : minute;
      int lastMinute = minute == null && hour == null && !fixedDate && second != null ? 59 : firstMinute;
      for (int h = firstHour; h <= lastHour; h++) {
        for (int m = firstMinute; m <= lastMinute; m++) {
          long value = timestamp(day.atTime(h, m, second == null ? 0 : second), zone);
          if (value > after) return value;
        }
      }
    }
    return null;
  }

  static long timestamp(LocalDateTime date, ZoneId zone) {
    ZoneOffsetTransition transition = zone.getRules().getTransition(date);
    if (transition != null && transition.isGap()) date = transition.getDateTimeAfter();
    // The first of two equal wall-clock values is used when the clock repeats.
    return date.atZone(zone).toInstant().toEpochMilli();
  }
}
