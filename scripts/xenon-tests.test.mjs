import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";
import { test } from "node:test";
import { affected, cases, failedSelection, recurring, runDestinations, verify } from "./xenon-tests.mjs";

test("a focused UI edit expands to its siblings for shared setup and both targets for a shared origin", () => {
  const edits = ["README.md", "UITests/LibraryUITests.swift"];
  assert.deepEqual(affected(edits), ["XenonUITests/LibraryUITests"]);
  assert.deepEqual(affected([...edits, "UITests/BrowserUITests.swift"]), ["XenonUITests"]);
  assert.deepEqual(affected([...edits, "Core/Tests/XenonCoreTests/LocalPageFixture.swift"]), ["XenonTests", "XenonUITests"]);
});

test("a hosted extension keeps its suite selector until another change needs the whole target", () => {
  const edits = ["Core/Tests/XenonCoreTests/SessionLaunchTests.swift"];
  assert.deepEqual(affected(edits), ["XenonTests/BrowserSessionTests"]);
  assert.deepEqual(affected(["Core/Tests/XenonCoreTests/SessionDarkPageTests.swift"]),
    ["XenonTests/BrowserSessionTests", "XenonTests/BrowserPrivacyTests"]);
  const combined = affected([...edits, "XenonApp/UI/AddressSuggestionsPage.swift"]);
  assert.deepEqual(combined, ["XenonTests", "XenonUITests/AddressUITests", "XenonUITests/XenonUITests"]);
});

test("an unknown native input cannot silently take the documentation route", () => {
  assert.deepEqual(affected(["README.md", "site/index.html"]), []);
  assert.deepEqual(affected(["XenonApp/UI/NewTabView.swift", "Future/Widget.swift"]), ["XenonTests", "XenonUITests"]);
});

test("a rerun selects only failures by bundle and method even when display names collide", () => {
  const tests = cases([{ children: [
    { nodeType: "Test Case", nodeIdentifierURL: "test://com.apple.xcode/Xenon/XenonUITests/Forms/testEdit",
      name: "Edit", result: "Passed" },
    { nodeType: "Test Case", nodeIdentifierURL: "test://com.apple.xcode/Xenon/XenonTests/Forms/edit(value:)",
      name: "Edit", result: "Failed", children: [{ nodeType: "Arguments", result: "Failed", children: [
        { nodeType: "Failure Message", name: "The editor lost focus" },
      ] }] },
    { nodeType: "Test Case", nodeIdentifierURL: "test://com.apple.xcode/Xenon/XenonUITests/Forms/testOpen",
      name: "Open", result: "Failed" },
  ] }]);
  assert.deepEqual(tests[1].failures, ["The editor lost focus"]);
  assert.deepEqual(failedSelection(tests), ["XenonTests/Forms/edit(value:)", "XenonUITests/Forms/testOpen"]);
  assert.throws(() => failedSelection(tests.slice(0, 1)), /No failed/);
});

test("a passing neighbor or a skipped case cannot satisfy a requested test", () => {
  const results = [
    { id: "XenonUITests/Forms/testEdit", result: "Skipped" },
    { id: "XenonUITests/Forms/testEditAgain", result: "Passed" },
  ];
  verify(results, ["XenonUITests/Forms"]);
  assert.throws(() => verify(results, ["XenonUITests/Forms/testEdit"]), /No test executed/);
  assert.throws(() => verify(results, ["XenonUITests/Forms", "XenonTests"]), /No test executed/);
});

test("a pass preserves an earlier failure while another runtime stays separate", () => {
  const run = (osVersion, result) => ({
    devices: [{ modelName: "iPad", osVersion }],
    tests: [{ id: "XenonTests/Windows/reopen()", result }],
  });
  assert.deepEqual(recurring([run("27.3", "Failed"), run("27.2", "Skipped"), run("27.3", "Passed")]), [
    { test: "iPad 27.3 XenonTests/Windows/reopen()", runs: 2, failures: 1, skips: 0 },
  ]);
});

