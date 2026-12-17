# CI warm launch handoff (2026-12-17)

## Problem
UI tests failed at the first app launch of a run, mostly on the iPhone Duo leg:
"Timed out while launching application via Xcode", "Failed to terminate", or a
tab that never appeared right after launch (main run 50060750986, PR 30 and PR 31
Duo runs). The spindump XCTest took showed the runner's VM_compressor busy on a
3 CPU, 7 GB runner: the simulator, booted before the build, had been pushed into
compressed memory by the compile. The Duo leg skips the unit test bundle, so no
app launch warmed the simulator before the first UI test.

## Change
`.github/workflows/ios-ci.yml` gets a "Warm up the app on the simulator" step
between build-for-testing and test-without-building. It installs the built app,
launches it once with `--ui-testing` (in-memory store, no side effects), waits
15 s and terminates it. The boot step now also outputs `udid`. A warm-up failure
only warns.

## Not changed
No test was loosened, skipped or given a longer timeout.

## Follow-up
If first-launch failures still show up, move the simulator boot after the build
so the compile and the simulator do not compete for memory.

## Second cause: the tab bar's other layout (found after the first push)
PR 32's Duo run (job 154332615219) printed the screen when "The Train tab is
showing" failed. The app was fine and on Today, but the tab bar was a floating
vertical bar at the trailing edge (window 466 x 678). Its buttons have the
labels but no identifier; the SF Symbol identifier sits on a child image. The
test's tab lookup demanded the identifier on the button, so it never matched.

`tab(_:in:)` now matches the button by label plus the symbol on the button or
on its child image, `waitForTab` waits for either layout, and
`tapToolbarButton` skips buttons holding a tab symbol image so the day view's
"Today" can't hit the Today tab. Assertions are unchanged; no test was skipped
or given more time.
