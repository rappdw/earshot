#!/usr/bin/env bash
# Generate the Xcode project and build and test both apps. Runs only on a Mac
# with Xcode (CI's macOS runner, or the operator's machine); the sandbox
# cannot run it. Skips cleanly until apps/project.yml exists. Step 10 of
# apps/PLAN.md fills in the build.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# Compile and test the shared package with Xcode's toolchain.
if [ -f "${ROOT}/apps/EarshotCore/Package.swift" ]; then
  swift --version
  swift test --package-path "${ROOT}/apps/EarshotCore"
fi
if [ ! -f "${ROOT}/apps/project.yml" ]; then
  echo "check-apple: no apps/project.yml yet, nothing to build"
  exit 0
fi
echo "check-apple: apps/project.yml exists but this script does not build it yet" >&2
exit 1
