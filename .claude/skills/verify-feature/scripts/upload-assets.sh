#!/bin/bash
# Publish a verification run's captures to the branch assets/<run> and embed them in the pull
# request: the branch holds the files (nothing is added to the app's history), and a Markdown
# block with the images is written to <run>/pr-assets.md, ready to go in a PR body.
#
#   upload-assets.sh [--pr <number>] [--dry-run] build/verify/<run> <capture relative to the run>...
#
#   --pr <number>   the PR already exists: also post the block as a comment on it.
#   (no --pr)       the PR does not exist yet: put pr-assets.md in the body when opening it.
#   --dry-run       build the block only; push nothing, comment nothing.
#
# The repository is PUBLIC. Pass only captures you have opened and found free of personal data.
# The branch holds nothing but the captures; the checkout and its index are not touched. Running
# it again for the same run adds to the branch.
set -euo pipefail

usage="usage: upload-assets.sh [--pr <number>] [--dry-run] <run-dir> <capture>..."
pr="" dry=0
while [[ ${1:-} == --* ]]; do
    case "$1" in
        --pr) pr=${2:?$usage}; [[ $pr =~ ^[0-9]+$ ]] || { echo "--pr needs a number" >&2; exit 2; }; shift 2 ;;
        --dry-run) dry=1; shift ;;
        *) echo "$usage" >&2; exit 2 ;;
    esac
done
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
web=$(git remote get-url origin | sed -E 's#^git@github\.com:#https://github.com/#; s#\.git$##')
repo=${web#https://github.com/}

# The block for the PR: every capture on the branch, as images the PR page shows inline.
{
    echo "## Verification"
    echo
    echo "Captured from the running app. The files live on the branch [\`$branch\`]($web/tree/$branch), not in the app's history."
    git ls-files | while IFS= read -r file; do
        raw="https://raw.githubusercontent.com/$repo/$branch/$file"
        case "$file" in
            *.png | *.jpg) printf '\n**%s**\n\n<img src="%s" width="300">\n' "$file" "$raw" ;;
            *.mp4) printf '\n**[%s](%s)**\n' "$file" "$raw" ;;
        esac
    done
} >"$run/pr-assets.md"

if [[ $dry -eq 1 ]]; then
    echo "dry run: nothing pushed. Block: $run/pr-assets.md"
    exit 0
fi

git push --quiet origin "${commit}:refs/heads/${branch}"
if [[ -n $pr ]]; then
    gh pr comment "$pr" --body-file "$run/pr-assets.md" >/dev/null
    echo "posted on PR #$pr"
fi
echo "$web/tree/$branch"
echo "block for a PR body: $run/pr-assets.md"
