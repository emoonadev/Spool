#!/bin/bash
# Signs the live checks' TEST Google account in and stores its session in GitHub secrets.
#
#   .github/scripts/live-login.sh [owner/repo]
#
# Run it once on a Mac, and again when the live checks report "reconnect". Never use a personal
# account: the session gives access to the whole Google account.
set -euo pipefail
cd "$(dirname "$0")/../.."

REPO=${1:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}
BUILD=$(mktemp -d)
trap 'rm -rf "$BUILD"' EXIT

echo "Building the sign-in window..."
swiftc -swift-version 6 -o "$BUILD/live-login" \
  .github/scripts/live-login/main.swift Sources/Auth/AuthCookies.swift Sources/Auth/LoginView.swift

echo "Sign in with the TEST account in the window that opens."
SESSION=$("$BUILD/live-login" 2>/dev/null) || { echo "Cancelled: nothing was changed." >&2; exit 1; }
[ -n "$SESSION" ] || { echo "No session found: nothing was changed." >&2; exit 1; }

# The key encrypts the refreshed session the workflow keeps in its cache between runs.
openssl rand -hex 32 | gh secret set LIVE_SESSION_KEY --repo "$REPO"
printf '%s' "$SESSION" | gh secret set LIVE_SESSION --repo "$REPO"
echo "Done: the session is in $REPO's secrets. The next live check uses it."
