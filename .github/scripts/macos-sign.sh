#!/usr/bin/env bash
# Developer ID signing and notarization of the macOS release (release.yml).
#
# Secrets (environment variables, all six or none): MACOS_CERT_P12_BASE64, MACOS_CERT_PASSWORD,
# APPLE_TEAM_ID, NOTARY_KEY_ID, NOTARY_ISSUER_ID, NOTARY_KEY_P8_BASE64.
#
# Subcommands (all but detect and cleanup run on macOS runners only):
#   detect                 -> prints/sets mode=developer-id|ad-hoc from the six secrets (works on Linux)
#   setup                  -> temp keychain with the Developer ID cert, notary API key file
#   sign-app <Spool.app>   -> re-sign nested code inside-out, then the app (hardened runtime, timestamp)
#   sign-dmg <file.dmg>    -> sign the disk image
#   notarize <app|dmg>     -> submit (an .app is zipped with ditto), wait, staple, validate
#   verify <app> [dmg]     -> Gatekeeper assessment, fails unless "Notarized Developer ID"
#   cleanup                -> delete the keychain and key files (safe to run when setup never ran)
#
# Secret values are never printed (only their names), and this script never uses `set -x`.
set -euo pipefail

WORK_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/spool-signing"
KEYCHAIN="$WORK_DIR/spool-signing.keychain-db"
NOTARY_KEY="$WORK_DIR/AuthKey.p8"
SECRET_NAMES=(MACOS_CERT_P12_BASE64 MACOS_CERT_PASSWORD APPLE_TEAM_ID NOTARY_KEY_ID NOTARY_ISSUER_ID NOTARY_KEY_P8_BASE64)

usage() {
  echo "usage: $0 detect | setup | sign-app <app> | sign-dmg <dmg> | notarize <app|dmg> | verify <app> [dmg] | cleanup" >&2
}

die() {
  echo "::error::$*" >&2
  exit 1
}

