#!/usr/bin/env bash
# Puts the files into the release of a tag. If somebody already made that release,
# it keeps its title and text, and gets the notes below them. Otherwise this makes a
# draft. Running it again replaces the files and adds nothing twice.
set -euo pipefail
tag=$1 version=$2 notes=$3 files=$4
mark='<!-- downloads -->'
{
  echo "$mark"
  sed "s|{version}|$version|g; s|{repo}|$GITHUB_REPOSITORY|g" "$notes"
} > notes.md

# Asks for the whole list, so that a failed request does not look like "none".
found=$(gh release list --limit 100 --json tagName --jq ".[] | select(.tagName == \"$tag\") | .tagName")
if [ -z "$found" ]; then
  echo "No release for $tag yet, so this makes a draft"
  gh release create "$tag" "$files"/* --draft --verify-tag \
    --title "ctrlcv $version" --notes-file notes.md
  exit
fi

echo "Adding the files to the release of $tag"
gh release upload "$tag" "$files"/* --clobber
gh release view "$tag" --json body --jq .body > body.md
if ! grep -qF "$mark" body.md; then
  { cat body.md; echo; cat notes.md; } > all.md
  gh release edit "$tag" --notes-file all.md
fi
