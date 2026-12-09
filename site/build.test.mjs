import { after, test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { build } from "./build.mjs";

const output = mkdtempSync(join(tmpdir(), "xenon-site-"));
const read = (file) => readFileSync(join(output, file), "utf8");
build(output);
const pages = readdirSync(output).filter((file) => file.endsWith(".html"));
after(() => rmSync(output, { recursive: true, force: true }));

// The privacy policy says this site loads nothing from other sites.
for (const page of pages) {
  test(`${page} loads every script, style and image from this site`, () => {
    const loads = [
      ...read(page).matchAll(/<(?:script|img|iframe|video|audio|source)\b[^>]*\bsrc="([^"]*)"/gu),
      ...read(page).matchAll(/<link\b[^>]*\bhref="([^"]*)"/gu),
      ...read("style.css").matchAll(/url\(\s*["']?([^"')]*)/gu),
      ...read("style.css").matchAll(/@import\s+["']([^"']*)/gu),
    ].map((match) => match[1]);
    assert.ok(loads.length > 0);
    for (const url of loads) assert.match(url, /^\/(?!\/)/u, url);
  });

  test(`${page} fills every placeholder in the layout`, () => {
    assert.doesNotMatch(read(page), /\{\{\w+\}\}/u);
  });
}
