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
swift test --package-path "${PKG}"
