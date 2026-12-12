import { readFileSync, writeFileSync } from "node:fs";
import { Script } from "node:vm";

const source = new URL("../node_modules/darkreader/", import.meta.url);
const resources = new URL("../XenonApp/Resources/", import.meta.url);
const read = (name) => readFileSync(new URL(name, source), "utf8").replaceAll("\r\n", "\n");
const { version } = JSON.parse(read("package.json"));
const { devDependencies } = JSON.parse(readFileSync(new URL("../package.json", import.meta.url)));
if (devDependencies.darkreader !== version) throw new Error("Install the pinned Dark Reader package first");

function bundle(name, content) {
  const file = new URL(name, resources);
  if (!process.argv.includes("--check")) writeFileSync(file, content);
  else if (readFileSync(file, "utf8") !== content) throw new Error(name + " is stale. Run node scripts/darkreader.mjs");
}

// The npm distribution is formatted. Strip indentation and blank lines, retaining line breaks
// for automatic semicolon insertion and preserving template literals.
const script = read("darkreader.js").replace(/`(?:\\.|[^`\\])*`|^[ \t]+|^\n/gm, match => match.startsWith("`") ? match : "");
new Script(script);
bundle("darkreader.js", script);
bundle("DarkReader-LICENSE.txt", read("LICENSE"));
