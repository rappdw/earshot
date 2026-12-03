#!/usr/bin/env bash
# Parses every tracked and untracked (non-ignored) .swift file under apps/ with
# `swiftc -parse`, so a syntax error in code the Linux build never compiles
# (apps/Shared, apps/iOS, apps/macOS) is caught before CI's macOS job.
#
# `swiftc -parse` checks syntax only: no type checking, no imports, no Apple
# SDK. It will not find a wrong API name or a type error.
#
# swiftc leaves a TemporaryDirectory.* folder in TMPDIR on every call, so the
# script gives it a private TMPDIR (and keeps its file list there), removed on
# exit. The folder is made from an explicit template under the caller's TMPDIR,
# because on macOS 27 a bare mktemp ignores TMPDIR.
#
# Skips with a message when swiftc is not installed, is older than 6, or its
# version cannot be read. Fails when git cannot
# list the files or the list is empty, so a broken checkout is never a pass.
set -euo pipefail
cd "$(dirname "$0")/../.."
if ! command -v swiftc >/dev/null 2>&1; then
  echo "swiftc not installed, swift syntax check skipped"
  exit 0
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/parse-swift.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/tmp"
# swiftc leaves a TemporaryDirectory.* folder in TMPDIR on every call.
export TMPDIR="$work/tmp"
# An older swiftc cannot parse Swift 6 syntax and would fail falsely.
version=$(swiftc --version 2>&1 | sed -n 's/.*Swift version \([0-9][0-9]*\).*/\1/p' | head -n 1 || true)
if [ -z "$version" ]; then
  echo "swiftc version could not be determined, swift syntax check skipped"
  exit 0
fi
if [ "$version" -lt 6 ]; then
  echo "swiftc $version is older than 6, swift syntax check skipped"
  exit 0
fi
# A shell variable cannot hold NUL bytes, so the -z list goes to a temporary file.
list="$work/files"
if ! git ls-files -z --cached --others --exclude-standard -- 'apps/*.swift' >"$list"; then
  echo "parse_swift: git ls-files failed, cannot list the Swift files" >&2
  exit 1
fi
files=()
while IFS= read -r -d '' f; do
  files+=("$f")
done <"$list"
if [ "${#files[@]}" -eq 0 ]; then
  echo "parse_swift: no Swift files found under apps/" >&2
  exit 1
fi
status=0
count=0
for f in "${files[@]}"; do
  # Tracked but deleted in the working tree.
  [ -f "$f" ] || continue
  count=$((count + 1))
  if ! out=$(swiftc -parse "$f" 2>&1); then
    echo "syntax error in $f:"
    echo "$out"
    status=1
  fi
done
if [ "$count" -eq 0 ]; then
  echo "parse_swift: no Swift files exist on disk" >&2
  exit 1
fi
if [ "$status" -eq 0 ]; then echo "swift syntax OK ($count files)"; fi
exit "$status"
