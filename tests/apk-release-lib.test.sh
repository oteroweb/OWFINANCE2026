#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT_DIR/apk-release-lib.sh"

assert_equals() {
  local actual="$1"
  local expected="$2"
  if [ "$actual" != "$expected" ]; then
    printf 'Expected %q, got %q\n' "$expected" "$actual" >&2
    exit 1
  fi
}

assert_fails() {
  if "$@"; then
    printf 'Expected command to fail: %s\n' "$*" >&2
    exit 1
  fi
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/package.json" <<'EOF'
{
  "name": "owfinancefrontend2025",
  "version": "1.0.26"
}
EOF

assert_equals "$(owf_apk_read_version "$TMP_DIR/package.json")" "1.0.26"
assert_equals "$(owf_apk_gradle_task prod release)" "assembleProdRelease"
assert_equals "$(owf_apk_gradle_task prod debug)" "assembleProdDebug"
assert_equals "$(owf_apk_gradle_task dev debug)" "assembleDevDebug"

ANDROID_DIR="$TMP_DIR/android"
mkdir -p "$ANDROID_DIR/app/build/outputs/apk/prod/release"
printf 'unsigned' > "$ANDROID_DIR/app/build/outputs/apk/prod/release/app-prod-release-unsigned.apk"
FOUND="$(owf_apk_find_output "$ANDROID_DIR" prod release)"
assert_equals "$FOUND" "$ANDROID_DIR/app/build/outputs/apk/prod/release/app-prod-release-unsigned.apk"

# Un APK de flavor distinto no debe resolverse como prod/release
mkdir -p "$ANDROID_DIR/app/build/outputs/apk/release"
printf 'legacy' > "$ANDROID_DIR/app/build/outputs/apk/release/app-release.apk"
FOUND="$(owf_apk_find_output "$ANDROID_DIR" prod release)"
assert_equals "$FOUND" "$ANDROID_DIR/app/build/outputs/apk/prod/release/app-prod-release-unsigned.apk"

HASH="$(owf_apk_sha256 "$FOUND")"
owf_apk_write_checksum_file "$FOUND" "$TMP_DIR/app.sha256" >/dev/null
grep -q "$HASH" "$TMP_DIR/app.sha256"

unset OWF_KEYSTORE_PATH OWF_KEYSTORE_PASSWORD OWF_KEY_ALIAS OWF_KEY_PASSWORD
assert_fails owf_apk_require_signing_env

if owf_apk_is_unsigned "$FOUND"; then
  :
else
  echo "Expected unsigned APK detection to succeed" >&2
  exit 1
fi

echo "apk-release-lib.test.sh OK"
