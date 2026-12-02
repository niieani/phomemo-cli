#!/usr/bin/env bash
# Builds, signs, notarizes and archives "Phomemo Printer.app".
#
#   scripts/package-macos-app.sh --version 0.1.0 --output-dir dist [--stage STAGE]
#
# Stages: test, build, sign, notarize, verify, archive, all (default).
# Signing reads MACOS_SIGN_IDENTITY; notarization also needs MACOS_NOTARY_KEY_PATH,
# MACOS_NOTARY_KEY_ID and MACOS_NOTARY_ISSUER_ID. MACOS_SIGN_IDENTITY=- signs ad hoc
# for local smoke tests (such a bundle cannot be notarized).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Phomemo Printer"
APP_EXECUTABLE="PhomemoPrinterApp"
CLI_EXECUTABLE="phomemo-printer"
BUNDLE_ID="dev.niieani.phomemo-printer"
SERVICE_LABEL="dev.niieani.phomemo-printer.service"
MIN_SYSTEM_VERSION="15.0"
NOTARY_WAIT_TIMEOUT="30m"

run_with_timeout() {
  local seconds="${1:?missing timeout seconds}"
  shift
  /usr/bin/perl -e 'alarm shift; exec @ARGV' "$seconds" "$@"
}

version=""
output_dir=""
stage="all"
sign_identity="${MACOS_SIGN_IDENTITY:-}"
notary_key="${MACOS_NOTARY_KEY_PATH:-}"
notary_key_id="${MACOS_NOTARY_KEY_ID:-}"
notary_issuer_id="${MACOS_NOTARY_ISSUER_ID:-}"

while (($#)); do
  case "$1" in
    --version) version="${2:?missing version}"; shift 2 ;;
    --output-dir) output_dir="${2:?missing output directory}"; shift 2 ;;
    --stage) stage="${2:?missing stage}"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$version" || -z "$output_dir" ]]; then
  echo "usage: $0 --version VERSION --output-dir PATH [--stage STAGE]" >&2
  exit 2
