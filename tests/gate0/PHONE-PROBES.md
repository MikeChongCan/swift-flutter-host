# Gate 0 phone probes

Install the Gate 0 Android APK on a phone. Start each mode in a fresh process and read the log for that mode. Every check must pass and the run must end with a `DONE` line. The app leaves ordinary probe screens open for manual interaction. The stress probes close their own screens to check for retained objects.

```sh
probe=field-bounds
adb shell am start -S -W -n dev.gate.gate0/.MainActivity --es cold "$probe"
adb logcat -v brief GATE:I '*:S'
```

After `DONE`, stop logcat and repeat with `probe=mask-bounds`, `probe=menu-navigation`, `probe=row-actions`, `probe=outline`, `probe=large-title`, `probe=lazy-rows` and `probe=lazy-list` in turn. For the speed APK, use `dev.gate.gate0.speed/dev.gate.gate0.MainActivity` as the component.

## Graphics memory

Start each `cold` name in a **fresh process** on the same device, orientation,
display resolution and theme. Keep the page visible. Expect `GATE <name> DONE 4/4`
with no FAIL (`mem-after-blank` checks two pages for 8/8). The four checks cover content, backdrop type, effect layers and
four consecutive quiet host frames. The page stays mounted after DONE. Sample
`dumpsys meminfo dev.gate.gate0` after DONE and again at 5 and 10 seconds,
without a screenshot, scroll or tap. Keep TOTAL PSS, Graphics, EGL mtrack,
GL mtrack and Gfx dev. Compare differences across several starts. The memory
figures are external observations. DONE only confirms the requested scene.

| Name | What stays on screen | Compare with |
| --- | --- | --- |
| `mem-empty` | A solid Swift view | Empty host |
| `mem-list` | Plain list with 1,200 cards | `mem-empty` |
| `mem-after-blank` | Same list after two seconds on `mem-empty` in the same window | `mem-list` |
| `mem-title` | List in a navigation stack with a large title | `mem-list` |
| `mem-material` | One 48 pt round material over the list | `mem-list` |
| `mem-glass` | Two 48 pt round glass buttons over the list | `mem-material`, `mem-list` |
| `mem-bottom` | Title and one bottom toolbar action with a material | `mem-title` |
| `mem-combined` | Title, both round glass buttons and bottom action | `mem-bottom`, `mem-glass` |
| `mem-controls` | Title, full-width material count bar, one floating button and a row of five glass buttons | `mem-combined`, `mem-flat` |
| `mem-flat` | Same title and actions with solid fills and a bottom inset | `mem-combined` |
| `mem-edge` | Soft scroll edge under a 48 pt bottom inset | `mem-list` |
| `mem-layer` | 48 pt square group with overlapping translucent content | `mem-list` |
| `mem-full` | Same group covering the available page | `mem-layer` |
| `mem-sheet` | Medium sheet over the list with a cached backdrop | `mem-list` |
| `mem-live-sheet` | Same sheet over a list and text field, forcing a live backdrop | `mem-sheet` |

The backdrop line reports the number of visible materials and glass surfaces,
the number of clipped control blurs in the last recording, cumulative live
blur paints during opening and the RGBA bytes of the retained sheet image.
The layers line reports scroll edge nodes and compositing group bounds in
points. Driver allocations and multisample storage can differ from these
counts. Use a new process even when the previous page looked empty.

Expect three control blurs on `mem-combined` and seven on `mem-controls`,
with zero live paints on both. Scroll until the title collapses. Text and
icons should continue moving behind the glass as the scrollbar fades.
On `mem-combined`, tap **Browse**, go back and check the scroll position.
For comparisons, measure process, main and raster CPU time per displayed
frame during the same sequence of flicks. Check Graphics again after the
last flick. A still page alone cannot measure the cost of scrolling.

On a Pixel 3 XL with Android 12, GL mtrack was 79,479 KB on `mem-empty`
and 15,079 KB on `mem-list`. A plain Flutter app with a full-screen fill
and one inset solid rectangle reproduced 79,479 KB without Swift or any
effect layers. Omitting the inset rectangle gave 12,067 KB. Adding a word
of visible text gave 15,079–15,655 KB. The high allocation persisted when
that Flutter app then drew text. This isolates the effect to Flutter or the
graphics driver. A blank screen is a poor baseline for a page with text.

