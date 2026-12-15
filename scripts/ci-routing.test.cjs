const { test } = require("node:test");
const assert = require("node:assert/strict");
const { readdirSync, statSync } = require("node:fs");
const { select } = require("@maudecode/ci/lib/suites.js");
const config = require("../.github/ci-suites.json");

const everySuite = Object.keys(config.suites);
const filesUnder = (dir) =>
  readdirSync(dir, { recursive: true })
    .map((name) => `${dir}/${name}`)
    .filter((path) => statSync(path).isFile());

test("a documentation or release-note change runs no suite", () => {
  for (const path of ["changelog.d/XEN-1.json", "README.md", "AGENTS.md", "ENGINE.md", "NOTICE.md", "LICENSE", "design-qa.md", "site/README.md", ".github/pull_request_template.md", ...filesUnder("Docs")]) {
    assert.deepEqual(select(config, [path]).selected, [], path);
  }
});

test("an app, package or project change runs only the iOS suite", () => {
  for (const path of [...filesUnder("XenonApp"), ...filesUnder("Core"), ...filesUnder("UITests"), ...filesUnder("Config"), "project.yml", "Package.swift", "Xenon.xcodeproj/project.pbxproj", "scripts/xcodegen.cjs", "scripts/third-party.sh", "scripts/third-party.json", "scripts/check-responsiveness.mjs"]) {
    assert.deepEqual(select(config, [path]).selected, ["ios"], path);
  }
});

test("a CI script change runs only the tooling suite", () => {
  assert.deepEqual(select(config, ["scripts/ci-routing.test.cjs"]).selected, ["tooling"]);
});

test("a site change runs only the site suite", () => {
  for (const path of filesUnder("site").filter((path) => path !== "site/README.md")) {
    assert.deepEqual(select(config, [path]).selected, ["site"], path);
  }
});

test("the iOS verify workflow or its setup runs only the iOS suite", () => {
  for (const path of [".github/workflows/ios-verify.yml", ...filesUnder(".github/actions/setup-ios")]) {
    assert.deepEqual(select(config, [path]).selected, ["ios"], path);
  }
});

test("a release workflow, lint config or hook change runs only the tooling suite", () => {
  const release = [".github/workflows/release.yml", ".github/workflows/ios-publish.yml", ".github/workflows/testflight-internal.yml", ".github/workflows/testflight-public.yml", ".github/workflows/release-freeze.yml"];
  for (const path of [...release, ".github/actionlint.yaml", ...filesUnder(".githooks")]) {
    assert.deepEqual(select(config, [path]).selected, ["tooling"], path);
  }
});

test("the CI workflow, suites file, shared setup, test config or toolchain runs every suite", () => {
  const ci = [".github/workflows/ci.yml", ".github/ci-suites.json", ...filesUnder(".github/actions/setup-ci"), ".github/test-rules.json", ".github/test-rules-baseline.json", ".github/test-durations.json"];
  for (const path of [...ci, "package.json", "pnpm-lock.yaml", "pnpm-workspace.yaml", ".node-version"]) {
    assert.deepEqual(select(config, [path]).selected, everySuite, path);
  }
});

test("a path no rule names runs every suite", () => {
  const { selected, paths } = select(config, ["Tools/new-script.sh"]);
  assert.equal(paths[0].rule, null);
  assert.deepEqual(selected, everySuite);
});
