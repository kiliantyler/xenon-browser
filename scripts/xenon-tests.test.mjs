import assert from "node:assert/strict";
import { test } from "node:test";
import { affected, cases, failedSelection, recurring, verify } from "./xenon-tests.mjs";

test("a focused UI edit expands to its siblings for shared setup and both targets for a shared origin", () => {
  const edits = ["README.md", "UITests/LibraryUITests.swift"];
  assert.deepEqual(affected(edits), ["XenonUITests/LibraryUITests"]);
  assert.deepEqual(affected([...edits, "UITests/BrowserUITests.swift"]), ["XenonUITests"]);
  assert.deepEqual(affected([...edits, "Core/Tests/XenonCoreTests/LocalPageFixture.swift"]), ["XenonTests", "XenonUITests"]);
});

test("a hosted extension keeps its suite selector until another change needs the whole target", () => {
  const edits = ["Core/Tests/XenonCoreTests/SessionLaunchTests.swift"];
  assert.deepEqual(affected(edits), ["XenonTests/BrowserSessionTests"]);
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
      name: "Edit", result: "Failed", children: [{ nodeType: "Arguments", result: "Failed" }] },
    { nodeType: "Test Case", nodeIdentifierURL: "test://com.apple.xcode/Xenon/XenonUITests/Forms/testOpen",
      name: "Open", result: "Failed" },
  ] }]);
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
