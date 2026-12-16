// Local Xenon simulator tests. Keep selection and result interpretation independent of Xcode.
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { gitIn, select } from "@maudecode/ci/lib/suites.js";
import routes from "../.github/ci-suites.json" with { type: "json" };

const hosted = "XenonTests";
const ui = "XenonUITests";
const all = [hosted, ui];
const phone = [
  hosted + "/BrowserSessionTests",
  ui + "/XenonUITests/testTabsCanCloseAPageWhileItsRendererIsWaiting",
  ui + "/XenonUITests/testTypingAnAddressSuggestsASiteToOpen",
  ui + "/XenonUITests/testReturnOpensTheCompletedLocalService",
  ui + "/EdgeToolbarUITests/testShortEditingRailScrollsToTheLastButton",
];

// Changes to shared owners without a narrower boundary use both targets.
const featureSuites = new Map([
  ["SettingsView", ["Settings", "Library"]],
  ["OpenLinksInApps", ["Settings"]],
  ["NewTabView", ["StartPage", "Address"]],
  ["PageErrorView", ["Address"]],
  ["ConnectionPanel", ["Address"]],
  ["AddressSuggestionsPage", ["Address", "Xenon"]],
  ["TabOverview", ["TabOverview", "Xenon"]],
  ["LibraryView", ["Library", "PageTools"]],
  ["ToolbarEditor", ["EdgeToolbar", "Settings", "Viewport"]],
  ["BrowserWalkthrough", ["Settings"]],
]);

// This is an edit loop. The complete iPad and iPhone checks remain the app PR gate.
export function affected(paths) {
  const chosen = new Set();
  for (const entry of select(routes, paths).paths) {
    if (!entry.suites.includes("ios")) continue;
    const path = entry.path;
    const feature = featureSuites.get(/^XenonApp\/UI\/(\w+)\.swift$/.exec(path)?.[1]);
    if (feature) {
      chosen.add(hosted);
      for (const name of feature) chosen.add(ui + "/" + name + "UITests");
    } else if (path.startsWith("UITests/")) {
      const name = /^UITests\/(\w+UITests)\.swift$/.exec(path)?.[1];
      chosen.add(name && name !== "BrowserUITests" ? ui + "/" + name : ui);
    } else if (/^Core\/Tests\/XenonCoreTests\/(?:BrowserSession|Session\w+)Tests\.swift$/.test(path)) {
      chosen.add(hosted + "/BrowserSessionTests");
      // BrowserPrivacyTests also installs BrowserSessionTests.FixtureSheet.
      if (path.endsWith("/SessionDarkPageTests.swift")) chosen.add(hosted + "/BrowserPrivacyTests");
    } else if (path.startsWith("Core/Tests/") && !path.endsWith("/LocalPageFixture.swift")) {
      chosen.add(hosted);
    } else {
      return all;
    }
  }
  return [...chosen].filter(id => !id.includes("/") || !chosen.has(id.split("/")[0]));
}

function changedPaths() {
  const git = gitIn(process.cwd());
  const base = git(["merge-base", "origin/main", "HEAD"]).trim();
  const paths = [
    git(["diff", "--no-renames", "--name-only", "-z", base, "--"]),
    git(["ls-files", "--others", "--exclude-standard", "-z"]),
  ].join("").split("\0").filter(Boolean);
  // A deleted class cannot be selected. Run its remaining siblings instead.
  return paths.map(path => path.startsWith("UITests/") && !existsSync(path) ? "UITests/" : path);
}

// Parameterized Swift Testing cases put their diagnostics under the failing argument.
function failureMessages(nodes = []) {
  return nodes.flatMap(node => node.nodeType === "Failure Message" ? [node.name] : failureMessages(node.children));
}

export function cases(nodes) {
  return nodes.flatMap(node => {
    if (node.nodeType !== "Test Case") return cases(node.children ?? []);
    // URLs retain the bundle and Swift Testing signature. Display names may be localized.
    const [, scheme, target, ...parts] = new URL(node.nodeIdentifierURL).pathname.split("/");
    if (scheme !== "Xenon" || !all.includes(target) || parts.length < 2) {
      throw new Error("Unexpected Xenon test identifier " + node.nodeIdentifierURL);
    }
    return [{
      id: decodeURIComponent([target, ...parts].join("/")),
      result: node.result, seconds: node.durationInSeconds,
      failures: failureMessages(node.children),
    }];
  });
}

