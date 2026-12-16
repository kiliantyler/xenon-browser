// Both release trains run this in the selected source checkout, after numbering
// and before signing. Keep the receipt outside the archive until verification.
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { appendFileSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { buildAppBundle, fetchReleases } from "../site/build.mjs";
import { storeBase } from "./distribution.mjs";
import { releaseSources } from "../site/repository.mjs";
import { generateReleaseNotes } from "./release-notes.mjs";

function files(directory) {
  const result = {};
  for (const path of readdirSync(directory, { recursive: true, withFileTypes: true })) {
    if (!path.isFile() || path.name === "README.md") continue;
    const file = join(path.parentPath, path.name);
    result[file.slice(directory.length + 1)] = createHash("sha256").update(readFileSync(file)).digest("hex");
  }
  return result;
}

export function packageNotes(directory, { releases, current, sources }) {
  const { tag, version, sha, number, notes } = current;
  if (!/^\d+(?:\.\d+)*$/u.test(number) || !/^[a-f0-9]{40}$/u.test(sha) ||
      tag.split("-")[0] !== "v" + version) throw new Error("Invalid archive identity");
  buildAppBundle(directory, { releases, current: { ...current, body: notes }, sources });
  const installed = readFileSync(join(directory, version + ".html"), "utf8");
  if (!installed.includes("Installed build " + number + "<") || !installed.includes("Xenon " + version + "</h1>")) {
    throw new Error("Current archive page does not match the selected build");
  }
  const identity = { version, number, sha };
  writeFileSync(join(directory, "build.json"), JSON.stringify(identity));
  const hashes = files(directory);
  for (const name of ["index.html", version + ".html", "style.css", "icon.png"]) {
    if (!hashes[name]) throw new Error("Missing " + name);
  }
  return { ...identity, hashes };
}

export function verifyPackage(directory, receipt, { version, number, sha }) {
  const packaged = JSON.parse(readFileSync(join(directory, "build.json"), "utf8"));
  for (const [key, value] of Object.entries({ version, number, sha })) {
    if (!value || receipt[key] !== value || packaged[key] !== value) throw new Error("Archive mismatch: " + key);
  }
  const actual = files(directory);
  for (const name of new Set([...Object.keys(actual), ...Object.keys(receipt.hashes)])) {
    if (actual[name] !== receipt.hashes[name]) throw new Error("Stale or missing archive resource: " + name);
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { VERSION: version, BUILD: number, SHA: sha, TAG: tag, NOTES: delta, RUNNER_TEMP: temp } = process.env;
  const receipt = join(temp, "notes-receipt.json");
  if (execFileSync("git", ["rev-parse", "HEAD"], { encoding: "utf8" }).trim() !== sha) throw new Error("Wrong source commit");
  if (process.argv[2] === "verify") {
    const app = join(temp, "Xenon.xcarchive/Products/Applications/Xenon.app");
    const read = key => execFileSync("plutil", ["-extract", key, "raw", join(app, "Info.plist")], { encoding: "utf8" }).trim();
    verifyPackage(join(app, "Changelog"), JSON.parse(readFileSync(receipt)), {
      version: read("CFBundleShortVersionString"), number: read("CFBundleVersion"), sha,
    });
  } else {
    const releases = (await fetchReleases()).filter(r => !r.draft);
    const store = await storeBase(releases);
    const notes = generateReleaseNotes({ sha, store });
    if (!delta?.trim()) throw new Error("Missing version notes");
    const current = { tag, version, number, sha, store, notes, delta };
    const directory = "XenonApp/Resources/Changelog";
    const proof = packageNotes(directory, { releases, current, sources: releaseSources(false) });
    verifyPackage(directory, proof, current);
    writeFileSync(receipt, JSON.stringify(proof));
    appendFileSync(process.env.GITHUB_OUTPUT, "record=" + Buffer.from(JSON.stringify(current)).toString("base64") + "\n");
  }
}
