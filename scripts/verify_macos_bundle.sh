#!/usr/bin/env bash
#
# verify_macos_bundle.sh
#
# Smoke-test the macOS build of signtoken_desktop. Validates bundle structure,
# embedded helper + extension, plist values, code signing identity and a few
# critical entitlements. Designed to catch regressions in project.pbxproj or
# entitlement files that compile cleanly but break the runtime contract.
#
# Usage:
#   scripts/verify_macos_bundle.sh                       # checks Debug build
#   scripts/verify_macos_bundle.sh <path-to-app-bundle>  # checks given bundle
#
# Exits 0 only when every check passes; otherwise 1. Detailed output is
# always printed to stdout.

set -euo pipefail

# --- expected values (single source of truth) -------------------------------

EXPECTED_TEAM="SY9CHW6UF7"
EXPECTED_RUNNER_BUNDLE_ID="br.com.certisign.signtoken"
EXPECTED_EXTENSION_BUNDLE_ID="br.com.certisign.signtoken.CertTokenExtension"
EXPECTED_HELPER_BUNDLE_ID="br.com.certisign.signtoken.PasswordPromptAgent"
EXPECTED_EXTENSION_POINT="com.apple.ctk-tokens"
EXPECTED_KEYCHAIN_GROUP_FRAGMENT="signtoken.shared"

# --- args / paths -----------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
DEFAULT_APP="$PROJECT_ROOT/build/macos/Build/Products/Debug/signtoken_desktop.app"
APP_PATH="${1:-$DEFAULT_APP}"

# --- output helpers ---------------------------------------------------------

if [[ -t 1 ]]; then
  RED=$'\033[31m'; GREEN=$'\033[32m'; BOLD=$'\033[1m'; RESET=$'\033[0m'
else
  RED=""; GREEN=""; BOLD=""; RESET=""
fi

CHECKS_PASSED=0
CHECKS_FAILED=0

pass()    { echo "  ${GREEN}✓${RESET} $1"; CHECKS_PASSED=$((CHECKS_PASSED + 1)); }
fail()    { echo "  ${RED}✗${RESET} $1"; CHECKS_FAILED=$((CHECKS_FAILED + 1)); }
section() { echo; echo "${BOLD}$1${RESET}"; }
die()     { echo "${RED}error:${RESET} $*" >&2; exit 2; }

require_file() {
  if [[ -f "$1" ]]; then pass "exists: ${1#$APP_PATH/}"; else fail "missing file: ${1#$APP_PATH/}"; fi
}

require_dir() {
  if [[ -d "$1" ]]; then pass "exists: ${1#$APP_PATH/}"; else fail "missing dir:  ${1#$APP_PATH/}"; fi
}

require_macho() {
  local path="$1"
  if [[ ! -f "$path" ]]; then
    fail "missing binary: ${path#$APP_PATH/}"
    return
  fi
  if file "$path" | grep -q "Mach-O"; then
    pass "Mach-O binary: ${path#$APP_PATH/}"
  else
    fail "not Mach-O: ${path#$APP_PATH/}"
  fi
}

plist_get() {
  /usr/bin/plutil -extract "$2" raw -o - "$1" 2>/dev/null
}

require_plist_lint() {
  if /usr/bin/plutil -lint "$1" >/dev/null 2>&1; then
    pass "plist lint: ${1#$APP_PATH/}"
  else
    fail "plist lint failed: ${1#$APP_PATH/}"
  fi
}

require_plist_value() {
  local plist="$1" key="$2" expected="$3"
  local actual; actual="$(plist_get "$plist" "$key" || true)"
  if [[ "$actual" == "$expected" ]]; then
    pass "$key = $expected  (${plist#$APP_PATH/})"
  else
    fail "$key = '$actual', expected '$expected'  (${plist#$APP_PATH/})"
  fi
}

require_plist_true() {
  local plist="$1" key="$2"
  local actual; actual="$(plist_get "$plist" "$key" || true)"
  if [[ "$actual" == "true" ]]; then
    pass "$key = true  (${plist#$APP_PATH/})"
  else
    fail "$key = '$actual', expected 'true'  (${plist#$APP_PATH/})"
  fi
}

require_codesign_team() {
  local target="$1"
  if [[ ! -e "$target" ]]; then
    fail "codesign target missing: ${target#$APP_PATH/}"
    return
  fi
  local team
  # The `|| true` keeps the pipeline from aborting under `set -o pipefail`
  # when codesign fails (e.g. target unsigned). We classify the failure
  # ourselves below based on the captured team string.
  team="$(codesign -dv "$target" 2>&1 | awk -F= '/TeamIdentifier/{print $2}' || true)"
  if [[ "$team" == "$EXPECTED_TEAM" ]]; then
    pass "codesign team $EXPECTED_TEAM: ${target#$APP_PATH/}"
  else
    fail "codesign team for ${target#$APP_PATH/}: '$team' (expected '$EXPECTED_TEAM')"
  fi
}

