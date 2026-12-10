import { test } from "node:test";
import assert from "node:assert/strict";

import { formatReleaseNotes, parseCommitSubject } from "./release-notes.mjs";

test("parseCommitSubject keeps app feat/fix/perf commits and drops non-app or internal commits", () => {
  assert.deepEqual(
    parseCommitSubject("feat: shrink the page into its card (XEN-20) (#10)"),
    {
      heading: "What's New",
      summary: "Shrink the page into its card",
      pr: 10,
      prUrl: "https://github.com/kiliantyler/xenon-browser/pull/10",
    }
  );

  assert.deepEqual(
    parseCommitSubject("fix: stop photo inversion on dark pages (XEN-52) (#39)"),
    {
      heading: "Fixes",
      summary: "Stop photo inversion on dark pages",
      pr: 39,
      prUrl: "https://github.com/kiliantyler/xenon-browser/pull/39",
    }
  );

  assert.equal(parseCommitSubject("feat(site): update xenonbrowser.com copy (#40)"), null);
  assert.equal(parseCommitSubject("ci: add TestFlight Public workflow (XEN-22) (#13)"), null);
  assert.equal(parseCommitSubject("build: add Xenon Dev target (XEN-21) (#11)"), null);
  assert.equal(parseCommitSubject("docs: update AGENTS.md (#1)"), null);
  assert.equal(parseCommitSubject("chore: tidy license link (#29)"), null);
});

test("formatReleaseNotes groups user-facing app changes and links full changelog", () => {
  const md = formatReleaseNotes(
    [
      "feat: add sculpted X app icon (#12)",
      "build: add Xenon Dev (#11)",
      "fix: keep zoomed pages still (XEN-17) (#8)",
      "ci: update release workflow (#13)",
    ],
    { tag: "v0.2.0", prevTag: "v0.1.0" }
  );

  assert.equal(
    md,
    [
      "## What's New",
      "* Add sculpted X app icon ([#12](https://github.com/kiliantyler/xenon-browser/pull/12))",
      "",
      "## Fixes",
      "* Keep zoomed pages still ([#8](https://github.com/kiliantyler/xenon-browser/pull/8))",
      "",
      "**Full Changelog**: https://github.com/kiliantyler/xenon-browser/compare/v0.1.0...v0.2.0",
      "",
    ].join("\n")
  );
});
