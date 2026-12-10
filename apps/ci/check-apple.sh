#!/usr/bin/env bash
# Generate the Xcode project and build and test both apps. Runs only on a Mac
# with Xcode (CI's macOS runner, or the operator's machine); the sandbox
# cannot run it. --generate-only installs XcodeGen if needed, generates
# apps/Earshot.xcodeproj and stops. Skips cleanly until apps/project.yml
# exists. See apps/README.md and step 10 of apps/PLAN.md. Stops first, with the
# fix, when the active developer directory is the Command Line Tools
# (apps/ci/check-xcode.sh).
set -euo pipefail

XCODEGEN_VERSION="2.46.0"
XCODEGEN_SHA256="4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806"
XCODEGEN_URL="https://github.com/yonaskolb/XcodeGen/releases/download/${XCODEGEN_VERSION}/xcodegen.zip"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APPS="${ROOT}/apps"

GENERATE_ONLY=0
case "${1:-}" in
  "") ;;
  --generate-only) GENERATE_ONLY=1 ;;
  *) echo "usage: check-apple.sh [--generate-only]" >&2; exit 2 ;;
esac
if [ "$#" -gt 1 ]; then
  echo "usage: check-apple.sh [--generate-only]" >&2
  exit 2
fi

# Stop before any build when the active developer directory is not Xcode.
if [ "${GENERATE_ONLY}" -eq 0 ] && [ "$(uname -s)" = "Darwin" ]; then
  bash "${APPS}/ci/check-xcode.sh"
fi

# Compile and test the shared package with Xcode's toolchain.
if [ "${GENERATE_ONLY}" -eq 0 ] && [ -f "${APPS}/EarshotCore/Package.swift" ]; then
  swift --version
  SCALE_LOG="$(mktemp "${TMPDIR:-/tmp}/check-apple-scale.XXXXXX")"
  trap 'rm -f "${SCALE_LOG}"' EXIT
  # EARSHOT_SKIP_SCALE_TESTS=1 makes LibraryScaleTests skip (reported with a
  # reason) in the main run, so their time bounds are not measured while the
  # rest of the suite runs in parallel. They then run alone, bounds unchanged.
  # A plain `swift test` (variable unset) runs them with everything else.
  EARSHOT_SKIP_SCALE_TESTS=1 swift test --package-path "${APPS}/EarshotCore"
  echo "check-apple: running the library scale tests alone"
  # A --filter that matches nothing exits 0, so require the run summary to report
  # a nonzero test count.
  env -u EARSHOT_SKIP_SCALE_TESTS swift test --package-path "${APPS}/EarshotCore" \
    --filter EarshotCoreTests.LibraryScaleTests 2>&1 | tee "${SCALE_LOG}"
  if ! grep -Eq 'Test run with [1-9][0-9]* tests? ' "${SCALE_LOG}"; then
    echo "check-apple: the scale test run reported no tests; is the filter right?" >&2
    exit 1
  fi
fi
if [ ! -f "${APPS}/project.yml" ]; then
  echo "check-apple: no apps/project.yml yet, nothing to build"
  exit 0
fi
if [ "$(uname -s)" != "Darwin" ]; then
  echo "check-apple: needs a Mac with Xcode" >&2
  exit 1
fi

TMP=""
cleanup() {
  rm -f "${SCALE_LOG:-}"
  if [ -n "${TMP}" ]; then
    rm -rf "${TMP}"
  fi
}
trap cleanup EXIT
TMP="$(mktemp -d "${TMPDIR:-/tmp}/check-apple.XXXXXX")"

# XcodeGen: one on the PATH (the spec's minimumXcodeGenVersion rejects an old
# one), else the pinned release, checked against its digest before unzipping.
if command -v xcodegen >/dev/null 2>&1; then
  XCODEGEN="$(command -v xcodegen)"
