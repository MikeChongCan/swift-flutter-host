# Live system time formatting

`Text(.currentDate, format: ...)` supports `SystemFormatStyle` in regular SwiftUI views. Use `.offset(to:)` for a signed time difference, `.reference(to:)` for a localized relative or absolute date, `.timer(countingDownIn:)` or `.timer(countingUpIn:)` for a bounded interval, or `.stopwatch(startingAt:)` for elapsed time with fractional seconds.

```swift
let now = Date.now
let end = now.addingTimeInterval(300)

Text(.currentDate, format: .timer(countingDownIn: now..<end))
Text(.currentDate, format: .reference(to: end))
```

The text view asks the style for its next change and schedules a main-run-loop timer at that boundary. A bounded timer stops scheduling after its final value. The Flutter host services these timers through its existing timer bridge. The screen presents fractional updates at the available frame rate.

Styles use Foundation date, duration, and number formatters for calendar arithmetic and locale. On Android, date offsets count calendar components directly and use localized duration units for weeks through seconds. Months and years retain calendar quantities and use English unit names with a diagnostic in other locales. Offset updates calculate the next changed set of calendar fields. Widget and Live Activity scheduling is outside the host API.
