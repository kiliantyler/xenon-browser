#!/usr/bin/env node
// `node scripts/filter-lists.cjs`: fetches the editions of EasyList and EasyPrivacy that ship in the app, into
// XenonApp/Resources/FilterLists. The app fetches newer ones for itself; these serve a first launch and offline.
"use strict";

const { writeFileSync } = require("node:fs");
const { join } = require("node:path");

(async () => {
  for (const name of ["easylist", "easyprivacy"]) {
    const response = await fetch(`https://easylist.to/easylist/${name}.txt`, { signal: AbortSignal.timeout(60000) });
    const text = await response.text();
    if (!response.ok || !text.startsWith("[Adblock")) throw new Error(`${name}: not a filter list (${response.status})`);
    writeFileSync(join(__dirname, "../XenonApp/Resources/FilterLists", `${name}.txt`), text);
    console.log(name, text.match(/^! Version: (.*)$/m)?.[1], text.split("\n").length, "lines");
  }
})();
