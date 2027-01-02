# Known limits on Windows

## Gate 0 timing

**Windows Gate 0 still fails strict timing checks.** On a shared PC even one long gap between frames can fail
the warm run. Check 2b changes the text on 600 consecutive frames after warm-up. Every frame must show a change.
The build time including vsync overhead and the raster time each have a 16.67 ms budget. The gap between frames
must stay within 1.5 refresh intervals and the 95th percentile build time must be at most 8 ms.

Check 3a requires less than 1% CPU and no frames during 20 idle seconds. Loaded machines can also miss the
250 ms timer deadlines in 4a and 4b. The [timer measurements](#timers-can-be-late-when-the-computer-is-busy)
explain some late callbacks. They do not establish the cause of every late frame.

## Window visibility

Flutter can show and focus the first window before Dart listens for lifecycle messages. The initial state can then be null.
The Swift scene starts active. If the first Windows notification is hidden, the host delivers inactive before background.

Flutter tracks the top-level window and its child view separately. Minimizing resizes the view to zero. Hiding the parent
with `ShowWindow(window, SW_HIDE)` leaves its size unchanged. Flutter can still count the child as visible and report only
inactive. The [runner template](../cli/Templates/Project/flutter/app/windows/runner/flutter_window.cpp) passes the parent's
`WM_SHOWWINDOW` to `ProcessExternalWindowMessage` for the child before the top-level handler sees it.

Turning off the display can leave a static window with its last frame drawn while the screen was off. The runner
subscribes to `GUID_SESSION_DISPLAY_STATUS` when it creates the window and unregisters on destruction. When
the session reports that the display is on again, the runner requests a redraw even if a plugin handled the broadcast.

Run Gate 0 on an awake, local desktop. Set `GATE_ONLY=hidden,animation,recovery,show` for a focused test. Check 3f requires
the right phase on the first frame after restore. Check 3g starts an animation after 20 idle seconds. Checks 3j and 3k
request it during five seconds minimized and hidden respectively. No animation frame may run while hidden.
In 3f, 3j and 3k the first frame must arrive within 200 ms of the show notification. The idle check has no such
deadline. All three animations must produce more than 30 samples, start below 110 points and reach 200 points
without going backwards or jumping more than 10 points per frame. The gate waits up to three seconds of visible time.

On a Modern Standby PC the display turning off can also suspend desktop processes. Check the System log for Kernel-Power
506 and 507, including the last transition before launch. Keep runs that overlap standby separate from awake timing results.

## Pointer, keyboard and accessibility

A mouse can reorder a movable row with a vertical drag. A horizontal drag still opens swipe actions. Touch requires
a long press before reordering.

In a standalone `SwiftView` outside a Flutter `ModalRoute`, use Tab, Shift+Tab or the arrow keys to move between
controls. Enter and Space activate a focused button. Escape asks Swift to go back when possible. Swift shortcuts
take precedence. In a text field, arrows move the caret and Ctrl+A selects the text.

Windows UI Automation can give keyboard focus to an enabled text field. The host positions each accessibility
element relative to its immediate group. A focused editor keeps its screen position when groups change.

Some keyboard input tools send virtual keys without scan codes. If Control and a letter both have scan code zero,
Flutter treats them as the same physical key and releases Control before the letter. Ctrl+A can then leave the
selection unchanged. The [message loop](../cli/Templates/Project/flutter/app/windows/runner/main.cpp) calls
`FlutterWindow::RestoreControlScanCode` before `TranslateMessage`. It preserves existing scan codes.

**Not tested** on a physical touchpad, with a CJK input method or during a real monitor change. The runner
test injects display notifications. It does not power a monitor off and on.

## Updating an existing runner

Compare your `windows/runner` with the [template](../cli/Templates/Project/flutter/app/windows/runner).
Port the visibility and display handling in `flutter_window.cpp` and `flutter_window.h` together with the
Control fix in the message loop in `main.cpp`. Keep your own startup code and window customizations.

From the repository root run `python tests/tools/windows_display_test.py` in an x64 Visual Studio developer
command prompt. The test compares the template, Todo and Gate 0, then compiles and runs the message handler
with the Windows SDK. CI runs it in the Windows archive job and runs `python3 tests/tools/windows_plan_test.py`
in the tools job.

## Time zones

Keep `swift-host-tz` beside the executable when distributing the app. If Swift ICU
cannot read the path even with a Windows short name, the host logs an error.
Move the app to a folder with an ASCII path in that case. The host maps
`TimeZoneKeyName` using the Windows home territory, with the global entry as fallback.
It follows changes while the app runs. A caller’s `TZFILE` or `TZ` takes precedence.

For a custom or unknown key, or with daylight adjustment disabled, the host logs
a warning and uses the PC’s current offset. A fixed offset cannot reproduce other
seasons or past rule changes. If the caller specifies an offset of 15 hours or
more, Swift accepts it but CoreFoundation cannot. The host leaves that override
in place and warns that default calendars and formatters use GMT.
See [Time zone](system-services.md#time-zone).

## Timers can be late when the computer is busy
Once a second the Swift runtime's dispatch library checks global queues with pending work for stuck workers ([libdispatch issue 978](https://github.com/swiftlang/swift-corelibs-libdispatch/issues/978)). It asks
Windows about each worker, 15 to 25 ms each with about 4,000 threads in the system, on the thread that also serves all its timers. Until
it is done, `asyncAfter`, `Task.sleep` and work that waits for them are late. When it finds no busy worker it adds one, so a program that
often uses `DispatchQueue.global()` gets more workers, and the look takes longer.

Measured with the official 6.4.4 runtime, debug app, 20 hot restarts, a tracer in the program:

| Ten times in each restart | Workers at the end | Longest look |
|---|---|---|
| a web request started from `DispatchQueue.global().asyncAfter` | 12 to 14 | 263 ms |
| only `DispatchQueue.global().asyncAfter`, no request | 15 to 16 | 231 ms |
| a web request started from the main queue | 4 to 5 (once 8) | 76 ms (once 171 ms) |

So it does not come from the web requests or from `HostNet`.

What that means for the gate checks 4a and 4b, whose limit is 250 ms: on a quiet computer (load under 50%) all runs passed, the latest
result 193 ms late. On a busy one (54 to 77%) two of four runs were over it: 255 to 283 ms in one; in the other up to 2.7 s, and some
results had not come when the check stopped to wait after 1.4 s.

Later runs waited for every answer. Computer fully busy (48 threads of idle priority, the app idle too), six runs with 1410 answers of each kind:
**all came, each once**, also without web requests. 4a or 4b were over the limit in the runs that did not wait. In runs that waited, the
worker thread for a request started up to 1.2 s late. Once, before the host was changed as below, 24 web answers came only after more than
35 s. So on a busy computer expect late answers. One older run (before the change) ended with 70 `Task.sleep` and 70 web answers missing
after 30 s; it did not come again, and whether they were late or lost is not known.

What we do: the host opens the first wait chain session itself (next part). What we do not do: change Apple's library. What an app can do:
use the global queues less.

## The first attach can wait up to a quarter of a second
The first wait chain session of a process takes about 220 ms, 200 of them two fixed sleeps in Windows, more on a busy computer. Dispatch
opens one on its timer thread as soon as its first worker thread runs. Windows loses a session when two threads open their first one at the
same time: closing the lost one is an access violation (`0xC0000005` in `advapi32.dll`), and asking with it fails for ever.

So the host opens the first one before any code of the app runs, and the first attach waits until that has ended:
- `NativeLibrary.open` starts it. An app that attaches right after that can wait for nearly all of the 220 ms.
- Better: load the library and call `sf_prepare` at the start of `wWinMain`, on the main thread, as `tests/gate0/app/windows/runner/main.cpp`
  does. Then the open runs while Flutter starts.

Measured with the release build of the gate app, which does that, on a quiet computer: a cold start (the first attach and the first frame,
100 texts) takes 54 to 69 ms. It was 22 to 25 ms when the host did not wait. The limit of gate check 2a is 100 ms on Windows, 50 ms on Android.

Do not run code of the app that uses `DispatchQueue.global()` before the first attach.
