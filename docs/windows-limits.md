# Known limits on Windows

## Timers can be late when the computer is busy
Once a second the Swift runtime's dispatch library looks for stuck workers of its global queues (libdispatch issue 978, open). It asks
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
results had not come when the check stopped to wait after 1.4 s. **Whether those were only late is not proven yet.**

What we do: the host opens the first wait chain session itself at the start, which otherwise costs 234 ms once. What we do not do: change
Apple's library. What an app can do: use the global queues less.
