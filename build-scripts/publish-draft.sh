#!/usr/bin/env bash
# Publishes a draft: moves it to posts/ under today's date, commits the move
# and pushes. The commit holds the draft as it is on disk and nothing else.
#
# usage: build-scripts/publish-draft.sh drafts/YYYY-MM-DD-slug.md
set -euo pipefail

usage="usage: $0 drafts/YYYY-MM-DD-slug.md"
name=$(basename "${1:?$usage}")
if [[ ! $name =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}-(.+)$ ]]; then
    echo "error: $name is not named YYYY-MM-DD-slug" >&2
    echo "$usage" >&2
    exit 1
fi
slug=${BASH_REMATCH[1]}

cd "$(dirname "$0")/.."
draft="drafts/$name"
post="posts/$(date +%F)-$slug"

git mv "$draft" "$post"
git commit --message "Publish ${slug%.*}" -- "$draft" "$post"
git push
