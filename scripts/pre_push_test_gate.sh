#!/bin/sh
#
# Local CI test gate (audit Theme 3: make the green bar real). Runs the unit
# suite (PersonalOptimizationTests only) + schema-parity + asset guard before
# a push is allowed to proceed. The only CI that existed was an Xcode Cloud
# archive workflow that never ran the tests, so a red suite could reach main
# and a TestFlight build undetected.
#
# Install once:  scripts/install_git_hooks.sh
# Bypass once:   git push --no-verify   (use sparingly)
# Skip the slow xcodebuild step:  SKIP_TESTS=1 git push   (parity guards still run)

set -e

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

# Called through bash, not gated on the executable bit: a guard committed as
# mode 644 used to be skipped silently by an `[ -x ... ]` test here.
echo "[pre-push] schema parity guard"
bash scripts/check_schema_parity.sh

echo "[pre-push] asset guard"
bash scripts/check_assets.sh

if [ "${SKIP_TESTS:-0}" = "1" ]; then
    echo "[pre-push] SKIP_TESTS=1 set; skipping unit suite. Parity guards passed."
    exit 0
fi

SIM="${TEST_SIM:-platform=iOS Simulator,name=iPhone 17 Pro}"
echo "[pre-push] running unit suite on: $SIM"

# Unit tests only: the UI tests take about 15 minutes and run in CI. Coverage
# is off because nothing reads it, and instrumenting costs build and run time.
set +e
xcodebuild \
    -project PersonalOptimization.xcodeproj \
    -scheme PersonalOptimization \
    -destination "$SIM" \
    -derivedDataPath .build/dd \
    -only-testing:PersonalOptimizationTests \
    -enableCodeCoverage NO \
    CODE_SIGNING_ALLOWED=NO \
    test 2>&1 | tee /tmp/pre_push_test.log | grep -E "Executed|TEST (EXECUTE )?(SUCCEEDED|FAILED)|error:|warning:" | tail -12
set -e

if grep -q "TEST EXECUTE SUCCEEDED\|TEST SUCCEEDED" /tmp/pre_push_test.log; then
    # Same filter and exceptions as CI (scripts/check_warnings.sh). Real
    # compiler warnings still block pushes.
    if ! bash scripts/check_warnings.sh /tmp/pre_push_test.log; then
        echo "[pre-push] FAILED: build produced warnings (zero-warning gate). See /tmp/pre_push_test.log"
        exit 1
    fi
    echo "[pre-push] suite green. Push allowed."
    exit 0
fi

echo "[pre-push] FAILED: unit suite did not pass. Push blocked. See /tmp/pre_push_test.log"
echo "[pre-push] (bypass with: git push --no-verify)"
exit 1
