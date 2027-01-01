# Known limits on Windows

## Window visibility

Flutter can show and focus the first window before Dart listens for lifecycle messages. The initial state can then be null.
The Swift scene starts active. If the first Windows notification is hidden, the host delivers inactive before background.

Flutter tracks the top-level window and its child view separately. Minimizing resizes the view to zero. Hiding the parent
with `ShowWindow(window, SW_HIDE)` leaves its size unchanged. Flutter can still count the child as visible and report only
inactive. The [runner template](../cli/Templates/Project/flutter/app/windows/runner/flutter_window.cpp) passes the parent's
`WM_SHOWWINDOW` to `ProcessExternalWindowMessage` for the child. Copy that block into older runners that hide their windows.

Run Gate 0 on an awake, local desktop. Set `GATE_ONLY=hidden,animation,recovery,show` for a focused test. Check 3f requires
the right phase on the first frame after restore. Check 3g starts an animation after 20 idle seconds. Checks 3j and 3k request
it while minimized and hidden respectively. Flutter disables frame scheduling while hidden. After the show notification the
first frame must arrive within 200 ms and the animation must meet the same frame count, step and duration limits as 3g.

On a Modern Standby PC the display turning off can also suspend desktop processes. Check the System log for Kernel-Power
506 and 507, including the last transition before launch. Keep runs that overlap standby separate from awake timing results.

## Control shortcuts

Some keyboard input tools send virtual keys without scan codes. If Control and a letter both have scan code zero,
Flutter treats them as the same physical key and releases Control before the letter. Ctrl+A can then leave the
selection unchanged. The [runner template](../cli/Templates/Project/flutter/app/windows/runner/main.cpp) fills in
the missing Control scan code before `TranslateMessage`. Copy that block into older runners that need these shortcuts.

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
