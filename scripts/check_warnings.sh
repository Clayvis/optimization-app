#!/usr/bin/env bash
# Zero-warning gate, shared by CI (.github/workflows/ios-ci.yml) and the local
# pre-push hook (scripts/pre_push_test_gate.sh), so both apply the same
# exceptions.
#
# Usage: bash scripts/check_warnings.sh LOG [LOG...]
# Prints every "warning:" line from the given xcodebuild logs that is not a
# known exception, and exits 1 if there is any. A log that does not exist is
# skipped (the step that writes it never ran, and that step's own failure
# already fails the job).
#
# Exceptions (each is a notice, not a build warning):
# - The App Intents metadata notice. Xcode 26 wrote "skipped. No AppIntents",
#   Xcode 27 writes "skipped, no AppIntents", so both are matched.
# - The iOS 27.2 simulator makes XCTest log "Invalid frame dimension" while a
#   keyboard with a Done toolbar opens in a UI test. It is a test-runner notice,
#   not a build warning: it first showed in the onboarding smoke tests, and it
#   follows the keyboard Done toolbar to every screen that has one (the number
#   fields in training, logging and Settings). So that one line is skipped for
#   any test in the UI test target. A real compiler warning never has this form.

set -euo pipefail

if [ "$#" -eq 0 ]; then
  echo "usage: bash scripts/check_warnings.sh LOG [LOG...]" >&2
  exit 2
fi

WARNINGS=""
for LOG in "$@"; do
  if [ -f "$LOG" ]; then
    FOUND="$(grep -E '(^|[[:space:]])warning:' "$LOG" \
      | grep -v -i -E 'appintentsmetadataprocessor.*Metadata extraction skipped[.,] no AppIntents\.framework dependency found' \
      | grep -v -E '<unknown>:0: warning: -\[PersonalOptimizationUITests\.[A-Za-z0-9_]+ [A-Za-z0-9_]+\] : Invalid frame dimension \(negative or non-finite\)\.' || true)"
    if [ -n "$FOUND" ]; then
      WARNINGS="$WARNINGS$FOUND"$'\n'
    fi
  fi
done

if [ -n "$WARNINGS" ]; then
  printf '%s' "$WARNINGS"
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    echo '::error::Build produced warnings. This repository enforces a zero-warning policy.'
  else
    echo 'Build produced warnings. This repository enforces a zero-warning policy.'
  fi
  exit 1
fi