else
  TOOLS="${APPS}/.tools/xcodegen-${XCODEGEN_VERSION}"
  XCODEGEN="${TOOLS}/xcodegen/bin/xcodegen"
  if [ ! -x "${XCODEGEN}" ]; then
    echo "check-apple: downloading XcodeGen ${XCODEGEN_VERSION}"
    curl -fsSL --retry 3 -o "${TMP}/xcodegen.zip" "${XCODEGEN_URL}"
    ACTUAL="$(shasum -a 256 "${TMP}/xcodegen.zip" | awk '{print $1}')"
    if [ "${ACTUAL}" != "${XCODEGEN_SHA256}" ]; then
      echo "check-apple: XcodeGen checksum mismatch" >&2
      echo "  expected ${XCODEGEN_SHA256}" >&2
      echo "  actual   ${ACTUAL}" >&2
      exit 1
    fi
    echo "check-apple: XcodeGen checksum OK"
    mkdir -p "${TOOLS}"
    unzip -q "${TMP}/xcodegen.zip" -d "${TOOLS}"
  fi
fi

echo "check-apple: generating the project"
"${XCODEGEN}" generate --spec "${APPS}/project.yml" --quiet
if [ "${GENERATE_ONLY}" -eq 1 ]; then
  echo "check-apple: generated ${APPS}/Earshot.xcodeproj"
  exit 0
fi

xcodebuild -version
DERIVED="${EARSHOT_DERIVED_DATA:-${APPS}/DerivedData}"
COMMON=(-project "${APPS}/Earshot.xcodeproj" -derivedDataPath "${DERIVED}" -quiet)

# Run xcodebuild test: scheme, destination, then the signing settings as extra
# arguments. -quiet hides the issue text, so on a failure print the failed
# tests' messages from the result bundle (needs Xcode 16 or later).
run_tests() {
  local scheme="$1" destination="$2" bundle
  shift 2
  bundle="${TMP}/${scheme}.xcresult"
  if xcodebuild test -scheme "${scheme}" -destination "${destination}" "${COMMON[@]}" \
       -resultBundlePath "${bundle}" "$@"; then
    return 0
  fi
  echo "check-apple: ${scheme} tests failed, failing tests and their messages:" >&2
  xcrun xcresulttool get test-results tests --path "${bundle}" 2>/dev/null | python3 -I -c '
import json, sys

def walk(node, trail):
    name = node.get("name", "")
    kind = node.get("nodeType", "")
    children = node.get("children", [])
    if kind == "Failure Message":
        print("  " + " > ".join(trail) + ": " + name)
        return
    if kind == "Test Case" and node.get("result") == "Failed":
        if not any(c.get("nodeType") == "Failure Message" for c in children):
            print("  " + " > ".join(trail + [name]) + ": (no failure message; possible crash)")
    for child in children:
        walk(child, trail + [name] if kind in ("Test Case", "Test Suite", "Unit test bundle") else trail)

try:
    data = json.load(sys.stdin)
except ValueError:
    print("  (could not read the result bundle)")
    sys.exit(0)
for root in data.get("testNodes", []):
    walk(root, [])
' >&2 || true
  return 1
}

UDID="$(xcrun simctl list --json devices available | python3 -I "${APPS}/ci/apple_config.py" --pick-simulator)"

# An unsigned simulator app carries no entitlements, and every Keychain call
# answers errSecMissingEntitlement (-34018). Signing the simulator build ad hoc
# (no team, no profile) makes Xcode link simulated entitlements, including the
# app identifier, so the Keychain tests run. The Mac test host stays unsigned:
# ad-hoc signing does not give a Mac app the app identifier entitlement (only a
# provisioning profile does), so its three Keychain tests are skipped here and
# run in a team-signed run on the operator's Mac.
#
# The iPhone app and its share extension each hold the App Group and the shared
# Keychain group (step 24v). Both need a team's provisioning profile, which this
# run does not have (Xcode 27 already refused the Mac's Keychain group ad hoc,
# step 24b). So this run signs every target from an empty entitlements file,
# exactly what both were signed with before step 24v. The default Keychain
# group is the app ID either way, so the simulator Keychain tests keep their
# app identifier. The setting is given on the command line, so it applies to
# the app, the extension and the test bundle alike. The two groups are checked
# in the files by `make check` and on a device (apps/LIVE-CHECKLIST.md, step 24v).
SIM_ENTITLEMENTS="${TMP}/simulator.entitlements"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
  '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
  '<plist version="1.0">' '<dict/>' '</plist>' > "${SIM_ENTITLEMENTS}"
