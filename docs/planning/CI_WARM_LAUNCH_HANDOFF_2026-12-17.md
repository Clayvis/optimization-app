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
