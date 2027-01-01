#!/usr/bin/env bash
# Publishes a draft: moves it to posts/ under today's date, with its Spanish
# version when it has one, commits the move and pushes. The commit holds the
# draft as it is on disk and nothing else. A draft that the build would refuse
# as a post, such as one whose Spanish version is not accepted, is left as it is.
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

# The generator holds the rule, the same one that the build applies to a post.
stack exec site -- translate --check "$draft"

moved=("$draft" "$post")
git mv "$draft" "$post"
# Where a translation is: see Translation.hs. Its fingerprint is of the text
# of the post, so the new date keeps it accepted.
translation="drafts/translations/$name"
if [[ -e $translation ]]; then
    published="posts/translations/$(basename "$post")"
    mkdir -p "$(dirname "$published")"
    git mv "$translation" "$published"
    moved+=("$translation" "$published")
fi
git commit --message "Publish ${slug%.*}" -- "${moved[@]}"
git push