For `mem-after-blank`, sample once after `blank-settled PASS` during the
two-second hold, then at DONE, +5 s and +10 s. The probe changes Swift scenes
without replacing the Flutter engine or its surface. Compare the final list
against a fresh `mem-list` to detect a retained startup cost.

On the same Pixel 3 XL the final list used 169.0 MB of Graphics after the
blank view and 104.4 MB on a direct start. The difference persisted for
the rest of the process. Show real content or a visible loading message
on the first screen when possible.

## `late-keyboard`

Use an Android 11 or later phone with a software keyboard enabled. Each VIEW opens **Draft** through SwiftUI's `onOpenURL`. Only that handler sets `@FocusState`. The probe checks the focused editor and reads `WindowInsets.Type.ime()` from the window. A caret alone cannot pass. Expect `focus PASS`, `ime PASS visible=true` and `GATE late-keyboard DONE 2/2` within five seconds of each start.

Start with a cold process.

```sh
adb shell am start -S -W -n dev.gate.gate0/.MainActivity -a android.intent.action.VIEW -d gate-view://late-keyboard -f 0x10000000 --es cold late-keyboard
```

After DONE, press Back once to close the keyboard. Keep the process alive and launch again with the flags Android adds to a manifest shortcut.

```sh
adb shell am start -W -n dev.gate.gate0/.MainActivity -a android.intent.action.VIEW -d gate-view://late-keyboard -f 0x1000c000 --es cold late-keyboard
```

The PID should stay the same and the engine number should change. A different PID means another cold start. For the same-window comparison, tap **End editing**, wait until the keyboard closes and run the next command. Expect the same PID and engine and the next link number.

```sh
adb shell am start -W -n dev.gate.gate0/.MainActivity -a android.intent.action.VIEW -d gate-view://late-keyboard -f 0x10000000 --es cold late-keyboard
```

While the keyboard is visible, switch away and return, then rotate the window. Check that typing still works. Dismiss the keyboard with Back and repeat. It should stay closed even if the cursor remains. Tap **Draft** to reopen it. After **End editing**, leaving and returning must keep it closed.

## `semantics-idle`

Start with `cold=semantics-idle`. Leave the screen untouched. The spinner and arrow must both move while the list stays in place. The probe enables semantics, waits for the first tree and then counts Flutter's submissions to the platform for five seconds. It requires at least 30 changes to each drawing and **zero** submissions. It then activates **Change label** through accessibility and checks the next 12 frames. The same button must now read **Updated**, with **one** submission. Expect `GATE semantics-idle DONE 4/4`.

For a separate Android check, watch accessibility events while the drawings keep moving after `DONE`. The window should become idle and a hierarchy dump should finish. The button still displays **Change label** and its accessibility label is **Updated**.

## `picker`

Use `cold=picker` in a fresh process. No tap or system picker is needed. A private provider supplies the files. Only the document cases use a 1.5 second idle limit. Expect `GATE picker DONE 8/8`.

The second import must return before the first open times out. The blocked open, read and query each produce one expected `open failed` log. A four-byte file takes over two seconds and succeeds because a byte arrives every 700 ms. The next input throws on close after EOF. Its bytes must still match. The cleanup check looks for leftover files from the three failed batches.

The photo picker returns twelve different PNGs in one selection. The provider delays each open while a Swift task group calls `loadTransferable` for all twelve items. Expect `GATE picker photos PASS 12/12 distinct images`.

## `mask-bounds`

The probe samples the rendered scene before and after **Move masks**. A red strip has a solid left half and a half-bright right half. A blue rectangle moves the other way. Their old positions and the edges outside each mask stay black. All 32 green circles alternate brightness and keep their round outlines. A white strip fades to black over 64 pt. Its edge moves 20 pt left. The probe checks the pixels and verifies that the recorded mask sources omit at least the solid strip minus a 2 pt allowance for rounding. Expect `GATE mask-bounds DONE 12/12`. Measure GPU memory separately.

## `menu-navigation`

While **Tools** is open, the first tap on **Next** closes the menu. The second opens **Page 1**. After returning, **Advance** pushes **Page 2** and closes the menu even with automatic dismissal disabled. Returning leaves the menu closed.

With **Callout** open, tapping **Next** just closes the popover. Inside the reopened popover, **Change page** pushes **Page 3** without moving the popover. **Close callout** leaves **Page 3** visible. Expect `GATE menu-navigation DONE 9/9`.

