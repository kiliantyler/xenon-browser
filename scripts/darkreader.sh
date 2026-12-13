#!/bin/sh
# Check the Xcode product against the frozen install, without relying on Git copies.
set -eu
package=node_modules/darkreader
if [ ! -f "$package/package.json" ] ||
   [ "$(/usr/bin/plutil -extract version raw "$package/package.json")" != "$(/usr/bin/plutil -extract devDependencies.darkreader raw package.json)" ]; then
    echo "error: Install the pinned Dark Reader with pnpm install --frozen-lockfile" >&2
    exit 1
fi
if [ "$#" != 2 ] || [ "$1" != --check ]; then
    echo "usage: scripts/darkreader.sh --check <Xenon.app>" >&2
    exit 2
fi
cmp "$package/darkreader.js" "$2/darkreader.js"
cmp "$package/LICENSE" "$2/DarkReader/LICENSE"
cmp LICENSE "$2/LICENSE"
