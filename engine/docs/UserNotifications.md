# UserNotifications

`import UserNotifications` off Apple platforms: **local** notifications. The code is in `SwiftUIUserNotifications`, which also builds on a Mac and is
tested there. `canImport(UserNotifications)` is true on Android, Linux and Windows for every package in the build.

| | What happens |
|---|---|
| Flutter backend, Android | Works, see below |
| Flutter backend, Windows; every other backend | Nothing is shown. The status is `denied`, `add` throws `notificationsNotAllowed`, and `UNUserNotificationCenter` is reported |

There: ask for the permission and read it, show at once, at a calendar date, or after a time interval, replace, cancel, list what is pending, clear
what is shown, categories with buttons, `willPresent` and `didReceive` of the delegate in both forms, `userInfo` with what a property
list can hold. `Int`, `Int64`, `Double` and `NSNumber` come back as what they were, other numbers as `Int64` or `Double`.

## Android

**The app's own manifest must have these two lines.** The plugin does not add them, because then every app would have them. Without one of them the log
says what is missing.

```xml
<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
<uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />
```

**Permission.** On Android 13 and later, `requestAuthorization` can open the prompt if the app declares `POST_NOTIFICATIONS` and targets API 33 or higher. Dismissing the prompt returns `false` and allows a retry. After a grant or an explicit denial, later calls read the current allowance. An older app target relies on Android's own notification prompt and cannot launch it through this method. On Android 9 through 12L, permission follows the app's notification switch in Android Settings. [Android version details](../../docs/android-versions.md)

When permission is denied, [`add` throws `notificationsNotAllowed`](https://developer.apple.com/documentation/usernotifications/unerror/code/notificationsnotallowed).
That request is absent from the pending list. If the user enables notifications in Settings, the app must submit any requests it still wants.
For requests accepted earlier, revoking permission suppresses delivery, including the foreground delegate, while permission is off.
Future occurrences stay scheduled. An occurrence processed while permission is off does not replay on a grant.

**Who shows it.** While the app is in front, `willPresent` decides. Else Android shows it, and neither Swift nor Dart has to run. A tap opens the app
and then calls `didReceive`, also if the app was closed. The response is stored until the app reads it. Set the delegate at launch.

**When.** Never early.

Before a scheduled `add` returns successfully, the host saves the request and sets Android alarms for the earliest due time.
All pending requests share the same wake-ups, including when there are more than 500. Android can still limit how many notifications it displays at once.

| | |
|---|---|
| Android 9 to 11 | On time |
| Android 12 and later | On time while the app's process is active, else up to ten minutes late. On 12 and 13 the phone must also have stayed awake since scheduling. If it slept in between or the clock was set, delivery can be up to ten minutes late even while the phone is awake. Later still while the phone sleeps deeply or saves battery |
| The app has `SCHEDULE_EXACT_ALARM` or `USE_EXACT_ALARM` | On time. Google Play restricts both, so name one only if your app needs it. It is used by itself; the user is never asked for it |

**What stays.** Notifications are set again after a restart of the phone, an update of the app and a change of the time zone, where a trigger without a
time zone of its own keeps its time on the clock. After "Force stop" in the settings they are set again when the app is opened. What was due
meanwhile is shown then. Another phone does not get them: they are not in the backup.

`UNTimeIntervalNotificationTrigger` repeats at intervals of 60 seconds or longer. A delayed delivery keeps the original interval phase. `UNCalendarNotificationTrigger` repeats with Gregorian or ISO 8601 year, month, day, weekday, weekday ordinal, hour, minute, and second components. A calendar repeat without a time zone follows the system clock. With a month and weekday but no ordinal, the first such weekday in the month matches. Android uses the first occurrence of a repeated wall time during a daylight-saving change. For a wall time in a spring gap it uses the start of the next valid time, including after a time zone change. Other recurrence calendars and components report an unsupported operation and return an error.

**The look.** The small icon is a bell. A drawable of the app named `swift_host_notification` replaces it: one colour on a transparent ground. The two
channels in Android's settings are named by the strings `swift_host_notifications` and `swift_host_notifications_silent`, which an app may
translate.

## Different from Apple's

- **Every button opens the app**, also one without `.foreground`; that is reported.
- `setBadgeCount` does nothing; reported, except for 0. Android has no function for it.
- Only the default sound.
- Android shows three buttons; more are reported.
- `.list` or `.sound` alone also shows the banner.
- A notification of more than 100,000 characters, with its `userInfo`, is refused: `add` throws.
- The app provides its push transport. [Remote notification registration](../../docs/system-services.md#remote-notification-registration)

Not there, so code that uses it does not compile: the methods with a completion handler where there is one with `async`, attachments, subtitles, text input in a button, the list of
delivered notifications.