## `section-header`

Expect 6/6 or 7/7 with an active Android accessibility provider. The probe
finds the current heading by `done-header` in the Flutter semantics tree and
touches its center to close and reopen the section. It then touches the
separate `add-action` button in `waiting-header`. The first title changes
from Done 2 to Done 3. The probe finds `done-header` again and closes it.
The second section stays open. With a provider it also checks the three
Android resource names and click actions. The final heading remains on
screen for inspection.

## `outline`

The probe taps the label, the space beside it, an embedded **Pin** action and the trailing
chevron. It switches to selection, enters edit mode, checks the three selection circles,
taps the first circle and selects a child. It renames the child and taps the automatic
button on its label and in the empty part of its row. In edit mode both taps change
selection. After **Done**, **Save** runs once. Expect `GATE outline DONE 13/13`.
The page should show **None**, **Pins 1**, **Saves 1**, **Books** and **Verse**.

## `row-actions`

The first row has two buttons and a tappable title. Expect three separate, nonoverlapping targets in order, **Finish Oak**, **Oak** and **Pin Oak**. The next button says **Collection** once. Only the two standalone symbols speak **Stack Of Rectangles** and **Go Down**. The sample uses English.

The probe activates the two buttons and the title through accessibility actions, opens the context menu on the title and selects **Inspect**. Expect `DONE 8/8` and a final **Inspected** row. With an Android accessibility service active it also checks each native target’s label, bounds, visibility, click and long click. Expect `DONE 9/9` in that case.

## `field-bounds`

The app loads an offset **Name** editor and a secure **Code** editor. It taps Name, moves and narrows both editors with **Layout**, then taps Code. The checks compare the projected Flutter semantics rectangles with the rendered field frames in physical pixels. They check that parent-relative origins stay nonzero, the editors keep their semantic IDs, focus follows the taps, and Code remains secure. Both fields are available for editing after the check.

With an Android accessibility service enabled, the same run reads the actual Android accessibility nodes through the host view's provider. It compares both `boundsInScreen` and `boundsInParent` at each step and checks focus and password traits. Expect `GATE field-bounds DONE 9/9`. When Android exposes no provider, the run logs `Android provider not run` and completes the five Flutter semantics checks. `5/5` verifies the Flutter semantics geometry only.

## `large-title`

The initial **Library** page has a large title, a **Header** button and the first inset card with **Maple**. There is no reserved section-header gap. The probe presses Header and checks that **Trees** fits between the title and card and that the card moves down. It toggles back and checks restoration, then leaves Trees visible. Expect `GATE large-title DONE 3/3`.

## `lazy-rows` and `lazy-list`

Use `lazy-rows` for `LazyVStack` and `lazy-list` for a plain `List`. Both use the same `ForEach`.

Each collection has 2,000 IDs. For each ID, `ForEach` supplies three separate, custom-styled counter views as direct siblings. The probe taps the counters for ID 1 until they read `A1 1`, `B1 2`, and `C1 1`. It inserts a fresh ID at the top, moves ID 1 to the top, removes the inserted ID, then scrolls to the last ID and back. Each edit animates. The checks wait for the animation to finish, compare the visible order and counter values, and scroll to expose controls on short screens. They also sample the number of mounted counters at both ends. Expect `GATE lazy-rows DONE 7/7` or `GATE lazy-list DONE 7/7`. The collection remains at the top with the counters and edit controls available.

## `defaults-write-<number>` and `defaults-read-<number>`

Choose a fresh positive number of up to eight digits. Start, for example,
`defaults-write-41207`. At `GATE defaults DONE 2/2` stop the process immediately.
Keep its app data. Launch `defaults-read-41207` in a new process. Expect
`GATE defaults DONE 6/6`, a different PID and domain `dev.gate.gate0` in
the release app. The read checks the last unsynchronized changes to the
standard domain, a named suite and both AppStorage bindings.

## `download-files`

Allow one minute. Eight threads each create 1,024 real foreground download
files. Half are abandoned after a write. The rest are published, read back
and removed. A separate check gives a newly closed descriptor number to a
different owner, releases the old download and verifies that the descriptor
still belongs to the new owner. The probe never replaces an open descriptor.

Expect `workers=8`, `files=8192`, `filesLeft=0` and `GATE download-files DONE 3/3`.
Keep the `step` and `errno` lines on any creation error. The linked Linux suite
runs this same probe. Run `foreground-http` in a separate process to check
the network and delegate paths as well.

