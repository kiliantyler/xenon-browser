import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";
import { test } from "node:test";
import { groups, idle, target } from "./xenon-regression.mjs";
import { changedMethods, plan, cases, failedSelection, recurring, runDestinations, verify } from "./xenon-tests.mjs";

const affected = paths => plan(paths).pad;

test("a focused UI edit expands to its siblings for shared setup and both targets for a shared origin", () => {
  const edits = ["README.md", "UITests/LibraryUITests.swift"];
  assert.deepEqual(affected(edits), ["XenonUITests/LibraryUITests"]);
  assert.deepEqual(affected([...edits, "UITests/BrowserUITests.swift"]), ["XenonUITests"]);
  assert.deepEqual(affected([...edits, "Core/Tests/XenonCoreTests/LocalPageFixture.swift"]), ["XenonTests", "XenonUITests"]);
});

test("a hosted extension keeps its suite selector until another change needs the whole target", () => {
  const edits = ["Core/Tests/XenonCoreTests/SessionLaunchTests.swift"];
  assert.deepEqual(affected(edits), ["XenonTests/BrowserSessionTests"]);
  const dark = affected(["Core/Tests/XenonCoreTests/SessionDarkPageTests.swift"]);
  assert.ok(dark.includes("XenonTests/BrowserSessionTests/testLiveSchemeObservationInEitherScriptOrder"));
  assert.ok(dark.includes("XenonTests/BrowserPrivacyTests"));
  const combined = affected([...edits, "XenonApp/UI/AddressSuggestionsPage.swift"]);
  assert.ok(combined.includes("XenonTests"));
  assert.ok(!combined.includes("XenonTests/BrowserSessionTests"));
  assert.ok(combined.includes("XenonUITests/AddressUITests"));
  assert.ok(combined.includes("XenonUITests/XenonUITests/testTypingAnAddressSuggestsASiteToOpen"));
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
test("full validation retains one incremental build for both simulator results", t => {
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
  assert.equal(existsSync(product), true, "The next build must be able to reuse its products");
  assert.deepEqual(readFileSync(join(cwd, "consumed"), "utf8").trim().split("\n"), [product, product]);
  const root = join(cwd, ".build/xenon-results");
  const records = readdirSync(root, { recursive: true }).filter(name => name.endsWith("run.json"))
    .map(name => JSON.parse(readFileSync(join(root, name), "utf8")));
  assert.deepEqual(records.map(r => r.xctestrun), [product, product]);
  assert.deepEqual(records.map(r => r.commit), ["built", "built"]);
  assert.deepEqual(records.map(r => r.checkout.commit).sort(), ["built", "newer"]);
});

test("package-only changes avoid simulators and WebKit owners keep their hosted cases", () => {
  assert.deepEqual(plan(["Core/Sources/XenonCore/CertificateSummary.swift"]), { native: true, pad: [], handset: [] });
  const cookie = plan(["XenonApp/Browser/CookieAnswers.swift", "Core/Tests/XenonCoreTests/SessionNavigationTests.swift"]);
  assert.ok(cookie.pad.includes("XenonTests/BrowserSessionTests/testChefCookieKeepsProfilingOff"));
  assert.ok(cookie.pad.every(id => id.startsWith("XenonTests/BrowserSessionTests/test")));
  assert.deepEqual(cookie.handset, []);
  const store = plan(["XenonApp/Browser/BrowserStore.swift"]);
  assert.ok(store.pad.includes("XenonTests"));
  assert.ok(store.handset.includes("XenonUITests/XenonUITests/testTabsCanCloseAPageWhileItsRendererIsWaiting"));
  assert.ok(!store.pad.includes("XenonUITests"));
  assert.deepEqual(plan(["XenonApp/Unknown.swift"]).handset, store.handset);
  const path = "UITests/EdgeToolbarUITests.swift";
  const phoneOnly = "XenonUITests/EdgeToolbarUITests/testShortEditingRailScrollsToTheLastButton";
  const rail = plan([path], new Map([[path, [phoneOnly]]]));
  assert.deepEqual(rail.pad, []);
  assert.ok(rail.handset.includes(phoneOnly));
});

test("mixed package and app tests also run the hosted suite on a test-only change", () => {
  for (const suite of ["AddressResolutionTests", "FeedbackTests", "PageToolsTests", "AcknowledgementsTests"]) {
    assert.deepEqual(plan(["Core/Tests/XenonCoreTests/" + suite + ".swift"]),
      { native: true, pad: ["XenonTests/" + suite], handset: [] }, suite);
  }
  assert.deepEqual(plan(["Core/Tests/XenonCoreTests/CertificateSummaryTests.swift"]),
    { native: true, pad: [], handset: [] });
});

test("a method-only edit selects its journey but a shared setup edit expands the class", () => {
  const source = `class FormsUITests: BrowserUITests {
    let name = "Name"
    func testOpen() {
        open()
    }
    func testEdit() {
        edit()
    }
}`;
  const edit = source.replace("edit()", "editTwice()");
  assert.deepEqual(changedMethods("FormsUITests", source, edit), ["XenonUITests/FormsUITests/testEdit"]);
  assert.equal(changedMethods("FormsUITests", source, edit.replace("Name", "Address")), undefined);
});

test("the regression worker yields to pressure, active leases and interactive requests", () => {
  const pool = { config: { enabled: true, simlock: true }, pressure: 1, jobs: [], external: [],
    simlock: { running: 0, leases: 0, queueDepth: 0 } };
  assert.equal(idle(pool), true);
  for (const change of [{ pressure: 2 }, { jobs: [{ state: "leasing" }] }, { simlock: null },
    { simlock: { ...pool.simlock, leases: 1 } }, { simlock: { ...pool.simlock, queueDepth: 1 } }]) {
    assert.equal(idle({ ...pool, ...change }), false);
  }
});

test("a pinned release preempts the latest main input until its own job completes", () => {
  const sha = "1".repeat(40), latest = "2".repeat(40);
  const job = { name: "Native regression " + sha, status: "in_progress" };
  assert.deepEqual(target(latest, [job]), { sha, release: true });
  assert.deepEqual(target(latest, [{ ...job, status: "completed" }]), { sha: latest, release: false });
});

test("regression accounts for every concrete UI class or falls back to the whole bundle", () => {
  const files = readdirSync("UITests").filter(file => file.endsWith(".swift"))
    .map(file => [file, readFileSync(join("UITests", file), "utf8")]);
  const batches = groups(files);
  assert.deepEqual(batches.map(([, id]) => id), files.filter(([file]) => file !== "BrowserUITests.swift")
    .map(([file]) => "XenonUITests/" + file.replace(/\.swift$/, "")));
  const app = ["XenonApp/UI/SettingsView.swift", "UITests/BrowserUITests.swift", "Xenon.xcodeproj/project.pbxproj"];
  const selected = plan(app);
  assert.ok(selected.pad.includes("XenonTests"));
  for (const [, suite] of batches) {
    assert.ok(selected.pad.some(id => id.startsWith(suite + "/")), suite);
  }
  assert.ok(plan([...app, "project.yml"]).pad.includes("XenonUITests"));
  assert.deepEqual(groups([...files, ["Extra.swift", "class Other: XCTestCase {}"]]), [["ui"]]);
});

test("the worker resumes between leases, replaces stale main and publishes success only after phone", t => {
  const root = mkdtempSync(join(tmpdir(), "xenon-worker-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const cwd = join(root, "browser");
  mkdirSync(join(cwd, "UITests"), { recursive: true });
  writeFileSync(join(cwd, "UITests/FormsUITests.swift"), "class FormsUITests: XCTestCase {}");
  writeFileSync(join(root, ".xenon-regression-worker"), "");
  const script = join(root, "worker.mjs");
  writeFileSync(script, readFileSync(join(import.meta.dirname, "xenon-regression.mjs")));
  const command = (name, source) => writeFileSync(join(root, name), "#!/bin/sh\nset -eu\n" + source, { mode: 0o755 });
  command("git", `case "$1" in
    remote) echo https://github.com/xenonbrowser/browser.git ;;
    log) echo "$LATEST" ;;
    switch) echo "$3" > head ;;
    rev-parse) cat head ;;
  esac`);
  command("gh", `case "$2" in
    */actions/*) echo '{"workflow_runs":[]}' ;;
    */commits/*) echo '{"statuses":[]}' ;;
    */statuses/*) echo "$2 $6" >> reports; echo '{}' ;;
    *) exit 1 ;;
  esac`);
  command("test-pool", `echo '{"config":{"enabled":true,"simlock":true},"pressure":1,"jobs":[],"external":[],
    "simlock":{"leases":0,"running":0,"queueDepth":0}}'`);
  command("simlock", `echo '{"capacity":{"memoryPressure":{"step":"none"},"ios":{"atRamBudget":false}}}'`);
  command("pnpm", 'echo "$(cat head) $*" >> executed; test "$1" != "$FAIL"');
  symlinkSync(join(root, "test-pool"), join(root, "xcodebuild"));
  const start = "a".repeat(40), head = "b".repeat(40), failed = "c".repeat(40);
  const tick = (LATEST, FAIL = "") => execFileSync(process.execPath, [script],
    { cwd, env: { ...process.env, PATH: root + ":" + process.env.PATH, LATEST, FAIL } });
  const lines = path => readFileSync(join(cwd, path), "utf8").trim().split("\n");
  tick(start);
  for (let i = 0; i < 4; i++) tick(head);
  assert.ok(lines("reports").every(line => !line.endsWith("state=success")));
  tick(head);
  tick(head);
  assert.ok(lines("reports").at(-1).endsWith(head + " state=success"));
  assert.deepEqual(lines("executed"), [start + " install --frozen-lockfile",
    ...["install --frozen-lockfile", "test:fast", "test:integration", "test:focus XenonUITests/FormsUITests",
      "test:phone"].map(command => head + " " + command)]);
  tick(failed);
  tick(failed, "test:fast");
  tick(failed);
  assert.ok(lines("reports").at(-1).endsWith(failed + " state=failure"));
  assert.equal(lines("executed").at(-1), failed + " test:fast");
});

test("default validation reuses a clean success and invalidates it on changed inputs and failure", t => {
  const cwd = mkdtempSync(join(tmpdir(), "xenon-receipt-"));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  mkdirSync(join(cwd, "scripts"));
  writeFileSync(join(cwd, "scripts/check-responsiveness.mjs"), "");
  writeFileSync(join(cwd, "Package.swift"), "first package");
  const command = (name, source) => writeFileSync(join(cwd, name), "#!/bin/sh\nset -eu\n" + source, { mode: 0o755 });
  command("git", `case "$1" in
    merge-base) echo base ;;
    ls-files) if [ "$2" = "-co" ]; then printf 'Package.swift\\0'; fi ;;
    rev-parse) echo "$HEAD_ID" ;;
    diff) printf 'Core/Sources/XenonCore/CertificateSummary.swift\\0' ;;
    status) printf '%s' "$DIRTY"  ;;
  esac`);
  command("xcodebuild", 'test "$1" = -version; echo "$XCODE"');
  command("xcrun", 'if [ "$1" = --show-sdk-path ]; then echo sdk; else echo "$HEAD_ID" >> calls; test "$FAIL" = no; fi');
  const run = (overrides, mode = "affected") => execFileSync(process.execPath, [join(import.meta.dirname, "xenon-tests.mjs"), mode],
    { cwd, stdio: "pipe", env: { ...process.env, PATH: cwd + ":" + process.env.PATH,
      HEAD_ID: "first", DIRTY: "", XCODE: "one", SDKROOT: "", TEST_POOL_HOST: "local", FAIL: "no", ...overrides } });
  run();
  run();
  run({ HEAD_ID: "staged", SDKROOT: "sdk" }, "prepush");
  writeFileSync(join(cwd, "Package.swift"), "changed package");
  run({ HEAD_ID: "changed" }, "prepush");
  run({ XCODE: "two" });
  run({ HEAD_ID: "second" });
  assert.throws(() => run({ HEAD_ID: "second", DIRTY: " M file", FAIL: "yes" }));
  run({ HEAD_ID: "second" });
  assert.equal(readFileSync(join(cwd, "calls"), "utf8"), "first\nchanged\nfirst\nsecond\nsecond\nsecond\n");
});
