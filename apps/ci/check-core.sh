#!/usr/bin/env bash
# Build and test the shared Swift package (EarshotCore). Runs in the sandbox,
# and in CI on Linux. Skips cleanly until the package exists.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PKG="${ROOT}/apps/EarshotCore"
if [ ! -f "${PKG}/Package.swift" ]; then
  echo "check-core: no apps/EarshotCore yet, nothing to test"
  exit 0
fi
if ! command -v swift >/dev/null 2>&1; then
  echo "check-core: swift not found (see .sandy/Dockerfile, or install a Swift 6 toolchain)" >&2
  exit 1
fi
swift --version
SCALE_LOG="$(mktemp "${TMPDIR:-/tmp}/check-core-scale.XXXXXX")"
trap 'rm -f "${SCALE_LOG}"' EXIT
# EARSHOT_SKIP_SCALE_TESTS=1 makes LibraryScaleTests skip (reported with a
# reason) in the main run, so their time bounds are not measured while the
# rest of the suite runs in parallel. They then run alone, bounds unchanged.
# A plain `swift test` (variable unset) runs them with everything else.
EARSHOT_SKIP_SCALE_TESTS=1 swift test --package-path "${PKG}"
echo "check-core: running the library scale tests alone"
# A --filter that matches nothing exits 0, so require the run summary to report
# a nonzero test count.
env -u EARSHOT_SKIP_SCALE_TESTS swift test --package-path "${PKG}" \
  --filter EarshotCoreTests.LibraryScaleTests 2>&1 | tee "${SCALE_LOG}"
if ! grep -Eq 'Test run with [1-9][0-9]* tests? ' "${SCALE_LOG}"; then
  echo "check-core: the scale test run reported no tests; is the filter right?" >&2
  exit 1
fi
