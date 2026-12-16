// Both release trains run this in the selected source checkout, after numbering
// and before signing. Keep the receipt outside the archive until verification.
import { execFileSync } from "node:child_process";
import { hash, randomUUID } from "node:crypto";
import { appendFileSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { isDeepStrictEqual } from "node:util";
import { uploadReceipt } from "./upload-receipts.mjs";
import { buildAppBundle, fetchReleases } from "../site/build.mjs";
import { bundleId as xenonBundleId, storeBase } from "./distribution.mjs";
import { releaseSources } from "../site/repository.mjs";
import { generateReleaseNotes } from "./release-notes.mjs";

function files(directory) {
  const result = {};
  for (const path of readdirSync(directory, { recursive: true, withFileTypes: true })) {
    if (!path.isFile() || path.name === "README.md") continue;
    const file = join(path.parentPath, path.name);
    result[file.slice(directory.length + 1)] = hash("sha256", readFileSync(file));
  }
  return result;
}

export function packageNotes(directory, { releases, current, sources }) {
  const { version, sha, number, notes } = current;
  validateBuild(current);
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

function validateBuild({ version, number, sha, tag }) {
  if (!/^\d+\.\d+\.\d+$/u.test(version) || !/^\d+(?:\.\d+)*$/u.test(number) ||
      !/^[a-f0-9]{40}$/u.test(sha) || tag.split("-")[0] !== "v" + version) throw new Error("Invalid archive identity");
}

function uploadIdentity({ bundleId, platform, variant, version, number, sha, tag }) {
  validateBuild({ version, number, sha, tag });
  if (bundleId !== xenonBundleId || platform !== "IOS" || !["", "internal"].includes(variant)) {
    throw new Error("Invalid upload identity");
  }
  return { bundleId, platform, variant, version, number, sha, tag };
}

function inputDigest({ proof, ...inputs }) {
  // The same HTML can come from different store bases, deltas or tester text.
  return hash("sha256", JSON.stringify(inputs));
}

function verifyInputs(archive, identity) {
  const { current, releases, sources, publishedAt, whatsNew, proof } = archive;
  if (!isDeepStrictEqual(archive.identity, identity) || !Array.isArray(releases) || !Array.isArray(sources) ||
      !Number.isFinite(Date.parse(publishedAt)) || typeof whatsNew !== "string" ||
      !current.delta?.trim() || !current.notes?.trim() ||
      !["tag", "version", "number", "sha"].every(k => current[k] === identity[k]) ||
      (current.store !== null && !/^[a-f0-9]{40}$/u.test(current.store)) || proof?.inputs !== inputDigest(archive)) {
    throw new Error("Conflicting archive receipt inputs");
  }
}

export async function prepareNotes(directory, input, context) {
  const identity = uploadIdentity(input);
  const published = context.releases.filter(r => !r.draft);
  const store = input.uploaded ? undefined : await storeBase(published, context.api, context.lookup);
  let saved;
  for (;;) {
    saved = await uploadReceipt(identity, context);
    if (!saved) {
      if (input.uploaded) throw new Error("Missing archive receipt for existing upload");
      break;
    }
    verifyInputs(saved, identity);
    if (input.uploaded || saved.current.store === store) break;
    // Apple allocated above every known build and upload. An interrupted
    // attempt reserved this number locally. Preserve it and skip forward.
    identity.number = identity.number.replace(/\d+$/u, part => String(BigInt(part) + 1n));
  }
  let archive = saved;
  if (!archive) {
    const { tag, version, number, sha } = identity;
    const { delta, whatsNew } = input;
    const releases = published.map(({ tag_name, body, published_at, html_url }) => ({ tag_name, body, published_at, html_url }));
    const notes = generateReleaseNotes({ sha, store });
    const current = { tag, version, number, sha, store, notes, delta };
    archive = { identity, current, releases, sources: context.sources ?? releaseSources(false),
      publishedAt: new Date().toISOString(), whatsNew };
  }
  const { current, releases, publishedAt, sources } = archive;
  // The offline page includes its date and adjacent releases. Render against
  // the original snapshot and compare every byte with the signed build.
  const proof = packageNotes(directory, { releases, current: { ...current, publishedAt }, sources });
  if (!saved) {
    archive.proof = { ...proof, inputs: inputDigest(archive) };
    verifyInputs(archive, identity);
  }
  verifyPackage(directory, archive.proof, current);
  return archive;
}

export async function verifyArchive(directory, archive, input, context) {
  const identity = uploadIdentity(input);
  verifyInputs(archive, identity);
  verifyPackage(directory, archive.proof, identity);
  const stored = await uploadReceipt(identity, context, input.uploaded ? undefined : archive);
  if (!isDeepStrictEqual(stored, archive)) throw new Error("Archive receipt changed before upload");
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { VERSION: version, BUILD: number, SHA: sha, TAG: tag, NOTES: delta, RUNNER_TEMP: temp,
    BUNDLE_ID: bundleId, VARIANT: variant, UPLOADED: uploaded, WHATS_NEW: whatsNew } = process.env;
  const receipt = join(temp, "notes-receipt.json");
  if (execFileSync("git", ["rev-parse", "HEAD"], { encoding: "utf8" }).trim() !== sha) throw new Error("Wrong source commit");
  if (!["true", "false"].includes(uploaded)) throw new Error("Missing Apple upload status");
  const input = { bundleId, platform: "IOS", variant, version, number, sha, tag, uploaded: uploaded === "true" };
  const releases = await fetchReleases();
  if (process.argv[2] === "verify") {
    const app = join(temp, "Xenon.xcarchive/Products/Applications/Xenon.app");
    const read = key => execFileSync("plutil", ["-extract", key, "raw", join(app, "Info.plist")], { encoding: "utf8" }).trim();
    const archive = JSON.parse(readFileSync(receipt));
    if (read("CFBundleIdentifier") !== bundleId || read("CFBundleShortVersionString") !== version ||
        read("CFBundleVersion") !== number) throw new Error("Signed app does not match the selected build");
    await verifyArchive(join(app, "Changelog"), archive, input, { releases });
    const delimiter = randomUUID();
    const record = variant ? "" : Buffer.from(JSON.stringify(archive.current)).toString("base64");
    appendFileSync(process.env.GITHUB_OUTPUT,
      `verified=true\nrecord=${record}\nwhats-new<<${delimiter}\n${archive.whatsNew}\n${delimiter}\n`);
  } else if (process.argv[2] === "prepare") {
    const archive = await prepareNotes("XenonApp/Resources/Changelog", { ...input, delta, whatsNew }, { releases });
    writeFileSync(receipt, JSON.stringify(archive));
    appendFileSync(process.env.GITHUB_OUTPUT, "build-number=" + archive.identity.number + "\n");
  } else throw new Error("Unknown archive operation");
}
