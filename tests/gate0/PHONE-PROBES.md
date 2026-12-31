# Gate 0 phone probes

Install the Gate 0 Android APK on a phone. Start each mode in a fresh process and read the log for that mode. Every check must pass and the run must end with a `DONE` line. The app leaves the tested screen open for manual interaction.

```sh
probe=field-bounds
adb shell am start -S -W -n dev.gate.gate0/.MainActivity --es cold "$probe"
adb logcat -v brief GATE:I '*:S'
```

After `DONE`, stop logcat and repeat with `probe=mask-bounds`, `probe=menu-navigation`, `probe=row-actions`, `probe=large-title`, `probe=lazy-rows` and `probe=lazy-list` in turn. For the speed APK, use `dev.gate.gate0.speed/dev.gate.gate0.MainActivity` as the component.

## `mask-bounds`

The probe samples the rendered scene before and after **Move masks**. A red strip has a solid left half and a half-bright right half. A blue rectangle moves the other way. Their old positions and the edges outside each mask stay black. All 32 green circles alternate brightness and keep their round outlines. A white strip fades to black over 64 pt. Its edge moves 20 pt left. The probe checks the pixels and verifies that the recorded mask sources omit at least the solid strip minus a 2 pt allowance for rounding. Expect `GATE mask-bounds DONE 12/12`. Measure GPU memory separately.

## `menu-navigation`

While **Tools** is open, the first tap on **Next** closes the menu. The second opens **Page 1**. After returning, **Advance** pushes **Page 2** and closes the menu even with automatic dismissal disabled. Returning leaves the menu closed.

With **Callout** open, tapping **Next** just closes the popover. Inside the reopened popover, **Change page** pushes **Page 3** without moving the popover. **Close callout** leaves **Page 3** visible. Expect `GATE menu-navigation DONE 9/9`.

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

## `background`

Leave the phone connected to a network with battery above the low threshold.
The app first checks that two locally rejected tasks have distinct negative
IDs and get the expected failure and cancellation callbacks. It serves
test files on loopback for two real WorkManager jobs. It checks the
suspended task's ID, cancels it, downloads the expected bytes
and uploads a file with progress. Each transfer must reach the server
exactly once. Allow 65 seconds for `GATE background DONE 2/2`. Neither
request uses an external server.
