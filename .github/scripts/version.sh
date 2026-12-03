#!/bin/bash
# Prints the version set in project.yml. Fails unless every app target has the same
# MAJOR.MINOR.PATCH.
#   --unreleased   also fails unless it is above the latest released tag
set -euo pipefail

VERSIONS=$(awk '/^ *MARKETING_VERSION:/ {gsub(/"/, "", $2); print $2}' project.yml | sort -u)
if ! [[ "$VERSIONS" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "::error::MARKETING_VERSION in project.yml must be the same MAJOR.MINOR.PATCH for both targets (got: ${VERSIONS//$'\n'/, })" >&2
  exit 1
fi

if [ "${1:-}" = "--unreleased" ]; then
  LATEST=$(git tag -l 'v*' | sed -nE 's/^v([0-9]+\.[0-9]+\.[0-9]+)$/\1/p' | sort -V | tail -n 1)
  HIGHEST=$(printf '%s\n%s\n' "${LATEST:-0.0.0}" "$VERSIONS" | sort -V | tail -n 1)
  if [ "$VERSIONS" = "$LATEST" ] || [ "$HIGHEST" != "$VERSIONS" ]; then
    echo "::error::Version $VERSIONS is not above the latest release $LATEST: bump MARKETING_VERSION in project.yml (AGENTS.md, rule 2)" >&2
    exit 1
  fi
fi

echo "$VERSIONS"