echo "check-apple: testing EarshotiOS on simulator ${UDID} (ad-hoc signed, empty entitlements)"
run_tests EarshotiOS "id=${UDID}" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= CODE_SIGN_ENTITLEMENTS="${SIM_ENTITLEMENTS}"

echo "check-apple: testing EarshotMac (unsigned)"
run_tests EarshotMac 'platform=macOS' CODE_SIGNING_ALLOWED=NO

echo "check-apple: building EarshotiOS for a device (Release, unsigned)"
xcodebuild build -scheme EarshotiOS -configuration Release -destination 'generic/platform=iOS' \
  "${COMMON[@]}" CODE_SIGNING_ALLOWED=NO

# Xcode 27 will not sign keychain-access-groups (a restricted entitlement)
# without a provisioning profile, and this build has no team. Sign it from a
# copy without the group; every other entitlement is still compared below.
# The group is checked in the file by `make check`, and signed in Mac item 7
# of apps/LIVE-CHECKLIST.md.
CHECK_ENTITLEMENTS="${TMP}/EarshotMac.check.entitlements"
python3 -I "${APPS}/ci/apple_config.py" \
  --strip-keychain-group "${APPS}/macOS/Support/EarshotMac.entitlements" \
  --out "${CHECK_ENTITLEMENTS}"

echo "check-apple: building EarshotMac (Release, ad-hoc signed, without the Keychain group)"
xcodebuild build -scheme EarshotMac -configuration Release -destination 'generic/platform=macOS' \
  "${COMMON[@]}" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES \
  CODE_SIGN_ENTITLEMENTS="${CHECK_ENTITLEMENTS}"

MAC_APP="${DERIVED}/Build/Products/Release/SoundMargin.app"
MAC_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${MAC_APP}/Contents/Info.plist")"
echo "check-apple: checking the signed Mac entitlements (against the check copy)"
codesign --verify --strict "${MAC_APP}"
codesign -d --entitlements - --xml "${MAC_APP}" | plutil -convert xml1 -o "${TMP}/signed.plist" -
python3 -I "${APPS}/ci/apple_config.py" --signed-entitlements "${TMP}/signed.plist" \
  --source "${CHECK_ENTITLEMENTS}" --bundle-id "${MAC_BUNDLE_ID}"

echo "check-apple: checking the bundled privacy manifests"
python3 -I "${APPS}/ci/apple_config.py" \
  --check-manifest "${DERIVED}/Build/Products/Release-iphoneos/EarshotiOS.app/PrivacyInfo.xcprivacy" \
  --platform iOS
python3 -I "${APPS}/ci/apple_config.py" \
  --check-manifest "${DERIVED}/Build/Products/Release-iphoneos/EarshotiOS.app/PlugIns/EarshotShare.appex/PrivacyInfo.xcprivacy" \
  --platform iOSShare
python3 -I "${APPS}/ci/apple_config.py" \
  --check-manifest "${MAC_APP}/Contents/Resources/PrivacyInfo.xcprivacy" --platform macOS

echo "check-apple: checking the built share extension's activation rule"
python3 -I "${APPS}/ci/apple_config.py" \
  --check-activation-rule "${DERIVED}/Build/Products/Release-iphoneos/EarshotiOS.app/PlugIns/EarshotShare.appex/Info.plist"

echo "check-apple: checking the app icons in the built bundles"
python3 -I "${APPS}/ci/app_icon.py" \
  --check-bundle "${DERIVED}/Build/Products/Release-iphoneos/EarshotiOS.app" --platform iOS
python3 -I "${APPS}/ci/app_icon.py" --check-bundle "${MAC_APP}" --platform macOS

echo "check-apple: checking the Debug menu is in Debug builds only"
python3 -I "${APPS}/ci/apple_config.py" \
  --debug-marker "${DERIVED}/Build/Products/Debug/SoundMargin.app/Contents/MacOS" --expect present
python3 -I "${APPS}/ci/apple_config.py" --debug-marker "${MAC_APP}/Contents/MacOS" --expect absent

if [ "${CI:-}" = "true" ]; then
  STATUS="$(git -C "${ROOT}" status --porcelain)"
  if [ -n "${STATUS}" ]; then
    echo "${STATUS}"
    echo "check-apple: the build wrote tracked or unignored files" >&2
    exit 1
  fi
fi
echo "check-apple: OK"
