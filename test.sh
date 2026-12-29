#!/bin/bash
set -eu
cd "$(dirname "$0")"
dir="$(mktemp -d "${TMPDIR:-/tmp}/xiaomimic.XXXXXXXX")"
swiftc -module-cache-path "${SWIFT_MODULECACHE_PATH:-$dir/cache}" -o "$dir/check" $(find Sources -name '*.swift' ! -name 'main.swift') Tests/main.swift
"$dir/check" "$@"
