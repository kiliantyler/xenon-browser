// The iOS suite enforces these blocking-API restrictions even on hosts without a simulator.
// The Xenon scheme separately exercises progress while work is held.
import { readFileSync } from "node:fs";

function check(owner, rules, scope = /[\s\S]+/) {
  const file = (owner.startsWith("Core/") ? owner : "XenonApp/" + owner) + ".swift";
  const source = readFileSync(file, "utf8").replace(/^[ \t]*\/\/.*$/gm, "");
  const region = scope.exec(source);
  if (!region) throw new Error("Review the responsiveness rules for " + file);
  for (const [pattern, message] of rules) {
    const match = pattern.exec(region[0]);
    if (!match) continue;
    const line = source.slice(0, region.index + match.index).split("\n").length;
    console.error(file + ":" + line + " " + message);
    process.exitCode = 1;
  }
}

for (const owner of ["Browser/BrowserStore", "Core/Sources/XenonCore/LibraryModels"]) {
  check(owner, [[/\.sync\s*[{(]|\.wait\s*\(/, "Never join storage from a scene or clear action."]]);
}
check("Browser/BrowserStore", [
  [/(?<!\bTask\.detached\s*\{\s*try\s+\w+\s*)\.\s*isDefault\s*\(/,
    "Run the synchronous default-browser status query directly in a detached task."],
  [/(?<!await )\bkagiSession\.read\(\)/, "Read the session through the asynchronous Keychain owner."],
  [/\bAddressSuggestions\.LocalResults\s*\(/, "Schedule ranking through the shared suggestion request."],
]);
// Check the profile and scene separately so removing either boundary requires review.
for (const scope of [/^    final class Profile\b[\s\S]*?^    \}/m, /^    (?:private )?init\([\s\S]*?^    \}/m]) {
  check("Browser/BrowserStore", [
    [/\b(?:jpegData|pngData|contentsOfFile)\b|\b(?:Self|BrowserStore)\.read\(defaults, \[(?:Bookmark|HistoryEntry|SavedTab)/,
      "Defer image work and library decoding until controls are usable."],
  ], scope);
}
check("UI/BrowserRootView", [
  [/capturePagePreview\s*(?:\(\s*shown:|\{)/, "Open Tabs independently of snapshots."],
  [/await\s+\w+\.captureFeedbackSnapshot/, "Present Report a Problem independently of snapshots."],
]);
check("UI/SettingsView", [
  [/\b(?:String|Data)\s*\(\s*contentsOf:|BookmarkFile\.(?:read|html)\s*\(/,
    "Use asynchronous, on-demand bookmark transfers."],
], /struct ImportExportSettings\b[\s\S]*?^\}/m);
check("Browser/AppLinks", [
  [/catalog\.filter\s*\{/, "Yield between batches of installed-app probes."],
]);
check("Browser/BrowserWebView", [
  [/addUserScript|evaluateJavaScript|callAsyncJavaScript|URLSession|\.applyDarkPagesSetting\(/,
    "Prepare page themes in navigation policy and react to changes outside view updates."],
], /func updateUIView\b[\s\S]*?^    \}/m);
check("Browser/BrowserTab", [
  [/\b(?:String|Data)\(contentsOf:|URLSession\.shared/, "Keep script loading and network access off the tab's main actor."],
]);
check("Browser/DarkPages", [
  [/\b(?:String|Data)\(contentsOf:/, "Read the theme engine in the detached source task."],
], /private let session\b[\s\S]*$/);