## `redirect-race`

Allow one minute for `GATE redirect-race DONE 3/3`. A loopback server redirects
300 data tasks and 300 downloads. Another thread cancels each task before,
during or shortly after the delegate approves the redirect. For 200 requests
the delegate waits for cancellation before approving. None of those targets
may receive a request. The other targets can receive a request before
cancellation and deliberately send no response.

Expect `Swift=600 sources=600`, `earlyHits=0` and `errors=[]`. Each task must
receive one redirect and one cancellation callback, followed by a single
session invalidation. A crash or a missing DONE line fails the run.

## `waiting-request`

Start Gate 0 in a fresh process with `cold=waiting-request`. Leave the page in
front and the screen on. Allow 40 seconds for `GATE waiting-request DONE 12/12`.

A server on 127.0.0.1 accepts a GET on a new connection, a 200,000-byte upload
and ten long polls. It holds the replies for five seconds, two seconds and
one second per poll. Each poll opens a new connection. Timing starts after
the whole request arrives. `totalCpu` measures the process CPU as a percentage
of one core. On Android, `cpu` subtracts only Flutter's `1.io` thread (`ioCpu`,
`ioTid`), which prepares graphics on first launch even without network traffic.
If the thread or its clock cannot be verified, the full process time counts.
The Swift client, libdispatch, curl and Dart server all count. `deliveryMs` measures the time
from releasing the response until Swift receives it. Each reply must reach
Swift within 250 ms and each wait must use at most 10% of one core. The next
request reports the receipt time, with one last acknowledgment after poll 10.
An incorrect response, a stall or a missing DONE fails the run.

## `foreground-http`

Allow 90 seconds for `GATE foreground-http DONE 100/100`. The app starts
an HTTP server on `127.0.0.1`. Each round creates a fresh ephemeral session.
The delegate reads a downloaded file in its callback. The session streams a
two-part reply byte by byte. The redirect delegate cancels a task and then
approves the redirect. The destination must receive no requests.

The server holds two more downloads halfway through. Swift cancels one
after 16 KiB, then suspends and resumes the other. The cancelled task must
report cancellation without delivering a file. The resumed file must
contain the correct 32 KiB, including the prefix exactly once. The session
must remove both delivered files, invalidate and release its delegate while
the session itself is still alive.

Expect `Swift=1`, `filesLeft=0` and 500 requests, plus at most one extra GET
per resumed task if the transport restarted it. `tempBefore` and `tempAfter`
count all top-level temporary files. `filesLeft` counts new HostNet partials
and temporary deliveries. The probe never deletes files to pass a check.
A negative Swift result encodes the round times ten plus the failing check.
The last digit means download (1), stream (2), redirect (3), lifetime (4),
cancellation (5), resume (6) or temporary files (7). Zero means the run
timed out. The linked Linux suite uses the same server and HostNet probe.

## `background`

Leave the phone connected to a network with battery above the low threshold.
The app first checks that two locally rejected tasks have distinct negative
IDs and get the expected failure and cancellation callbacks. It serves
test files on loopback for two real WorkManager jobs. It checks the
suspended task's ID, cancels it, downloads the expected bytes
and uploads a file with progress. Each transfer must reach the server
exactly once. Allow 65 seconds for `GATE background DONE 2/2`. Neither
request uses an external server.

## Stress pages

Run each name as a separate cold start. Start recording process and GL memory before launch. Keep recording through the interactions, the ten seconds after `info holding 10s` and the final two frames after dismissal. A crash, a missing `DONE` or a single failed check fails the run. On a 1440×2960 phone use 150 MiB as the GL limit and flag a rise over 10 MiB between the first and last two seconds of the idle hold. Record both the peak and the idle readings. A graphics driver may keep a pool of textures after dismissal.

