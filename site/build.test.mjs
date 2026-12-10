import { after, test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { join, relative } from "node:path";
import { tmpdir } from "node:os";

import { build, parseReleaseBody, wantsBuild } from "./build.mjs";

function collectHtml(root, dir = root) {
  const files = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = join(dir, entry.name);
    if (entry.isDirectory()) files.push(...collectHtml(root, full));
    else if (entry.name.endsWith(".html")) files.push(relative(root, full));
  }
  return files.sort();
}

const output = mkdtempSync(join(tmpdir(), "xenon-site-"));
const read = (file) => readFileSync(join(output, file), "utf8");
build(output);
const pages = collectHtml(output);
after(() => rmSync(output, { recursive: true, force: true }));

// The privacy policy says this site loads nothing from other sites.
for (const page of pages) {
  test(`${page} loads every script, style and image from this site`, () => {
    const loads = [
      ...read(page).matchAll(/<(?:script|img|iframe|video|audio|source)\b[^>]*\bsrc="([^"]*)"/gu),
      ...read(page).matchAll(/<link\b[^>]*\bhref="([^"]*)"/gu),
      ...read("style.css").matchAll(/url\(\s*["']?([^"')]*)/gu),
      ...read("style.css").matchAll(/@import\s+["']([^"']*)/gu),
    ]
      .filter((match) => !/\brel="canonical"/u.test(match[0]))
      .map((match) => match[1]);
    assert.ok(loads.length > 0);
    for (const url of loads) assert.match(url, /^\/(?!\/)/u, url);
  });

  test(`${page} fills every placeholder in the layout`, () => {
    assert.doesNotMatch(read(page), /\{\{\w+\}\}/u);
  });
}

test("changelog builds per-version static pages, latest, and index.json", () => {
  assert.ok(pages.includes("changelog.html"));
  assert.ok(pages.includes("changelog/0.2.0/index.html"));
  assert.ok(pages.includes("changelog/0.1.0/index.html"));
  assert.ok(pages.includes("changelog/latest/index.html"));

  const manifest = JSON.parse(read("changelog/index.json"));
  assert.equal(manifest.latest, "0.2.0");
  assert.deepEqual(
    manifest.releases.map((r) => r.url),
    ["/changelog/0.2.0", "/changelog/0.1.0"]
  );
  assert.match(read("changelog/latest/index.html"), /rel="canonical" href="https:\/\/xenonbrowser\.com\/changelog\/0\.2\.0"/u);
  assert.match(read("changelog/0.2.0/index.html"), /Xenon 0\.2\.0/u);
});

test("parseReleaseBody keeps only user-facing app changes, supports both PR formats, and escapes HTML", () => {
  const parsed = parseReleaseBody([
    "## What's Changed",
    "* feat: add <script>safe</script> changelog (XEN-99) by @kiliantyler in https://github.com/kiliantyler/xenon-browser/pull/42",
    "* feat(site): update marketing copy (#99)",
    "* fix: stop photo inversion in `Dark Page` ([#39](https://github.com/kiliantyler/xenon-browser/pull/39))",
    "* ci: run routed checks by @kiliantyler in https://github.com/kiliantyler/xenon-browser/pull/2",
    "* build: add Xenon Dev target (#11)",
    "## New Contributors",
    "* @kiliantyler made their first contribution",
    "**Full Changelog**: https://github.com/kiliantyler/xenon-browser/compare/v0.1.0...v0.2.0",
  ].join("\n"));

  assert.deepEqual(
    parsed.sections.map((s) => s.title),
    ["What's new", "Fixes"]
  );
  assert.equal(parsed.sections[0].items.length, 1);
  assert.equal(parsed.sections[0].items[0].text, "Add <script>safe</script> changelog");
  assert.equal(parsed.sections[0].items[0].pr, 42);
  assert.equal(parsed.sections[1].items[0].pr, 39);
  assert.equal(parsed.compareUrl, "https://github.com/kiliantyler/xenon-browser/compare/v0.1.0...v0.2.0");

  const temp = mkdtempSync(join(tmpdir(), "xenon-site-xss-"));
  try {
    build(temp, {
      releases: [
        {
          tag_name: "v9.9.9",
          published_at: "2026-12-10T00:00:00Z",
          body: "* feat: escape <img src=x onerror=alert(1)> safely",
        },
      ],
    });
    const html = readFileSync(join(temp, "changelog/9.9.9/index.html"), "utf8");
    assert.doesNotMatch(html, /<img src=x/u);
    assert.match(html, /&lt;img src=x onerror=alert\(1\)&gt;/u);
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
});

test("a build is wanted when the site changed or a release is missing from the published changelog", () => {
  const releases = [{ tag_name: "v1.0.0" }, { tag_name: "v0.2.0" }, { tag_name: "v1.1.0", draft: true }];
  assert.equal(wantsBuild({ changed: false, releases, published: ["1.0.0", "0.2.0"] }), false);
  // The release workflow's deploy hook builds a commit that left site/ alone.
  assert.equal(wantsBuild({ changed: false, releases, published: ["0.2.0"] }), true);
  assert.equal(wantsBuild({ changed: true, releases: [], published: [] }), true);
});

test("a release note shows the punctuation it escapes for Markdown, without the backslash", () => {
  const dir = mkdtempSync(join(tmpdir(), "xenon-site-notes-"));
  after(() => rmSync(dir, { recursive: true, force: true }));
  build(dir, { releases: [{ tag_name: "v9.9.9", body: "### New\n\n- Settings \\> About shows the licence, as `a\\>b` stays.\n" }] });
  const page = readFileSync(join(dir, "changelog/9.9.9/index.html"), "utf8");
  assert.match(page, /Settings &gt; About shows the licence, as <code>a\\&gt;b<\/code> stays\./u);
});

test("parseReleaseBody orders new features first, then changed, then fixed", () => {
  for (const [body, expected] of [
    [
      "### Fixed\n\n- Fix a bug.\n\n### Changed\n\n- Change a control.\n\n### New\n\n- Add a feature.\n\n### Security\n\n- Harden parsing.\n",
      ["New", "Changed", "Fixed", "Security"],
    ],
    [
      "## Fixed\n* Fix a bug.\n\n## Changed\n* Change a control.\n\n## What's New\n* Add a feature.\n",
      ["What's new", "Changed", "Fixed"],
    ],
  ]) {
    assert.deepEqual(
      parseReleaseBody(body).sections.map((section) => section.title),
      expected
    );
  }
});
