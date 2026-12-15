#!/bin/sh
# Use the same manifest for Xcode and CI. A build from the Xcode GUI has no Node on PATH.
set -eu
if [ "$#" != 2 ] || { [ "$1" != --check ] && [ "$1" != --copy ]; }; then
    echo "usage: scripts/third-party.sh --copy|--check <Xenon.app>" >&2
    exit 2
fi

manifest() { /usr/bin/plutil -extract "$1" raw scripts/third-party.json; }
missing() {
    echo "error: Missing or outdated $1. Please run pnpm install --frozen-lockfile" >&2
    exit 1
}

index=0
while package=$(manifest "$index.package" 2>/dev/null); do
    root=node_modules/$package
    pin=$(/usr/bin/plutil -extract "devDependencies.$package" raw package.json)
    [ -s "$root/package.json" ] || missing "$root"
    case "$pin" in
        github:*) ;; # The frozen lockfile pins the commit and tarball integrity, not an npm version.
        *) [ "$(/usr/bin/plutil -extract version raw "$root/package.json")" = "$pin" ] || missing "$root" ;;
    esac
    destination="$2/$(manifest "$index.destination")"
    if [ "$1" = --copy ]; then mkdir -p "$destination"; fi
    n=0
    count=$(manifest "$index.files")
    while [ "$n" -lt "$count" ]; do
        file=$(manifest "$index.files.$n")
        [ -s "$root/$file" ] || missing "$root/$file"
        if [ "$1" = --copy ]; then
            cp "$root/$file" "$destination/"
        else
            cmp "$root/$file" "$destination/${file##*/}"
        fi
        n=$((n + 1))
    done
    [ "$n" -gt 0 ] || missing "$root files"
    index=$((index + 1))
done
[ "$index" -gt 0 ] || missing scripts/third-party.json
if [ "$1" = --copy ]; then exit 0; fi

cmp LICENSE "$2/LICENSE"
# Settings reads the list as committed, and every component on it has the licence text it names.
cmp XenonApp/Resources/Acknowledgements.json "$2/Acknowledgements.json"
index=0
while /usr/bin/plutil -extract "$index.id" raw "$2/Acknowledgements.json" >/dev/null 2>&1; do
    if file=$(/usr/bin/plutil -extract "$index.licenseFile" raw "$2/Acknowledgements.json" 2>/dev/null) && [ ! -s "$2/$file" ]; then
        echo "error: $file, a licenseFile in Acknowledgements.json, is not in the app" >&2
        exit 1
    fi
    index=$((index + 1))
done
