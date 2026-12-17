// Local and hosted Xenon simulator tests. Keep selection and result interpretation independent of Xcode.
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { once } from "node:events";
import { appendFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { gitIn, select } from "@maudecode/ci/lib/suites.js";
import durations from "../.github/test-durations.json" with { type: "json" };
import routes from "../.github/ci-suites.json" with { type: "json" };

const hosted = "XenonTests";
const ui = "XenonUITests";
const all = [hosted, ui];
const shortRail = ui + "/EdgeToolbarUITests/testShortEditingRailScrollsToTheLastButton";
const phone = [
  hosted + "/BrowserSessionTests",
  ui + "/XenonUITests/testTabsCanCloseAPageWhileItsRendererIsWaiting",
  ui + "/XenonUITests/testTypingAnAddressSuggestsASiteToOpen",
  ui + "/XenonUITests/testReturnOpensTheCompletedLocalService",
  shortRail,
];

// Mean first-attempt seconds per iPad UI method across GetMac runs 50055995952
// and 50067331497, rounded by class. Count new tests even before they have timings.
const getMacSeconds = {
  AddressUITests: 51, EdgeToolbarUITests: 28, LibraryUITests: 40, PageToolsUITests: 32,
  SettingsUITests: 39, StartPageUITests: 67, TabOverviewUITests: 24, ViewportUITests: 36, XenonUITests: 19,
};

// Keep each class and its fixture together. Place the most expensive classes first, breaking
// ties in file order so independent machines always agree on the partition.
export function regressionShards(files, total) {
  if (total !== 3 && total !== 5) throw new Error("Expected three or five regression shards");
  const shards = Array.from({ length: total }, () => ({ pad: [], handset: [] }));
  shards[0].pad.push(hosted);
  shards.at(-1).handset = phone;
  const classes = [];
  for (const [file, source] of files) {
    const name = file.replace(/\.swift$/, "");
    const declarations = [...source.matchAll(/\bclass\s+(\w+)\s*:/g)];
    const count = source.match(/\bfunc\s+test\w*\s*\(/g)?.length ?? 0;
    if (name === "BrowserUITests" && declarations.length === 1 && !count) continue;
    if (declarations.length !== 1 || declarations[0][1] !== name || !name.endsWith("UITests") || !count) {
      // New file conventions must not silently drop any UI tests.
      shards[1].pad.push(ui);
      return shards;
    }
    const cost = total === 3 ? count * (getMacSeconds[name] ?? 35) : count;
    classes.push({ id: ui + "/" + name, cost });
  }
  if (!classes.length) throw new Error("No UI test classes found");
  // Reserve seconds on GetMac for hosted iPad tests, package checks and the phone run.
  // GitHub uses method counts and runs the phone independently on its fifth Mac.
  const loads = total === 3 ? [360, 120, 300] : [8, 2, 0, 0];
  // Exercise WebKit on the hosted target before the address suite's loopback pages.
  const addressClass = classes.findIndex(item => item.id === ui + "/AddressUITests");
  if (addressClass >= 0) {
    const [item] = classes.splice(addressClass, 1);
    shards[0].pad.push(item.id);
    loads[0] += item.cost;
  }
  for (const { id, cost } of classes.sort((a, b) => b.cost - a.cost)) {
    const index = loads.indexOf(Math.min(...loads));
    shards[index].pad.push(id);
    loads[index] += cost;
  }
  return shards;
}

// Keep the per-feature owners here. UI selectors cover interactions, while app-hosted
// tests exercise the real store and WebKit without driving the accessibility tree.
const session = hosted + "/BrowserSessionTests";
const privacy = hosted + "/BrowserPrivacyTests";
const journey = (suite, method) => ui + "/" + suite + "UITests" + (method ? "/" + method : "");
const settings = journey("Settings", "testSettingsSurface");
const search = journey("Settings", "testSettingsSearchOpensToolbarsOnTheActiveLayout");
const website = journey("Settings", "testWebsiteSettingsPanel");
const rail = journey("EdgeToolbar", "testCustomizeToolbarFromTheHandle");
const tabs = journey("TabOverview", "testTabOverviewSelectsAndClosesAPrivateTab");
const address = phone.filter(id => id.startsWith(journey("Xenon") + "/"));
const shared = [hosted, ...address, tabs, website];
const viewport = journey("Viewport", "testScrollingDownTucksTheToolbarsAndScrollingUpReturnsThem");
const chrome = [...shared, rail, viewport];
// Exercise each feature through the common launch fixture. A fixture-only edit still
// runs every class because it has no feature owner to supply more specific coverage.
const smoke = [...address, tabs, website, rail, viewport, settings, journey("Address", "testTypingReplacesOnlyTheCompletedAddressSuffix"),
  journey("StartPage", "testTheStartPageShowsTheSectionsChosenForIt"),
  journey("Library", "testBookmarkEditorFromSettingsNeedsNoOpenTab"),
  journey("PageTools", "testReadingOfflineAfterOriginStops")];

// The session extensions share one XCTestCase. Resolve their actual methods instead
// of making a cookie-banner change run every launch, tab and viewport case.
function sessionMethods(file) {
  const path = resolve(import.meta.dirname, "../Core/Tests/XenonCoreTests", file + ".swift");
  if (!existsSync(path)) return [session];
  const source = readFileSync(path, "utf8");
  const methods = [...source.matchAll(/^    func (test\w+)\(\)/gm)].map(match => session + "/" + match[1]);
  if (!methods.length || methods.length !== source.match(/\bfunc test/g)?.length || source.includes("XCTSkip")) return [session];
  return methods;
}

const owners = {
  "Browser/CookieAnswers": sessionMethods("SessionNavigationTests"),
  "Browser/DarkPages": [...sessionMethods("SessionDarkPageTests"), privacy],
  "Browser/FilterLists": [privacy],
  "Browser/AppLinks": [hosted + "/LinkConsentTests", session],
  "Browser/Downloads": [hosted + "/DownloadStoreTests", journey("PageTools", "testInterruptedDownloadOffersRetryAndReplacesTheFailure")],
  "Browser/BrowserHaptics": [journey("Settings", "testHapticStrengthPersistsWhenOpenedFromSearch")],
  "Browser/BrowserStore": shared,
  "Browser/BrowserTab": shared,
  "Browser/BrowserWebView": [...shared, journey("Viewport")],
  "UI/BrowserRootView": chrome,
  "UI/BrowserChrome": chrome,
  "UI/BrowserNotices": [session, journey("TabOverview", "testPageNoticesStayCenteredAboveTheAddressWithASideRail")],
  "UI/SettingsView": [hosted, settings, search, website, journey("Library", "testBookmarkEditorFromSettingsNeedsNoOpenTab")],
  "UI/OpenLinksInApps": [hosted + "/LinkConsentTests", settings],
  "UI/NewTabView": [session, journey("StartPage"), journey("Address", "testTypingReplacesOnlyTheCompletedAddressSuffix")],
  "UI/PageErrorView": [session, journey("Address")],
  "UI/ConnectionPanel": [session, journey("Address", "testLockAndPageMenuOpenTheConnectionPanelForAnInsecurePage")],
  "UI/AddressSuggestionsPage": [hosted, journey("Address"), ...address],
  "UI/TabOverview": [session, journey("TabOverview"), ...address],
  "UI/LibraryView": [session, journey("Library"), journey("PageTools", "testReadingOfflineAfterOriginStops")],
  "UI/ToolbarEditor": [rail, search, journey("EdgeToolbar", "testToolbarTrayScrollsFromAButtonWithoutAddingIt")],
  "UI/BrowserWalkthrough": ["EssentialsKeepPracticeGesturesOnTheirPage", "PowerFeaturesCarryTabLayoutIntoSettings",
    "CanBeSkippedAndReplayedFromAbout"].map(name => journey("Settings", "testWalkthrough" + name))
    .concat(journey("Settings", "testWelcomeCookieChoiceCarriesIntoPrivacySettings")),
  "UI/ShieldsPanel": [privacy, website],
  "UI/PrivateLock": shared,
  "UI/XenonTheme": [session, settings, journey("Settings", "testSwipingBackFromSupportReturnsToLockedTheme")],
  "UI/FeedbackSheet": [website, journey("EdgeToolbar", "testPrivatePageReportOffersTheAddressAndCanOmitIt"),
    journey("EdgeToolbar", "testPrivatePageCanResumeAnOlderReportWithoutAddingTheCurrentAddress"),
    journey("Settings", "testSettingsAboutOffersBothTopicsAndLetsYouOptOutOfTriage")],
  SupportStore: [hosted + "/SupportStoreTests", journey("Settings", "testLockedBrowserThemeOpensSupportWithoutSelectingIt")],
};
const core = {
  Acknowledgements: [], AppIcons: [], CertificateSummary: [], DefaultBrowser: [], Feedback: [],
  NavigationFailure: [], PageColour: [], PageTools: [], ReleaseNotes: [], WellKnownSites: [],
  AppLinks: owners["Browser/AppLinks"], FilterLists: [privacy], Privacy: [privacy, hosted + "/BrowserRetentionTests", website],
  BrowserLayout: chrome, BrowserMenus: [settings, search, rail], AddressResolution: [session, ...address],
  PublicSuffixList: [session, privacy], LibraryModels: shared, TabSets: [session, tabs],
  ReleaseHighlights: [session, journey("Settings", "testHighlightsPageBySwipeAndSideTap")],
  SiteIcons: [hosted + "/SiteIconLifecycleTests"],
};
// Every native plan runs SwiftPM. These files also need the app host for iOS-only
// cases or for branches that read shipped resources from the application bundle.
const hostedTests = new Set(["AcknowledgementsTests", "AddressResolutionTests", "AppIconsTests", "BrowserPrivacyTests",
  "BrowserRetentionTests", "DownloadStoreTests", "FeedbackTests", "PageToolsTests", "SupportStoreTests"]);
const packageTests = new Set(["AppLinks", "BrowserLayout", "BrowserMenus", "CertificateSummary", "DefaultBrowser",
  "FilterList", "LibraryModels", "NavigationFailure", "PageColour", "Privacy", "ReleaseNotes", "SiteIcons"].map(key => key + "Tests"));
const phoneOwners = new Set(["Browser/BrowserStore", "Browser/BrowserWebView", "Browser/BrowserTab", "UI/BrowserRootView",
  "UI/BrowserChrome", "UI/TabOverview", "UI/AddressSuggestionsPage", "UI/ToolbarEditor", "BrowserLayout", "LibraryModels", "AddressResolution"]);

// Drop a child only when the parent selector really runs it.
function compact(ids) {
  return [...ids].filter(id => ![...ids].some(parent => id.startsWith(parent + "/")));
}

export function plan(paths, changedUI = new Map()) {
  const chosen = new Set();
  const phoneMethods = new Set();
  const appChange = paths.some(path => /^XenonApp\/.+\.swift$/.test(path) || path.startsWith("Core/Sources/"));
  let native = false, handset = false;
  for (const entry of select(routes, paths).paths) {
    if (!entry.suites.includes("ios")) continue;
    const path = entry.path;
    // Suite infrastructure may select all of hosted CI without changing any native binaries.
    if (entry.rule !== null && (path.startsWith(".github/") ||
        [".node-version", "package.json", "XenonApp/AGENTS.md", "scripts/xenon-tests.mjs"].includes(path))) continue;
    native = true;
    const app = /^XenonApp\/(.+)\.swift$/.exec(path)?.[1];
    const model = /^Core\/Sources\/XenonCore\/(\w+)\.swift$/.exec(path)?.[1];
    const suite = /^Core\/Tests\/XenonCoreTests\/(\w+)\.swift$/.exec(path)?.[1];
    const feature = app ?? model;
    if (feature && Object.hasOwn(app ? owners : core, feature)) {
      for (const id of (app ? owners : core)[feature]) chosen.add(id);
      handset ||= phoneOwners.has(feature);
    } else if (appChange && (path === "Xenon.xcodeproj/project.pbxproj" ||
        (path === "UITests/BrowserUITests.swift" && !changedUI.has(path)))) {
      // CI verifies regeneration. A project.yml change still takes the full fallback.
      if (path === "Xenon.xcodeproj/project.pbxproj") chosen.add(hosted);
      for (const id of smoke) chosen.add(id);
      handset = true;
    } else if (path.startsWith("UITests/")) {
      const name = /^UITests\/(\w+UITests)\.swift$/.exec(path)?.[1];
      const ids = changedUI.get(path) ?? [name && name !== "BrowserUITests" ? ui + "/" + name : ui];
      // The short rail deliberately skips on iPad. A method-only edit must run on the phone.
      for (const id of ids) {
        if (id !== shortRail) chosen.add(id);
        if (phone.includes(id)) phoneMethods.add(id);
        else handset ||= phone.some(test => test.startsWith(id + "/"));
      }
    } else if (suite && /^(BrowserSession|Session\w+)Tests$/.test(suite)) {
      for (const id of ["SessionNavigationTests", "SessionDarkPageTests"].includes(suite) ? sessionMethods(suite) : [session]) chosen.add(id);
      if (suite === "SessionDarkPageTests") chosen.add(privacy);
      handset ||= ["SessionLaunchTests", "SessionViewportTests", "SessionTabTests"].includes(suite);
    } else if (hostedTests.has(suite)) {
      chosen.add(hosted + "/" + suite);
    } else if (suite && packageTests.has(suite)) {
      if (suite === "AppLinksTests") chosen.add(hosted + "/LinkConsentTests");
      if (suite === "SiteIconsTests") chosen.add(hosted + "/SiteIconLifecycleTests");
    } else if (path === "Config/Info.plist") {
      chosen.add(hosted);
    } else {
      return { native: true, pad: all, handset: phone, fallback: path };
    }
  }
  return { native, pad: compact(chosen), handset: handset ? phone : [...phoneMethods] };
}

function uiSources() {
  return readdirSync("UITests", { recursive: true }).filter(file => file.endsWith(".swift")).sort()
    .map(file => [file, readFileSync(join("UITests", file), "utf8")]);
}

// Only extract ordinary members in the suite's four-space layout. Lifecycle
// overrides, properties and unfamiliar declarations stay in the fixture.
function uiMembers(text) {
  const methods = new Map();
  const member = /^    (?:@MainActor )?(?:private )?func (\w+)\([^{}]*\{(?:[^\n]*\}|\n[\s\S]*?^    \})$/gm;
  const fixture = text.replace(member, (source, method) => {
    if (methods.has(method) || /^(setUp|tearDown)/.test(method)) return source;
    if (method.startsWith("test") && !/func test\w+\(\)/.test(source)) return source;
    methods.set(method, source);
    return "";
  }).replace(/^\s*\/\/.*$/gm, "").replace(/^\s*\n/gm, "");
  return { methods, fixture };
}

// Follow helper references through other helpers, even when a caller's file
// didn't change. A reference outside a method can affect every test in scope.
function callers({ methods, fixture }, changed) {
  const affected = new Set(changed);
  // Interpolations can contain nested quotes and use raw-string delimiters.
  // Keep those lines intact so stripping a literal never hides a caller.
  const references = source => source.split("\n").map(line =>
    /\\#*\(/.test(line) ? line : line.replace(/"(?:\\.|[^"\\])*"|\/\/.*/g, " ")).join("\n");
  const outside = references(fixture);
  const bodies = [...methods].map(([key, source]) => [key, references(source)]);
  // Set iteration visits newly discovered callers and terminates even for cycles.
  for (const method of affected) {
    const reference = new RegExp("\\b" + method + "\\b");
    if (reference.test(outside)) return;
    for (const [key, source] of bodies) {
      if (!affected.has(key) && reference.test(source)) affected.add(key);
    }
  }
  return affected;
}

export function changedMethods(name, before, after, files = []) {
  const first = uiMembers(before), last = uiMembers(after);
  if (first.fixture !== last.fixture) return;
  const changed = [...new Set([...first.methods.keys(), ...last.methods.keys()])]
    .filter(key => first.methods.get(key) !== last.methods.get(key));
  const affected = callers(last, changed);
  if (!affected?.size) return;
  const selected = new Set();
  function addTests(suite, members, users) {
    for (const method of members.methods.keys()) {
      if (method.startsWith("test") && users.has(method)) selected.add(ui + "/" + suite + "/" + method);
    }
  }
  if (name === "BrowserUITests") {
    for (const [file, source] of files) {
      if (file === "BrowserUITests.swift") continue;
      const suite = /^(\w+UITests)\.swift$/.exec(file)?.[1];
      if (!suite || !source.includes("class " + suite + ": BrowserUITests")) return;
      const members = uiMembers(source);
      const users = callers(members, affected);
      if (!users) return;
      addTests(suite, members, users);
    }
  } else {
    addTests(name, last, affected);
  }
  if (selected.size) return [...selected];
}

function changedPlan() {
  const git = gitIn(process.cwd());
  const base = git(["merge-base", "origin/main", "HEAD"]).trim();
  const paths = [
    git(["diff", "--no-renames", "--name-only", "-z", base, "--"]),
    git(["ls-files", "--others", "--exclude-standard", "-z"]),
  ].join("").split("\0").filter(Boolean);
  const methods = new Map();
  for (const path of paths) {
    const name = /^UITests\/(\w+UITests)\.swift$/.exec(path)?.[1];
    if (!name || !existsSync(path) || !git(["ls-tree", base, "--", path])) continue;
    const ids = changedMethods(name, git(["show", base + ":" + path]), readFileSync(path, "utf8"),
      name === "BrowserUITests" ? uiSources() : []);
    if (ids) methods.set(path, ids);
  }
  return plan(paths.map(path => path.startsWith("UITests/") && !existsSync(path) ? "UITests/" : path), methods);
}

// Parameterized Swift Testing cases put their diagnostics under the failing argument.
function failureMessages(nodes = []) {
  return nodes.flatMap(node => node.nodeType === "Failure Message" ? [node.name] : failureMessages(node.children));
}

export function cases(nodes) {
  return nodes.flatMap(node => {
    if (node.nodeType !== "Test Case") return cases(node.children ?? []);
    if (!node.nodeIdentifierURL) {
      throw new Error([node.name ?? "Missing test identifier", ...failureMessages(node.children)].join(": "));
    }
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

function readBundle(path, allowRelaunch = false) {
  const { devices, testNodes } = JSON.parse(execFileSync("xcrun", ["xcresulttool", "get", "test-results", "tests", "--path", path],
    { encoding: "utf8", maxBuffer: 32 * 1024 * 1024 }));
  if (allowRelaunch && startupStall(testNodes)) return { devices, stalled: true };
  return { devices, tests: cases(testNodes) };
}

// Xcode reports an Accessibility startup stall as a synthetic case. Require a
// single path down the entire tree so a partially executed suite never restarts.
function startupStall(nodes) {
  while (nodes?.length === 1) {
    const [node] = nodes;
    if (node.nodeType === "Test Suite" && node.name === "System Failures" && node.children?.length === 1) {
      const [issue] = node.children;
      return issue.nodeType === "Test Case" && !issue.nodeIdentifierURL && issue.result === "Failed"
        && failureMessages(issue.children).some(message =>
          message.startsWith("The test runner crashed while preparing to run tests:") && message.includes("handleStalledWait:"));
    }
    if (node.nodeType === "Test Case") return false;
    nodes = node.children;
  }
  return false;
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

// Preserve call order rather than sorting randomly named result directories. Do not
// export raw failure messages, URLs or device identifiers in the triage artifact.
function testHistories(reports) {
  const rows = new Map();
  for (const { devices, tests } of reports) {
    if (devices.length !== 1) throw new Error("Compare single-device bundles only");
    const [{ modelName, osVersion }] = devices;
    for (const { id, result, seconds } of tests) {
      const key = JSON.stringify([modelName, osVersion, id]);
      const row = rows.get(key) ?? { modelName, osVersion, id, attempts: [] };
      row.attempts.push({ result, seconds });
      rows.set(key, row);
    }
  }
  return [...rows.values()];
}

// A mix of passes and failures warrants investigation. The inputs can span different commits.
export function recurring(reports) {
  return testHistories(reports).map(({ modelName, osVersion, id, attempts }) => ({
    test: [modelName, osVersion, id].join(" "), runs: attempts.length,
    failures: attempts.filter(a => a.result === "Failed").length,
    skips: attempts.filter(a => a.result === "Skipped").length,
  })).filter(row => row.runs > 1 && (row.failures || row.skips))
    .sort((a, b) => b.failures - a.failures || b.skips - a.skips);
}

function reportHealth({ commit, shard }, reports) {
  const { budgetSeconds } = durations;
  const findings = testHistories(reports).flatMap(row => {
    const failed = row.attempts.some(a => a.result === "Failed");
    const flaky = failed && row.attempts.at(-1).result === "Passed";
    const slow = row.attempts.some(a => a.seconds > budgetSeconds && a.result !== "Skipped");
    return failed || slow ? [{ ...row, flaky, slow }] : [];
  });
  writeFileSync(".build/test-health.json", JSON.stringify({ commit, shard, budgetSeconds, findings }, null, 2));
  if (!process.env.GITHUB_STEP_SUMMARY) return;
  const lines = ["### Simulator health", "", "Tests over " + budgetSeconds + "s or with failures, in attempt order.", ""];
  if (!findings.length) lines.push("No slow or failed cases recorded.");
  for (const row of findings) {
    const label = [row.id, row.modelName, row.osVersion].join(" ").replace(/[^a-zA-Z0-9_./():, -]/g, "_");
    const outcomes = row.attempts.map(a => a.result + (a.seconds == null ? "" : " " + a.seconds.toFixed(1) + "s"));
    lines.push("- `" + label + "` " + outcomes.join(" → ") + (row.flaky ? " **Recovered on retry**" : ""));
  }
  appendFileSync(process.env.GITHUB_STEP_SUMMARY, lines.join("\n") + "\n");
}

function run(command, args) {
  const child = spawnSync(command, args, { stdio: "inherit" });
  if (child.error) throw child.error;
  if (child.status !== 0) throw new Error(command + " exited with " + (child.signal || child.status));
}

// The hook only needs proof that the package builds. Hash the small package inputs
// so a successful test before staging still counts after the commit is created.
function packageKey() {
  const files = gitIn(process.cwd())(["ls-files", "-co", "--exclude-standard", "-z", "--",
    "Package.swift", "Package.resolved", "Core"]).split("\0").filter(Boolean).sort();
  if (!files.includes("Package.swift")) return;
  const hash = createHash("sha256").update(execFileSync("xcodebuild", ["-version"]));
  // /usr/bin/git exports the default SDKROOT to hooks. Compare the effective SDK in both environments.
  const sdk = process.env.SDKROOT || execFileSync("xcrun", ["--show-sdk-path"], { encoding: "utf8" }).trim();
  hash.update(JSON.stringify([process.env.DEVELOPER_DIR, process.env.TOOLCHAINS, sdk, process.arch]));
  for (const file of files) {
    if (!existsSync(file)) return;
    hash.update(JSON.stringify(file)).update(createHash("sha256").update(readFileSync(file)).digest());
  }
  return hash.digest("hex");
}

function fast(prePush = false) {
  run("node", ["scripts/check-responsiveness.mjs"]);
  const receipt = ".build/xenon-package-build";
  const key = packageKey();
  if (prePush && key && existsSync(receipt) && readFileSync(receipt, "utf8") === key) {
    console.log("Package build already verified");
    return;
  }
  rmSync(receipt, { force: true });
  run("xcrun", ["swift", ...(prePush ? ["build", "--build-tests"] : ["test"]), "--jobs", "3"]);
  if (key && key === packageKey()) {
    mkdirSync(".build", { recursive: true });
    writeFileSync(receipt, key);
  }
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
  const build = buildLocalTests(source);
  await runDestinations(() => simulate(all, pad, build), () => simulate(phone, handset, build), parallel);
}

// Compile without reserving a device. Once this process exits, the pool can
// build another checkout while Simlock leases a simulator for XCTest.
function buildLocalTests(source = checkout()) {
  const derivedData = resolve("DerivedData");
  run("xcodebuild", ["build-for-testing", "-project", "Xenon.xcodeproj", "-scheme", "Xenon",
    "-derivedDataPath", derivedData, "-destination", "generic/platform=iOS Simulator",
    "-jobs", "3", "ARCHS=arm64", "CODE_SIGNING_ALLOWED=NO"]);
  const current = checkout();
  if (current.commit !== source.commit || current.dirty !== source.dirty) {
    throw new Error("Checkout changed during the build. Cannot attribute these binaries.");
  }
  return builtTests(derivedData, source);
}

function builtTests(derivedData, source) {
  const products = join(derivedData, "Build/Products");
  const runs = readdirSync(products).filter(file => file.endsWith(".xctestrun"));
  if (runs.length !== 1) throw new Error("Expected exactly one test run specification in " + products);
  return { ...source, xctestrun: join(products, runs[0]) };
}

async function simulate(selection, device, build = buildLocalTests(), retries = 0, reports) {
  const root = ".build/xenon-results";
  mkdirSync(root, { recursive: true });
  const dir = mkdtempSync(join(root, "run-"));
  const path = join(dir, "tests.xcresult");
  const action = "test-without-building";
  const metadata = { ...build, checkout: checkout(), selection, device, action };
  writeFileSync(join(dir, "run.json"), JSON.stringify(metadata, null, 2));
  console.log("Results", path, metadata);
  const args = [action, "-xctestrun", build.xctestrun, "-destination", "platform=iOS Simulator," + device,
    "-parallel-testing-enabled", "NO", "-resultBundlePath", path, ...selection.map(id => "-only-testing:" + id)];
  const [status, signal] = await once(spawn("xcodebuild", args, { stdio: "inherit" }), "close");
  if (!existsSync(path)) throw new Error(`No result bundle for ${device} (xcodebuild ${signal ?? status})`);
  // The relaunch and all focused retries pin the simulator by ID.
  const report = readBundle(path, build.shard && status === 65 && !device.startsWith("id="));
  writeFileSync(join(dir, "results.json"), JSON.stringify(report, null, 2));
  const id = report.devices.length === 1 && report.devices[0].deviceId;
  if (build.shard && (!id || (device.startsWith("id=") && device !== "id=" + id))) {
    throw new Error("Unexpected regression simulator for " + path);
  }
  if (report.stalled) {
    console.warn("::warning::XCTest stalled before running any tests. Relaunching once on " + id);
    return simulate(selection, "id=" + id, build, retries, reports);
  }
  describe(report);
  verify(report.tests, selection);
  const failed = report.tests.some(t => t.result === "Failed");
  reports?.push(report);
  if (failed && retries && id && (status === 65 || status === 0)) {
    const subset = failedSelection(report.tests);
    console.warn("::warning::Retrying only failed tests on " + id + ": " + subset.join(", "));
    return simulate(subset, "id=" + id, build, retries - 1, reports);
  }
  if (status !== 0 || failed) throw new Error("Check " + path);
  return path;
}

// Only reuse clean, identical validation in this checkout. A failed invocation invalidates
// the previous receipt before it starts. Explicit focus, retry and full runs always execute.
function receiptKey(source, selection, pad, handset) {
  if (source.dirty || process.env.TEST_POOL_HOST === "remote") return;
  const version = execFileSync("xcodebuild", ["-version"], { encoding: "utf8" });
  const runtime = selection.pad.length || selection.handset.length
    ? execFileSync("xcrun", ["simctl", "list", "runtimes", "-j"], { encoding: "utf8" }) : undefined;
  return JSON.stringify({ source, selection, pad, handset, version, runtime, developer: process.env.DEVELOPER_DIR,
    host: process.env.TEST_POOL_HOST });
}

async function validate(selection, pad, handset) {
  const source = checkout();
  const receipt = ".build/xenon-validation.json";
  const key = receiptKey(source, selection, pad, handset);
  if (key && existsSync(receipt)) {
    const previous = JSON.parse(readFileSync(receipt, "utf8"));
    if (previous.key === key && previous.bundles.every(path => existsSync(path))) {
      console.log("Reusing verified validation", source.commit, previous.bundles);
      return;
    }
  }
  rmSync(receipt, { force: true });
  fast();
  const bundles = [];
  if (selection.pad.length || selection.handset.length) {
    const build = buildLocalTests(source);
    if (selection.pad.length) bundles.push(await simulate(selection.pad, pad, build));
    if (selection.handset.length) bundles.push(await simulate(selection.handset, handset, build));
  }
  if (key && JSON.stringify(checkout()) === JSON.stringify(source)) {
    mkdirSync(".build", { recursive: true });
    writeFileSync(receipt, JSON.stringify({ key, bundles }));
  }
}

async function main([mode, ...args]) {
  if (mode === "health") {
    if (!args.length) throw new Error("Specify one or more .xcresult paths");
    const reports = [...new Set(args.map(path => resolve(path)))].map(path => readBundle(path));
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
  if (mode === "ci-shard") {
    const [index, total] = args.map(Number);
    if (args.length !== 3 || !Number.isInteger(index) || index < 1 || index > total) {
      throw new Error("Expected shard index, total shards and DerivedData");
    }
    const shard = regressionShards(uiSources(), total)[index - 1];
    const build = builtTests(resolve(args[2]), { ...checkout(), shard: index });
    // In the whole-bundle fallback, only one Mac runs UI tests. Preserve its
    // siblings' empty assignments explicitly for the artifact check.
    if (!shard.pad.length && !shard.handset.length) {
      mkdirSync(".build/xenon-results", { recursive: true });
      writeFileSync(".build/xenon-results/assignment.json", JSON.stringify({ ...build, ...shard }));
      return;
    }
    const errors = [], reports = [];
    for (const [selection, device] of [[shard.pad, pad], [shard.handset, handset]]) {
      if (!selection.length) continue;
      try {
        await simulate(selection, device, build, 2, reports);
      } catch (error) {
        errors.push(error);
      }
    }
    if (reports.length) reportHealth(build, reports);
    if (errors.length) throw new AggregateError(errors, "Simulator regression failed");
    return;
  }
  if (mode === "focus") {
    if (!args.length || args.some(id => !/^Xenon(?:UI)?Tests\/\w+(?:\/[^/]+)?$/.test(id))) {
      throw new Error("Specify XenonTests/Suite[/method] or XenonUITests/Suite[/method]");
    }
    return simulate(args, pad);
  }
  if (mode === "affected") {
    if (args.length && args.join(" ") !== "--dry-run") throw new Error("Expected --dry-run or no options");
    const selection = changedPlan();
    console.log("Validation", selection);
    if (args.length || !selection.native) return;
    return validate(selection, pad, handset);
  }
  if (mode === "full" && args.length === 1 && args[0] === "--parallel") return full(pad, handset, true);
  if (args.length) throw new Error("Unexpected arguments for " + mode);
  switch (mode) {
    case "fast": return fast();
    case "prepush": return fast(true);
    case "phone": return simulate(phone, handset);
    case "integration": return simulate([hosted], pad);
    case "ui": return simulate([ui], pad);
    case "full": return full(pad, handset);
    default: throw new Error("Unknown test mode " + mode);
  }
}

if (import.meta.main) {
  const args = process.argv.slice(2);
  // A kernel lock survives neither a crash nor a killed process. Waiting here holds no lease.
  if (process.platform === "darwin" && !args.includes("--dry-run") && !["health", "fast", "prepush"].includes(args[0]) &&
      process.env.XENON_TEST_LOCK !== process.cwd()) {
    mkdirSync(".build", { recursive: true });
    const child = spawnSync("/usr/bin/lockf", ["-k", ".build/xenon-test.lock", process.execPath, process.argv[1], ...args], {
      stdio: "inherit", env: { ...process.env, XENON_TEST_LOCK: process.cwd() },
    });
    if (child.error) throw child.error;
    process.exitCode = child.status ?? 1;
  } else {
    await main(args);
  }
}
