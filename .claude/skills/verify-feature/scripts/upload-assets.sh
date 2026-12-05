#!/bin/bash
# Publish a verification run's captures to the branch assets/<run>, so they can be opened on a
# phone: the branch's README shows them all.
#
#   upload-assets.sh build/verify/<run> <capture relative to the run>...
#
# The repository is PUBLIC. Pass only captures you have opened and found free of personal data.
# The branch holds nothing but the captures; the checkout and its index are not touched. Running
# it again for the same run adds to the branch.
set -euo pipefail

usage="usage: upload-assets.sh <run-dir> <capture>..."
run=${1:?$usage}
shift
[[ $# -gt 0 ]] || { echo "$usage" >&2; exit 2; }
run=${run%/}
name=$(basename "$run")
branch="assets/$name"

for file in "$@"; do
    case "$file" in
        /* | *..*) echo "path must stay inside the run: $file" >&2; exit 2 ;;
        *.png | *.jpg | *.mp4) ;;
        *) echo "captures only (png, jpg, mp4), never logs or reports: $file" >&2; exit 2 ;;
    esac
    [[ -f "$run/$file" ]] || { echo "no such capture: $run/$file" >&2; exit 2; }
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GIT_INDEX_FILE="$work/index"

parent=()
if git ls-remote --exit-code --heads origin "$branch" >/dev/null; then
    git fetch --quiet origin "refs/heads/$branch"
    tip=$(git rev-parse FETCH_HEAD)
    git read-tree "$tip"
    parent=(-p "$tip")
fi

for file in "$@"; do
    blob=$(git hash-object -w "$run/$file")
    git update-index --add --cacheinfo "100644,$blob,$file"
done

{
    echo "# $name"
    echo
    echo "Verification captures, not part of the app. This branch can be deleted at any time."
    git ls-files | while IFS= read -r file; do
        case "$file" in
            *.png | *.jpg) printf '\n**%s**\n\n<img src="%s" width="300">\n' "$file" "$file" ;;
            *.mp4) printf '\n**[%s](%s)**\n' "$file" "$file" ;;
        esac
    done
} >"$work/README.md"
blob=$(git hash-object -w "$work/README.md")
git update-index --add --cacheinfo "100644,$blob,README.md"

tree=$(git write-tree)
commit=$(git commit-tree "$tree" ${parent[@]+"${parent[@]}"} -m "Add verification captures for $name" \
    ${ASSETS_TRAILER:+-m "$ASSETS_TRAILER"})
git push --quiet origin "${commit}:refs/heads/${branch}"

web=$(git remote get-url origin | sed -E 's#^git@github\.com:#https://github.com/#; s#\.git$##')
echo "$web/tree/$branch"
