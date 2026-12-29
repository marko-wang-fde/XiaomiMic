#!/bin/bash
# Only fetch immutable upstream resources. Verify bytes before building or copying.
fetch() {
    local repo="$1" rev="$2" file="$3" sha="$4" target="$5" tmp
    tmp="$(mktemp "${target}.XXXXXX")"
    if ! curl --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 8 --max-time 35 \
          "https://raw.githubusercontent.com/$repo/$rev/$file" -o "$tmp" ||
          ! echo "$sha  $tmp" | shasum -a 256 -c - >/dev/null; then
        curl --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 8 --max-time 35 \
          -H "Accept: application/vnd.github.raw+json" \
          "https://api.github.com/repos/$repo/contents/$file?ref=$rev" -o "$tmp" || return 1
    fi
    echo "$sha  $tmp" | shasum -a 256 -c - >/dev/null || return 1
    chmod 644 "$tmp" && mv "$tmp" "$target"
}
