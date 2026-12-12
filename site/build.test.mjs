import { after, test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join, relative } from "node:path";
import { tmpdir } from "node:os";

import { build, buildAppBundle, normalizeIntakeOrigin, parseReleaseBody, wantsBuild } from "./build.mjs";
import { message as supportMessage, send as sendSupportReport } from "./src/support.js";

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

test("the deployed changelog stays current when another build revises an existing version", () => {
  const dir = mkdtempSync(join(tmpdir(), "xenon-release-"));
  after(() => rmSync(dir, { recursive: true, force: true }));
  const releases = [{ tag_name: "v1.0.0", body: "### New\n- Save tabs." }, { tag_name: "v1.1.0", draft: true }];
  build(dir, { releases });
  const published = JSON.parse(readFileSync(join(dir, "changelog/index.json"), "utf8")).releases;
  assert.equal(wantsBuild({ changed: false, releases, published }), false);
  assert.equal(wantsBuild({ changed: false, releases, published: [] }), true);
  assert.equal(wantsBuild({ changed: true, releases: [], published: [] }), true);
  releases[0].body += "\n\n### Fixed\n- Restore tabs.\n\n<!-- testflight-build:2 " + "a".repeat(40) + " -->";
  assert.equal(wantsBuild({ changed: false, releases, published }), true);
  build(dir, { releases });
  const page = readFileSync(join(dir, "changelog/1.0.0/index.html"), "utf8");
  assert.match(page, /Restore tabs\./);
  assert.doesNotMatch(page, /testflight-build/);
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

test("buildAppBundle caps at 4 releases, prepends the current release, copies raw assets, and rewrites site links", () => {
  const dir = mkdtempSync(join(tmpdir(), "xenon-app-bundle-"));
  after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(join(dir, "README.md"), "placeholder\n");
  writeFileSync(join(dir, "stale.html"), "old");

  const prior = [
    { tag_name: "v1.3.0", published_at: "2026-12-09T00:00:00Z", body: "### New\n\n- Release 1.3.0.\n" },
    { tag_name: "v1.2.0", published_at: "2026-12-08T00:00:00Z", body: "### New\n\n- Release 1.2.0.\n" },
    { tag_name: "v1.1.0", published_at: "2026-12-07T00:00:00Z", body: "### New\n\n- Release 1.1.0.\n" },
    { tag_name: "v1.0.0", published_at: "2026-12-06T00:00:00Z", body: "### New\n\n- Release 1.0.0.\n" },
  ];

  buildAppBundle(dir, {
    releases: prior,
    current: {
      version: "1.4.0",
      tag: "v1.4.0-rc.1",
      prerelease: true,
      publishedAt: "2026-12-10T00:00:00Z",
      body: "### New\n\n- Read What's New offline.\n",
    },
    limit: 4,
  });

  const entries = readdirSync(dir).sort();
  assert.deepEqual(entries, [
    "1.1.0.html",
    "1.2.0.html",
    "1.3.0.html",
    "1.4.0.html",
    "README.md",
    "fonts",
    "icon.png",
    "index.html",
    "stars.svg",
    "style.css",
    "warp.svg",
  ]);
  assert.deepEqual(readdirSync(join(dir, "fonts")).sort(), ["Unbounded.woff2"]);

  const css = readFileSync(join(dir, "style.css"), "utf8");
  assert.match(css, /url\("\/fonts\/Unbounded\.woff2"\)/u);
  assert.match(css, /url\("\/stars\.svg"\)/u);
  assert.match(css, /url\("\/warp\.svg"\)/u);
  assert.doesNotMatch(css, /data:.*;base64,/u);

  const currentHtml = readFileSync(join(dir, "1.4.0.html"), "utf8");
  assert.match(currentHtml, /Xenon 1\.4\.0/u);
  assert.match(currentHtml, /Read What's New offline\./u);
  assert.match(currentHtml, /href="https:\/\/github\.com\/kiliantyler\/xenon-browser\/releases\/tag\/v1\.4\.0-rc\.1"/u);
  assert.match(currentHtml, /<link rel="stylesheet" href="\/style\.css">/u);
  assert.match(currentHtml, /<img src="\/icon\.png"/u);
  assert.doesNotMatch(currentHtml, /<link rel="(?:icon|apple-touch-icon)" href="\/icon\.png">/u);
  assert.doesNotMatch(currentHtml, /<link rel="preload" href="\/fonts\/Unbounded\.woff2"/u);
  assert.doesNotMatch(currentHtml, /<script src="\/site\.js"/u);
  assert.doesNotMatch(currentHtml, /<a\b[^>]*\bhref="\/(?!\/)/u);
  assert.match(currentHtml, /href="https:\/\/xenonbrowser\.com\/privacy"/u);

  // The oldest bundled page keeps a link to the 5th (unbundled) release on xenonbrowser.com.
  const oldestBundledHtml = readFileSync(join(dir, "1.1.0.html"), "utf8");
  assert.match(oldestBundledHtml, /href="https:\/\/xenonbrowser\.com\/changelog\/1\.0\.0"/u);

  // The index lists the 4 bundled releases and links to older releases online.
  const indexHtml = readFileSync(join(dir, "index.html"), "utf8");
  assert.match(indexHtml, /id="v1\.4\.0"/u);
  assert.match(indexHtml, /id="v1\.1\.0"/u);
  assert.doesNotMatch(indexHtml, /id="v1\.0\.0"/u);
  assert.match(indexHtml, /Older releases on xenonbrowser\.com/u);
});

test("support page injects HTTPS intake origin and privacy policy documents feedback intake", () => {
  assert.equal(normalizeIntakeOrigin("https://intake.convex.site/path"), "https://intake.convex.site");
  assert.equal(normalizeIntakeOrigin("http://insecure.example.com"), "");
  assert.equal(normalizeIntakeOrigin(""), "");

  const dir = mkdtempSync(join(tmpdir(), "xenon-site-intake-"));
  after(() => rmSync(dir, { recursive: true, force: true }));
  build(dir, { intakeOrigin: "https://demo-intake.convex.site" });

  const supportHtml = readFileSync(join(dir, "support.html"), "utf8");
  assert.match(supportHtml, /data-intake="https:\/\/demo-intake\.convex\.site"/u);
  assert.match(supportHtml, /<script type="module" src="\/support\.js"><\/script>/u);
  assert.match(supportHtml, /https:\/\/github\.com\/kiliantyler\/xenon-browser\/issues/u);

  const privacyHtml = readFileSync(join(dir, "privacy.html"), "utf8");
  assert.match(privacyHtml, /Apple App Attest/u);
  assert.match(privacyHtml, /EXIF, GPS, and camera metadata are removed/u);
  assert.match(privacyHtml, /MetricKit/u);
  assert.match(privacyHtml, /7 days/u);
  assert.match(privacyHtml, /30 days/u);
});

test("support.js posts to /v1/apps/xenon/feedback and handles honeypot, validation, rate limits, and errors", async () => {
  const storageMap = new Map();
  const storage = {
    getItem: (k) => storageMap.get(k) ?? null,
    setItem: (k, v) => storageMap.set(k, v),
  };
  let uuidCounter = 0;
  const randomUUID = () => {
    uuidCounter += 1;
    return `11111111-1111-4111-8111-${String(uuidCounter).padStart(12, "0")}`;
  };

  // Honeypot trap succeeds silently without calling fetch.
  let called = false;
  const trap = await sendSupportReport(
    { kind: "bug", title: "Spam", message: "Spam", website: "https://spam.invalid" },
    {
      origin: "https://demo-intake.convex.site",
      fetch: async () => {
        called = true;
        throw new Error("should not be called");
      },
      storage,
      randomUUID,
    }
  );
  assert.deepEqual(trap, { status: "sent" });
  assert.equal(called, false);

  // Incomplete fields or unconfigured origin refuse locally.
  assert.deepEqual(
    await sendSupportReport({ kind: "bug", title: " ", message: "details" }, { origin: "https://demo-intake.convex.site", fetch: async () => { throw new Error(); }, storage, randomUUID }),
    { status: "incomplete" }
  );
  assert.deepEqual(
    await sendSupportReport({ kind: "bug", title: "Crash", message: "details" }, { origin: "", fetch: async () => { throw new Error(); }, storage, randomUUID }),
    { status: "unconfigured" }
  );

  // Broken-site submission posts to /v1/apps/xenon/feedback and returns 8-char reference.
  let postedUrl = "";
  let postedBody = null;
  const sent = await sendSupportReport(
    { kind: "broken-site", site: "example.com", title: "Video blank", message: "Player stays black." },
    {
      origin: "https://demo-intake.convex.site",
      fetch: async (url, init) => {
        postedUrl = String(url);
        postedBody = JSON.parse(init.body);
        return new Response(JSON.stringify({ reportId: "abcdef1234567890" }), { status: 202 });
      },
      storage,
      randomUUID,
    }
  );
  assert.equal(postedUrl, "https://demo-intake.convex.site/v1/apps/xenon/feedback");
  assert.equal(postedBody.kind, "bug");
  assert.equal(postedBody.client.platform, "web");
  assert.equal(postedBody.body, "Category: Broken site\nAffected site: example.com\n\nPlayer stays black.");
  assert.deepEqual(sent, { status: "sent", reference: "abcdef12" });
  assert.equal(supportMessage(sent), "Report sent. Reference abcdef12.");

  // Rate limit parses Retry-After cleanly.
  const limited = await sendSupportReport(
    { kind: "feature", title: "Idea", message: "Add gesture" },
    {
      origin: "https://demo-intake.convex.site",
      fetch: async () => new Response(null, { status: 429, headers: { "retry-after": "120" } }),
      storage,
      randomUUID,
    }
  );
  assert.deepEqual(limited, { status: "rate-limited", retryAfter: 120 });
  assert.equal(supportMessage(limited), "Too many reports from this connection. Try again in 2 minutes.");
});