export function verify(results, selection) {
  for (const id of selection) {
    const matches = results.filter(test => test.id === id || test.id.startsWith(id + "/"));
    if (!matches.some(test => ["Passed", "Failed", "Expected Failure"].includes(test.result))) {
      throw new Error("No test executed for " + id);
    }
  }
}

export function failedSelection(results) {
  const ids = [...new Set(results.filter(t => t.result === "Failed").map(t => t.id))];
  if (!ids.length) throw new Error("No failed test identifiers. Refusing an unfiltered run.");
  return ids;
}

function readBundle(path) {
  const report = JSON.parse(execFileSync("xcrun", ["xcresulttool", "get", "test-results", "tests", "--path", path],
    { encoding: "utf8", maxBuffer: 32 * 1024 * 1024 }));
  return { devices: report.devices, tests: cases(report.testNodes) };
}

function describe({ devices, tests }) {
  console.log(devices.map(d => d.modelName + " " + d.osVersion).join(", "));
  const counts = {};
  for (const { result } of tests) counts[result] = (counts[result] ?? 0) + 1;
  console.log(tests.length, "tests", counts);
  for (const t of tests.filter(t => t.result !== "Passed")) console.log(t.result, t.id, ...t.failures);
  for (const t of tests.filter(t => t.seconds != null).sort((a, b) => b.seconds - a.seconds).slice(0, 5)) {
    console.log(t.seconds.toFixed(2) + "s", t.id);
  }
}

// A mix of passes and failures warrants investigation. The inputs can span different commits.
export function recurring(reports) {
  const counts = new Map();
  for (const { devices, tests } of reports) {
    if (devices.length !== 1) throw new Error("Compare single-device bundles only");
    const [{ modelName, osVersion }] = devices;
    for (const { id, result } of tests) {
      const key = [modelName, osVersion, id].join(" ");
      const row = counts.get(key) ?? { test: key, runs: 0, failures: 0, skips: 0 };
      row.runs++;
      if (result === "Failed") row.failures++;
      if (result === "Skipped") row.skips++;
      counts.set(key, row);
    }
  }
  return [...counts.values()].filter(row => row.runs > 1 && (row.failures || row.skips))
    .sort((a, b) => b.failures - a.failures || b.skips - a.skips);
}

function run(command, args) {
  const child = spawnSync(command, args, { stdio: "inherit" });
  if (child.error) throw child.error;
  if (child.status !== 0) throw new Error(command + " exited with " + (child.signal || child.status));
}

function fast() {
  run("node", ["scripts/check-responsiveness.mjs"]);
  run("xcrun", ["swift", "test", "--jobs", "3"]);
}

function buildArgs(derivedData) {
  return ["-project", "Xenon.xcodeproj", "-scheme", "Xenon", "-derivedDataPath", derivedData,
    "-jobs", "3", "CODE_SIGNING_ALLOWED=NO"];
}

function checkout() {
  const git = gitIn(process.cwd());
  return { commit: git(["rev-parse", "HEAD"]).trim(), dirty: !!git(["status", "--porcelain"]) };
}

export async function runDestinations(pad, handset, parallel = false) {
  if (!parallel) {
    await pad();
    return handset();
  }
  // Keep the shared binaries alive until both runners have closed, even if one fails.
  const results = await Promise.allSettled([pad, handset].map(async start => start()));
  const failures = results.filter(r => r.status === "rejected").map(r => r.reason);
  if (failures.length) throw new AggregateError(failures, "Simulator validation failed");
}

