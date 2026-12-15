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
  for (const path of ["changelog.d/XEN-1.json", "README.md", "AGENTS.md", "ENGINE.md", "NOTICE.md", "LICENSE", "design-qa.md", "site/README.md", ...filesUnder("Docs")]) {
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

test("a workflow, suites file, hook or toolchain change runs every suite", () => {
  for (const path of [...filesUnder(".github"), ...filesUnder(".githooks"), "package.json", "pnpm-lock.yaml", "pnpm-workspace.yaml", ".node-version"]) {
    assert.deepEqual(select(config, [path]).selected, everySuite, path);
  }
});

test("a path no rule names runs every suite", () => {
  const { selected, paths } = select(config, ["Tools/new-script.sh"]);
  assert.equal(paths[0].rule, null);
  assert.deepEqual(selected, everySuite);
});
