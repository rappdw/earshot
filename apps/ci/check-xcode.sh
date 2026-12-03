#!/usr/bin/env bash
# Stop, with the fix, when the active developer directory is not Xcode. Exit 0
# and print nothing when Xcode is active. Used by check-apple.sh before any
# build. Only bash builtins, xcode-select and xcodebuild, so a test can run it
# with fakes on a PATH that holds nothing else.
set -euo pipefail

if [ "$#" -gt 0 ]; then
  echo "usage: check-xcode.sh" >&2
  exit 2
fi

fix() {
  echo "  Select Xcode:   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
  echo "  or for one run: DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make check-apple" >&2
}

dir=""
from="xcode-select -p"
if [ -n "${DEVELOPER_DIR:-}" ]; then
  dir="${DEVELOPER_DIR}"
  from="DEVELOPER_DIR"
else
  dir="$(xcode-select -p 2>/dev/null)" || dir=""
fi

d="${dir}"
while [ "${d}" != "/" ] && [ "${d%/}" != "${d}" ]; do
  d="${d%/}"
done
if [ "${d##*/}" = "CommandLineTools" ]; then
  echo "check-apple: needs Xcode, but the active developer directory (${dir}, from ${from}) is the Command Line Tools." >&2
  fix
  exit 1
fi

if ! out="$(xcodebuild -version 2>&1)"; then
  first="${out%%$'\n'*}"
  echo "check-apple: needs Xcode, but \`xcodebuild -version\` failed (developer directory ${dir:-not set}, from ${from}): ${first}" >&2
  fix
  exit 1
fi
exit 0