async function full(pad, handset, parallel) {
  if (parallel) {
    const udid = /^id=[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i;
    if (!udid.test(pad) || !udid.test(handset) || pad.toLowerCase() === handset.toLowerCase()) {
      throw new Error("Parallel runs need separate simulator UDIDs in XENON_IPAD and XENON_IPHONE");
    }
  }
  const source = checkout();
  fast();
  // Standalone runs share incremental products. A full run owns its binaries until both devices finish.
  mkdirSync(".build", { recursive: true });
  const derivedData = mkdtempSync(resolve(".build", "xenon-full-"));
  try {
    run("xcodebuild", ["build-for-testing", ...buildArgs(derivedData), "-destination", "platform=iOS Simulator," + pad]);
    const current = checkout();
    if (current.commit !== source.commit || current.dirty !== source.dirty) {
      throw new Error("Checkout changed during the build. Cannot attribute these binaries.");
    }
    const products = join(derivedData, "Build/Products");
    const runs = readdirSync(products).filter(file => file.endsWith(".xctestrun"));
    if (runs.length !== 1) throw new Error("Expected exactly one test run specification in " + products);
    const build = { ...source, xctestrun: join(products, runs[0]) };
    await runDestinations(() => simulate(all, pad, build), () => simulate(phone, handset, build), parallel);
  } finally {
    rmSync(derivedData, { recursive: true, force: true });
  }
}

async function simulate(selection, device, build) {
  const root = ".build/xenon-results";
  mkdirSync(root, { recursive: true });
  const dir = mkdtempSync(join(root, "run-"));
  const path = join(dir, "tests.xcresult");
  const current = checkout();
  const action = build ? "test-without-building" : "test";
  const metadata = { ...(build ?? current), checkout: current, selection, device, action };
  writeFileSync(join(dir, "run.json"), JSON.stringify(metadata, null, 2));
  console.log("Results", path, metadata);
  const inputs = build ? ["-xctestrun", build.xctestrun] : buildArgs(resolve("DerivedData"));
  const args = [action, ...inputs, "-destination", "platform=iOS Simulator," + device,
    "-parallel-testing-enabled", "NO", "-resultBundlePath", path, ...selection.map(id => "-only-testing:" + id)];
  const [status, signal] = await once(spawn("xcodebuild", args, { stdio: "inherit" }), "close");
  if (!existsSync(path)) throw new Error(`No result bundle for ${device} (xcodebuild ${signal ?? status})`);
  const report = readBundle(path);
  writeFileSync(join(dir, "results.json"), JSON.stringify(report, null, 2));
  describe(report);
  verify(report.tests, selection);
  if (status !== 0 || report.tests.some(t => t.result === "Failed")) throw new Error("Check " + path);
}

function main([mode, ...args]) {
  if (mode === "health") {
    if (!args.length) throw new Error("Specify one or more .xcresult paths");
    const reports = [...new Set(args.map(path => resolve(path)))].map(readBundle);
    if (reports.length === 1) return describe(reports[0]);
    return console.table(recurring(reports));
  }
  if (mode === "failed") {
    if (args.length !== 1) throw new Error("Specify one .xcresult path");
    const report = readBundle(args[0]);
    if (report.devices.length !== 1) throw new Error("Expected one simulator for a focused rerun");
    const id = report.devices[0].deviceId;
    if (!id) throw new Error("Result bundle lacks a device ID");
    return simulate(failedSelection(report.tests), "id=" + id);
  }
  const pad = process.env.XENON_IPAD ? "id=" + process.env.XENON_IPAD : "name=iPad Pro 11-inch (M5),OS=latest";
  const handset = process.env.XENON_IPHONE ? "id=" + process.env.XENON_IPHONE : "name=iPhone 18 Pro,OS=latest";
  if (mode === "focus") {
    if (!args.length || args.some(id => !/^Xenon(?:UI)?Tests\/\w+(?:\/[^/]+)?$/.test(id))) {
      throw new Error("Specify XenonTests/Suite[/method] or XenonUITests/Suite[/method]");
    }
    return simulate(args, pad);
  }
  if (mode === "affected") {
    if (args.length && args.join(" ") !== "--dry-run") throw new Error("Expected --dry-run or no options");
    const paths = changedPaths();
    const selection = affected(paths);
    console.log("Selected", selection.length ? selection.join(" ") : "no native changes");
    if (args.length || !selection.length) return;
    if (paths.some(path => /^(Core\/Sources\/|Package\.)/.test(path))) fast();
    return simulate(selection, pad);
  }
  if (mode === "full" && args.length === 1 && args[0] === "--parallel") return full(pad, handset, true);
  if (args.length) throw new Error("Unexpected arguments for " + mode);
  switch (mode) {
    case "fast": return fast();
    case "phone": return simulate(phone, handset);
    case "integration": return simulate([hosted], pad);
    case "ui": return simulate([ui], pad);
    case "full": return full(pad, handset);
    default: throw new Error("Unknown test mode " + mode);
  }
}

if (import.meta.main) await main(process.argv.slice(2));