require_codesign_verify_deep() {
  if codesign --verify --deep --strict "$1" >/dev/null 2>&1; then
    pass "codesign --verify --deep --strict: ${1#$APP_PATH/}"
  else
    fail "codesign --verify --deep --strict failed: ${1#$APP_PATH/}"
    # Print the diagnostic detail indented; tolerate non-zero exits so the
    # script keeps walking the remaining checks.
    codesign --verify --deep --strict --verbose=2 "$1" 2>&1 | sed 's/^/    /' || true
  fi
}

require_entitlement_contains() {
  local target="$1" needle="$2"
  local ents
  if ! ents="$(codesign -d --entitlements :- "$target" 2>/dev/null)"; then
    fail "could not read entitlements of ${target#$APP_PATH/}"
    return
  fi
  if grep -q "$needle" <<<"$ents"; then
    pass "entitlement contains '$needle'  (${target#$APP_PATH/})"
  else
    fail "entitlement missing '$needle'  (${target#$APP_PATH/})"
  fi
}

# --- preflight --------------------------------------------------------------

[[ -d "$APP_PATH" ]] || die "app bundle not found: $APP_PATH (run \`flutter build macos\` first)"

echo "${BOLD}→ verifying${RESET} $APP_PATH"

# --- 1. bundle structure ----------------------------------------------------

section "1) bundle structure"

RUNNER_BIN="$APP_PATH/Contents/MacOS/signtoken_desktop"
EXT_BUNDLE="$APP_PATH/Contents/PlugIns/CertTokenExtension.appex"
EXT_BIN="$EXT_BUNDLE/Contents/MacOS/CertTokenExtension"
HELPER_BUNDLE="$APP_PATH/Contents/Helpers/PasswordPromptAgent.app"
HELPER_BIN="$HELPER_BUNDLE/Contents/MacOS/PasswordPromptAgent"

RUNNER_PLIST="$APP_PATH/Contents/Info.plist"
EXT_PLIST="$EXT_BUNDLE/Contents/Info.plist"
HELPER_PLIST="$HELPER_BUNDLE/Contents/Info.plist"

require_macho "$RUNNER_BIN"
require_dir   "$EXT_BUNDLE"
require_macho "$EXT_BIN"
require_dir   "$HELPER_BUNDLE"
require_macho "$HELPER_BIN"
require_file  "$RUNNER_PLIST"
require_file  "$EXT_PLIST"
require_file  "$HELPER_PLIST"

# --- 2. plist values --------------------------------------------------------

section "2) plist values"

require_plist_lint  "$RUNNER_PLIST"
require_plist_lint  "$EXT_PLIST"
require_plist_lint  "$HELPER_PLIST"

require_plist_value "$RUNNER_PLIST" "CFBundleIdentifier" "$EXPECTED_RUNNER_BUNDLE_ID"

require_plist_value "$EXT_PLIST"    "CFBundleIdentifier"                          "$EXPECTED_EXTENSION_BUNDLE_ID"
require_plist_value "$EXT_PLIST"    "NSExtension.NSExtensionPointIdentifier"      "$EXPECTED_EXTENSION_POINT"
require_plist_value "$EXT_PLIST"    "NSExtension.NSExtensionAttributes.com\\.apple\\.ctk\\.class-id" "$EXPECTED_EXTENSION_BUNDLE_ID"

require_plist_value "$HELPER_PLIST" "CFBundleIdentifier" "$EXPECTED_HELPER_BUNDLE_ID"
require_plist_true  "$HELPER_PLIST" "LSUIElement"

# --- 3. code signing --------------------------------------------------------

section "3) code signing"

require_codesign_team "$APP_PATH"
require_codesign_team "$EXT_BUNDLE"
require_codesign_team "$HELPER_BUNDLE"
require_codesign_verify_deep "$APP_PATH"

# --- 4. entitlements --------------------------------------------------------

section "4) entitlements"

require_entitlement_contains "$APP_PATH"     "$EXPECTED_KEYCHAIN_GROUP_FRAGMENT"
require_entitlement_contains "$APP_PATH"     "com.apple.security.smartcard"
require_entitlement_contains "$HELPER_BUNDLE" "com.apple.security.app-sandbox"

# --- summary ----------------------------------------------------------------

section "summary"
echo "  ${GREEN}passed:${RESET} $CHECKS_PASSED"
if [[ $CHECKS_FAILED -gt 0 ]]; then
  echo "  ${RED}failed:${RESET} $CHECKS_FAILED"
  exit 1
fi
echo "  ${GREEN}all checks passed${RESET}"
exit 0