# Dies listing the names (never the values) of the variables that are empty or unset.
require_env() {
  local missing=() n
  for n in "$@"; do
    [[ -n "${!n:-}" ]] || missing+=("$n")
  done
  if ((${#missing[@]} > 0)); then
    die "Missing environment variables: ${missing[*]}"
  fi
}

cmd_detect() {
  local set_count=0 missing=() n mode summary
  for n in "${SECRET_NAMES[@]}"; do
    if [[ -n "${!n:-}" ]]; then
      set_count=$((set_count + 1))
    else
      missing+=("$n")
    fi
  done

  if ((set_count == ${#SECRET_NAMES[@]})); then
    mode=developer-id
    summary="macOS signing: Developer ID + notarized"
    echo "Signing: Developer ID, notarized"
  elif ((set_count == 0)); then
    mode=ad-hoc
    summary="macOS signing: ad-hoc, not notarized (signing secrets not set)"
    echo "::warning title=Unsigned macOS build::Signing secrets are not set: Spool.app is ad-hoc signed and NOT notarized."
  else
    die "Signing secrets incomplete, set all six or none. Missing: ${missing[*]}"
  fi

  echo "mode=$mode" >> "${GITHUB_OUTPUT:-/dev/null}"
  echo "mode=$mode"
  echo "$summary" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
}

# Prints the SHA-1 of the Developer ID Application identity of the team, from the signing keychain.
identity() {
  local id
  id=$(security find-identity -v -p codesigning "$KEYCHAIN" \
    | grep "Developer ID Application: .*(${APPLE_TEAM_ID})" \
    | awk '{print $2}' | head -1 || true)
  [[ -n "$id" ]] || die "No Developer ID Application identity for team $APPLE_TEAM_ID in the certificate: export a Developer ID Application certificate (with its private key), not Apple Development or Distribution."
  echo "$id"
}

notary_args() {
  NOTARY_ARGS=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
}

cmd_setup() {
  require_env "${SECRET_NAMES[@]}"
  umask 077
  rm -rf "$WORK_DIR"
  mkdir -p "$WORK_DIR"

  printf '%s' "$MACOS_CERT_P12_BASE64" | base64 --decode > "$WORK_DIR/cert.p12" \
    || die "MACOS_CERT_P12_BASE64 is not valid base64"

  local kc_pass
  kc_pass=$(openssl rand -base64 24)
  security create-keychain -p "$kc_pass" "$KEYCHAIN"
  security set-keychain-settings -lut 21600 "$KEYCHAIN"
  security unlock-keychain -p "$kc_pass" "$KEYCHAIN"
  security import "$WORK_DIR/cert.p12" -k "$KEYCHAIN" -P "$MACOS_CERT_PASSWORD" -f pkcs12 \
    -T /usr/bin/codesign -T /usr/bin/security >/dev/null \
    || die "Could not import MACOS_CERT_P12_BASE64 (wrong MACOS_CERT_PASSWORD or not a .p12?)"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kc_pass" "$KEYCHAIN" >/dev/null

  # Put the keychain first in the user search list, keeping the existing ones.
  local existing=() line
  while IFS= read -r line; do
    line="${line//\"/}"
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -n "$line" ]] && existing+=("$line")
  done < <(security list-keychains -d user)
  security list-keychains -d user -s "$KEYCHAIN" "${existing[@]}"

  # Developer ID needs its intermediate certificate to build a trusted chain.
  if ! security find-certificate -c "Developer ID Certification Authority" >/dev/null 2>&1; then
    curl -fsSL https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer -o "$WORK_DIR/DeveloperIDG2CA.cer"
    security import "$WORK_DIR/DeveloperIDG2CA.cer" -k "$KEYCHAIN" >/dev/null || true
  fi
  rm -f "$WORK_DIR/cert.p12"

  identity >/dev/null
  echo "Signing identity: Developer ID Application (team $APPLE_TEAM_ID)"

  printf '%s' "$NOTARY_KEY_P8_BASE64" | base64 --decode > "$NOTARY_KEY" \
    || die "NOTARY_KEY_P8_BASE64 is not valid base64"
  notary_args
  xcrun notarytool history "${NOTARY_ARGS[@]}" >/dev/null 2>&1 \
    || die "The App Store Connect API key was rejected (check NOTARY_KEY_ID, NOTARY_ISSUER_ID and NOTARY_KEY_P8_BASE64)"
  echo "Notary API key accepted"
}

# sign_one <path> [extra codesign args]: hardened runtime, secure timestamp.
sign_one() {
  local path="$1"
  shift
  codesign --force --timestamp --options runtime --sign "$SIGN_ID" --keychain "$KEYCHAIN" "$@" "$path"
}

cmd_sign_app() {
  local app="${1:-}"
  [[ -d "$app" ]] || die "App not found: $app"
  require_env APPLE_TEAM_ID
  SIGN_ID=$(identity)

  # Nested code first, deepest paths first (empty today). Sparkle (later PR): Autoupdate and
  # Updater.app are inside Sparkle.framework and are covered by this pass; check Sparkle's docs
  # for the exact list. Entitlements are preserved (Sparkle's Downloader.xpc needs them).
  local nested=() p
  while IFS= read -r p; do
    [[ -n "$p" ]] && nested+=("$p")
  done < <(find "$app/Contents" -mindepth 1 \( -name '*.framework' -o -name '*.dylib' -o -name '*.xpc' -o -name '*.appex' -o -name '*.app' \) -print \
    | awk -F/ '{print NF"\t"$0}' | sort -rn | cut -f2-)
  for p in "${nested[@]+"${nested[@]}"}"; do
    echo "Signing nested code: ${p#"$app"/}"
    sign_one "$p" --preserve-metadata=entitlements
  done

  # Loose executables next to the main one (Helpers, extra binaries in MacOS), if any.
  local main_exe
  main_exe="$app/Contents/MacOS/$(basename "$app" .app)"
  for p in "$app"/Contents/Helpers/* "$app"/Contents/MacOS/*; do
    [[ -f "$p" && "$p" != "$main_exe" ]] || continue
    if file -b "$p" | grep -q 'Mach-O'; then
      echo "Signing helper: ${p#"$app"/}"
      sign_one "$p" --preserve-metadata=entitlements
    fi
  done

  # The app last, with no --entitlements and nothing preserved: an empty entitlement set,
  # which also drops any injected com.apple.security.get-task-allow (notarization rejects it).
  sign_one "$app"

  codesign --verify --strict --deep --verbose=2 "$app"
  local details
  details=$(codesign -dvv "$app" 2>&1)
  echo "$details" | grep -E 'Authority=Developer ID Application|TeamIdentifier|flags|Timestamp' || true
  echo "$details" | grep -q 'runtime' || die "Hardened runtime is not enabled on $(basename "$app")"
  echo "$details" | grep -q 'Timestamp=' || die "No secure timestamp on $(basename "$app")"
  if codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q get-task-allow; then
    die "$(basename "$app") carries get-task-allow, notarization would reject it"
  fi
}

cmd_sign_dmg() {
  local dmg="${1:-}"
  [[ -f "$dmg" ]] || die "Disk image not found: $dmg"
  require_env APPLE_TEAM_ID
  SIGN_ID=$(identity)
  # No --options runtime: a disk image is not code.
  codesign --force --timestamp --sign "$SIGN_ID" --keychain "$KEYCHAIN" "$dmg"
  codesign --verify --verbose=2 "$dmg"
}

cmd_notarize() {
  local target="${1:-}"
  require_env NOTARY_KEY_ID NOTARY_ISSUER_ID
  [[ -e "$target" ]] || die "Nothing to notarize: $target"
  [[ -f "$NOTARY_KEY" ]] || die "Notary API key file missing: run setup first"
  notary_args

  local submit="$target" zipped=""
  if [[ -d "$target" ]]; then
    zipped="$WORK_DIR/$(basename "$target" .app)-notarize.zip"
    ditto -c -k --sequesterRsrc --keepParent "$target" "$zipped"
    submit="$zipped"
  fi

  local rc=0 out status id
  out=$(xcrun notarytool submit "$submit" "${NOTARY_ARGS[@]}" --wait --timeout 1h --output-format json) || rc=$?
  status=$(plutil -extract status raw -o - - <<<"$out" 2>/dev/null || echo unknown)
  id=$(plutil -extract id raw -o - - <<<"$out" 2>/dev/null || echo "")
  echo "Notarization of $(basename "$target"): $status (submission $id)"
  if [[ "$status" != "Accepted" ]]; then
    echo "$out" >&2
    if [[ -n "$id" ]]; then
      xcrun notarytool log "$id" "${NOTARY_ARGS[@]}" >&2 || true
    fi
    die "Notarization failed for $(basename "$target") (status $status, exit $rc)"
  fi

  [[ -z "$zipped" ]] || rm -f "$zipped"
  xcrun stapler staple "$target"
  xcrun stapler validate "$target"
}

cmd_verify() {
  local app="${1:-}" dmg="${2:-}" out
  [[ -d "$app" ]] || die "App not found: $app"
  out=$(spctl --assess --type execute --verbose=4 "$app" 2>&1) || true
  echo "$out"
  grep -q 'source=Notarized Developer ID' <<<"$out" || die "Gatekeeper does not see $(basename "$app") as Notarized Developer ID"

  if [[ -n "$dmg" ]]; then
    out=$(spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg" 2>&1) || true
    echo "$out"
    grep -q 'source=Notarized Developer ID' <<<"$out" || die "Gatekeeper does not see $(basename "$dmg") as Notarized Developer ID"
    xcrun stapler validate "$dmg"
  fi
}

# Never fails, and does nothing where `security` does not exist (Linux).
cmd_cleanup() {
  if command -v security >/dev/null 2>&1; then
    security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK_DIR" || true
}

case "${1:-}" in
  detect) cmd_detect ;;
  setup) cmd_setup ;;
  sign-app) shift; cmd_sign_app "$@" ;;
  sign-dmg) shift; cmd_sign_dmg "$@" ;;
  notarize) shift; cmd_notarize "$@" ;;
  verify) shift; cmd_verify "$@" ;;
  cleanup) cmd_cleanup ;;
  *) usage; exit 2 ;;
esac