| Cold name | What the probe checks | Maximum live attributes | Expected |
| --- | --- | ---: | --- |
| stress-links | Reopen a shelf by link, push detail, search, scroll a settings form and resume the same host | 12,000 | 7/7 |
| stress-grid | Scroll through 200 distinct PNGs, check colors, jump to both ends and bound decoded RGBA bytes to the largest images fitting the viewport plus five lines | 5,000 | 10/10 |
| stress-chat | Read 1,000 variable-height bubbles, scroll in both directions, retain a reaction, append while reading and find the new reply | 4,000 | 13/13 |
| stress-chart | Render four series with 960 readings, zoom to 320 and compare the restored pixels | 600 | 7/7 |
| stress-map | Inspect a drawn offline map, 24 targets, two callouts and a route | 4,000 | 10/10 |
| stress-editor | Edit a 50 KiB multilingual document, replace canonically equivalent accents, reflow and reopen with the selection intact | 600 | 13/13 |
| stress-sheets | Present, save and dismiss two nested sheets eight times | 2,400 | 6/6 |
| stress-tabs | Switch tabs 64 times and check the four read counts | 2,400 | 5/5 |
| stress-rotation | Alternate 834×1194 and 1194×834 tablet layout proposals 50 times, checking the visible content | 600 | 5/5 |

On the phone the rotation probe changes the size sent across the bridge. It leaves the physical Android window alone. The linked host test also changes the Flutter surface size. The map is a drawing fixture and needs no map service.

The probe logs the time to mount separately. For the subsequent UI frames, the 95th percentile must be at most 250 ms and each frame at most 1.5 s. These limits catch stalls. The timer covers the UI thread from the Swift host frame start through Flutter draw submission. GPU completion and process memory need separate device measurements. Each probe requires an empty report list and verifies that the view graph, its storage and a page lifetime token have all been released after closing.

On Linux with the pinned Swift and Flutter toolchains run `tests/gate0/check-stress.sh` from the checkout root. The default phone is 402×874 at 3×. To change it, set `GATE0_TEST_VIEW=320x520x2`. The instrumented tester counts canvas layers in the retained Flutter picture tree, checks device-space bounds against a calibrated clipped layer and reports peak requested and clipped area. It rejects missing or uninspected nested recordings, unbounded layers, more than four screens of requested or clipped layer area, more than eight layers plus one per 32×32 pt, or more than 64 scene nodes plus one per 12×12 pt. These counters exclude work internal to the GPU driver and pictures recorded outside Flutter's binding.

### Link and lifecycle memory

Allow three minutes for `stress-links` on a phone. Record native heap, Java heap
and GL memory throughout, using one process. Each cycle opens two URLs through
the host's link handler, taps a row and goes back, edits a search field twice,
checks the highlighted matches, dismisses the keyboard and leaves search.
It reopens the first URL, visits a 96-row form, drags it and goes back.
The driver delivers inactive, paused, inactive and resumed to the mounted
host. It exercises the callbacks without asking Android to relaunch the app.

The app keeps its observable catalog alive. It warms up three cycles and
checks the following twelve. Compare `resume` readings for the same page.
From the end of warm-up none of the live counts may increase. A destination,
publisher subscription or retired attribute left at home fails the run.
Expect `flat PASS`, `detached PASS` with five zeros and `DONE 7/7`.
For 300 measured cycles on the linked Linux host, run
`GATE0_LINK_CYCLES=300 tests/gate0/check-stress.sh`. The ordinary linked
suite uses three measured cycles. The Swift regression always runs 300.

`callbacks` counts live observation closures, including the private cancellation
key. `owners` counts distinct surviving attributes behind the weak references.
`render` counts Swift render nodes and `nodes` counts decoded scene nodes.
`environment` counts entries in the window's root environment. Layout, image,
picture and semantics counts measure handles retained by the host. The linked
tester separately counts Flutter pictures in the composited tree using
`framePictures`. `ffi` and `bytes` cover live native buffers allocated by the
host package. A mounted host keeps one view metrics buffer. These counters do
not measure allocator pools, VM caches, GPU memory or process RSS.

## `package-bundle`

Use the Gate 0 release made by `tests/prebuilt/make-consumer` and the Android archive. A copied SwiftPM catalog must supply both English and French through the generated `Bundle.module` accessor, even in a release build. Expect `translations PASS translations=2/2` and `GATE package-bundle DONE 1/1` on both first and subsequent launches. The source-only Gate 0 APK lacks this consumer target and reports that the archive APK is required.

## `local-data`

Start Gate 0 in a fresh process with `cold=local-data`. It opens a temporary `LocalData` SQLite database, runs two migrations, executes an indexed query, reads two snapshots concurrently while a write transaction is open under WAL, verifies that a mounted `@LiveQuery` view updates after commit, rolls back a thrown write, and reopens the file after `close()`. Expect `GATE local-data DONE 6/6` with no `FAIL`.
