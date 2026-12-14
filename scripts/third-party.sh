#!/bin/sh
# Check the Xcode product against the frozen install, without relying on Git copies.
set -eu
for package in darkreader spdx-license-list; do
    if [ ! -f "node_modules/$package/package.json" ] ||
       [ "$(/usr/bin/plutil -extract version raw "node_modules/$package/package.json")" != "$(/usr/bin/plutil -extract "devDependencies.$package" raw package.json)" ]; then
        echo "error: Install the pinned $package with pnpm install --frozen-lockfile" >&2
        exit 1
    fi
done
if [ "$#" != 2 ] || [ "$1" != --check ]; then
    echo "usage: scripts/third-party.sh --check <Xenon.app>" >&2
    exit 2
fi
cmp node_modules/darkreader/darkreader.js "$2/darkreader.js"
cmp node_modules/darkreader/LICENSE "$2/DarkReader/LICENSE"
cmp LICENSE "$2/LICENSE"
for license in "$2"/Licenses/*.json; do
    cmp "node_modules/spdx-license-list/licenses/${license##*/}" "$license"
done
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