test("serial validation stops after a failed iPad run", async () => {
  let phoneStarted = false;
  await assert.rejects(runDestinations(
    async () => { throw new Error("iPad failed"); },
    async () => { phoneStarted = true; },
  ), /iPad failed/);
  assert.equal(phoneStarted, false);
});

test("parallel validation starts both destinations and preserves both failures before cleanup", async () => {
  const started = Promise.withResolvers();
  const pad = async () => {
    await started.promise;
    throw new Error("iPad failed");
  };
  const phone = async () => {
    started.resolve();
    throw new Error("iPhone failed");
  };
  await assert.rejects(runDestinations(pad, phone, true), error => {
    assert.deepEqual(error.errors.map(e => e.message), ["iPad failed", "iPhone failed"]);
    return true;
  });
});

// Exercise the CLI boundary without an Apple toolchain. The checkout moves between destinations.
test("full validation uses the same isolated build for both simulator results", t => {
  const cwd = mkdtempSync(join(tmpdir(), "xenon-run-"));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  mkdirSync(join(cwd, "scripts"));
  writeFileSync(join(cwd, "scripts/check-responsiveness.mjs"), "");
  const command = (name, body) => writeFileSync(join(cwd, name), "#!/bin/sh\nset -eu\n" + body, { mode: 0o755 });
  command("git", 'if [ "$1" = rev-parse ]; then cat head; fi');
  writeFileSync(join(cwd, "head"), "built");
  command("xcodebuild", `
    action=$1
    artifact=implicit
    : > selectors
    while [ "$#" -gt 0 ]; do
      case "$1" in
        -derivedDataPath) output=$2 ;;
        -xctestrun) artifact=$2 ;;
        -resultBundlePath) bundle=$2 ;;
        -only-testing:*) echo "$1" >> selectors ;;
      esac
      shift
    done
    if [ "$action" = build-for-testing ]; then
      mkdir -p "$output/Build/Products"
      echo "$output/Build/Products/Fresh.xctestrun" > product
      touch "$(cat product)"
    else
      mkdir "$bundle"
      echo "$artifact" >> consumed
      echo newer > head
    fi
  `);
  // Return one synthetic case under each requested selector. Only the build identity is under test.
  writeFileSync(join(cwd, "xcrun"), `#!${process.execPath}
    if (process.argv[2] === "xcresulttool") {
      const ids = require("node:fs").readFileSync("selectors", "utf8").trim().split("\\n");
      const testNodes = ids.map(id => ({
        nodeType: "Test Case", result: "Passed",
        nodeIdentifierURL: id.replace("-only-testing:", "test://com.apple.xcode/Xenon/") + "/Suite/testCase",
      }));
      console.log(JSON.stringify({ devices: [], testNodes }));
    }
  `, { mode: 0o755 });
  execFileSync(process.execPath, [join(import.meta.dirname, "xenon-tests.mjs"), "full"],
    { cwd, env: { ...process.env, PATH: cwd + ":" + process.env.PATH } });
  const product = readFileSync(join(cwd, "product"), "utf8").trim();
  assert.equal(existsSync(product), false, "The temporary build should be removed after the run");
  assert.deepEqual(readFileSync(join(cwd, "consumed"), "utf8").trim().split("\n"), [product, product]);
  const root = join(cwd, ".build/xenon-results");
  const records = readdirSync(root, { recursive: true }).filter(name => name.endsWith("run.json"))
    .map(name => JSON.parse(readFileSync(join(root, name), "utf8")));
  assert.deepEqual(records.map(r => r.xctestrun), [product, product]);
  assert.deepEqual(records.map(r => r.commit), ["built", "built"]);
  assert.deepEqual(records.map(r => r.checkout.commit).sort(), ["built", "newer"]);
});