fi
if [[ ! "$version" =~ ^([0-9]+\.[0-9]+\.[0-9]+)(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "invalid version: $version (expected X.Y.Z or X.Y.Z-prerelease)" >&2
  exit 2
fi
# CFBundleShortVersionString/CFBundleVersion only accept numbers; the full version
# (with any prerelease suffix) goes into PhomemoReleaseVersion, which --version prints.
bundle_version="${BASH_REMATCH[1]}"
case "$stage" in
  all|test|build|sign|notarize|verify|archive) ;;
  *) echo "invalid stage: $stage" >&2; exit 2 ;;
esac

mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"
app_bundle="$output_dir/$APP_NAME.app"
app_contents="$app_bundle/Contents"
archive="$output_dir/Phomemo-Printer_${version}_macOS.zip"

run_tests() {
  echo "release: running Swift tests (10m timeout)" >&2
  run_with_timeout 600 swift test --package-path "$ROOT_DIR" >&2
}

build_bundle() {
  echo "release: building universal binaries (15m timeout)" >&2
  local build_args=(--configuration release --package-path "$ROOT_DIR" --arch arm64 --arch x86_64)
  run_with_timeout 900 swift build "${build_args[@]}" >&2
  local bin_dir
  bin_dir="$(swift build "${build_args[@]}" --show-bin-path)"

  rm -rf "$app_bundle" "$archive"
  mkdir -p "$app_contents/MacOS" "$app_contents/Library/LaunchAgents"
  install -m 0755 "$bin_dir/$APP_EXECUTABLE" "$app_contents/MacOS/$APP_EXECUTABLE"
  install -m 0755 "$bin_dir/$CLI_EXECUTABLE" "$app_contents/MacOS/$CLI_EXECUTABLE"
  install -m 0644 "$ROOT_DIR/packaging/$SERVICE_LABEL.plist" "$app_contents/Library/LaunchAgents/$SERVICE_LABEL.plist"

  cat >"$app_contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$APP_EXECUTABLE</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$bundle_version</string>
  <key>CFBundleVersion</key><string>$bundle_version</string>
  <key>PhomemoReleaseVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_SYSTEM_VERSION</string>
  <key>LSUIElement</key><true/>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Phomemo Printer connects to your paired Phomemo label printer over Bluetooth to print labels.</string>
  <key>NSHumanReadableCopyright</key><string>MIT License, Bazyli Brzoska</string>
</dict>
</plist>
PLIST
  plutil -lint "$app_contents/Info.plist" "$app_contents/Library/LaunchAgents/$SERVICE_LABEL.plist" >&2
  echo "release: built $app_bundle" >&2
}

require_signing_identity() {
  if [[ -z "$sign_identity" ]]; then
    echo "signing requires MACOS_SIGN_IDENTITY (a Developer ID Application identity, or - for ad hoc)" >&2
    exit 1
  fi
}

require_notary_credentials() {
  if [[ -z "$notary_key" || -z "$notary_key_id" || -z "$notary_issuer_id" ]]; then
    echo "notarization requires MACOS_NOTARY_KEY_PATH, MACOS_NOTARY_KEY_ID and MACOS_NOTARY_ISSUER_ID" >&2
    exit 1
  fi
}

sign_bundle() {
  require_signing_identity
  local flags=(--force --options runtime --sign "$sign_identity")
  if [[ "$sign_identity" != "-" ]]; then
    flags+=(--timestamp)
  fi
  echo "release: signing nested CLI, then the app bundle (5m timeout)" >&2
  # Nested executables are signed first; the bundle signature then seals them.
  run_with_timeout 300 codesign "${flags[@]}" --identifier "$BUNDLE_ID.cli" "$app_contents/MacOS/$CLI_EXECUTABLE" >&2
  run_with_timeout 300 codesign "${flags[@]}" "$app_bundle" >&2
  codesign --verify --deep --strict --verbose=2 "$app_bundle" >&2
}

notarize_bundle() {
  require_notary_credentials
  local submission="$output_dir/notary-submission.zip"
  ditto --norsrc --noextattr -c -k --keepParent "$app_bundle" "$submission"
  echo "release: submitting app for notarization ($NOTARY_WAIT_TIMEOUT timeout)" >&2
  xcrun notarytool submit "$submission" \
    --key "$notary_key" --key-id "$notary_key_id" --issuer "$notary_issuer_id" \
    --wait --timeout "$NOTARY_WAIT_TIMEOUT" --output-format json | tee "$output_dir/notary-result.json" >&2
  if ! /usr/bin/plutil -extract status raw -o - "$output_dir/notary-result.json" | grep -qx Accepted; then
    echo "release: notarization was not accepted" >&2
    exit 1
  fi
  xcrun stapler staple "$app_bundle" >&2
  xcrun stapler validate "$app_bundle" >&2
  rm -f "$submission"
}

verify_bundle() {
  echo "release: verifying signature, notarization ticket and Gatekeeper assessment" >&2
  codesign --verify --deep --strict --verbose=2 "$app_bundle" >&2
  codesign --display --verbose=2 "$app_bundle" 2>&1 | grep -E '^(Identifier|Authority|TeamIdentifier|Runtime)' >&2
  xcrun stapler validate "$app_bundle" >&2
  spctl --assess --type execute --verbose=4 "$app_bundle" >&2
  "$app_contents/MacOS/$CLI_EXECUTABLE" --version | grep -qx "$version"
}

archive_bundle() {
  rm -f "$archive"
  ditto --norsrc --noextattr -c -k --keepParent "$app_bundle" "$archive"
  printf '%s\n' "$archive"
}

case "$stage" in
  test) run_tests ;;
  build) build_bundle ;;
  sign) sign_bundle ;;
  notarize) notarize_bundle ;;
  verify) verify_bundle ;;
  archive) archive_bundle ;;
  all)
    run_tests
    build_bundle
    sign_bundle
    notarize_bundle
    verify_bundle
    archive_bundle
    ;;
esac
