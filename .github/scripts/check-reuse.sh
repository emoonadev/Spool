#!/usr/bin/env bash
# Reuse and duplication checks: the step to run before opening a PR, and the one CI runs.
#
#   .github/scripts/check-reuse.sh         regenerate docs/catalog, then check
#   .github/scripts/check-reuse.sh --ci    check only (fails when the catalog is stale)
#
# 1. The catalog script's own tests.
# 2. docs/catalog is up to date and every symbol has a description (a /// doc comment).
# 3. No group of enums with the same cases has grown beyond .reuse-baseline.json (the short
#    duplicates jscpd cannot see, such as the load Phase enums).
# 4. Duplicated lines in Sources/ stay under the threshold of .jscpd.json (jscpd needs Node).
set -euo pipefail
cd "$(dirname "$0")/../.."

if [ "${1:-}" != "--ci" ]; then
  python3 .github/scripts/catalog.py
fi

(cd .github/scripts && python3 -m unittest test_catalog)
python3 .github/scripts/catalog.py --check
python3 .github/scripts/catalog.py duplicates

if ! command -v npx >/dev/null; then
  echo "error: npx not found. Install Node.js (https://nodejs.org) to run the duplication check." >&2
  exit 1
fi
npx -y jscpd@5.4.3 --config .jscpd.json
