// Selects the target commit, next-patch marketing version, and TestFlight notes
// for the internal-only TestFlight workflow (.github/workflows/testflight-internal.yml).
import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

export const APP_PATHS = [
  "XenonApp",
  "Core/Sources",
  "Config",
  "project.yml",
  "Xenon.xcodeproj",
  "Package.swift",
  "Package.resolved",
  "LICENSE",
  "changelog.d",
];

const STABLE_TAG_RE = /^v(\d+)\.(\d+)\.(\d+)$/u;

export function nextPatchVersion(tags) {
  let best = null;
  for (const raw of tags) {
    const tag = String(raw ?? "").trim();
    const match = tag.match(STABLE_TAG_RE);
    if (!match) continue;
    const tuple = [Number(match[1]), Number(match[2]), Number(match[3])];
    if (
      !best ||
      tuple[0] > best.tuple[0] ||
      (tuple[0] === best.tuple[0] && tuple[1] > best.tuple[1]) ||
      (tuple[0] === best.tuple[0] && tuple[1] === best.tuple[1] && tuple[2] > best.tuple[2])
    ) {
      best = { tag, tuple };
    }
  }
  if (!best) {
    return { latestTag: null, version: "0.1.0", tag: "v0.1.0" };
  }
  const [major, minor, patch] = best.tuple;
  const version = `${major}.${minor}.${patch + 1}`;
  return { latestTag: best.tag, version, tag: `v${version}` };
}

export function formatInternalWhatsNew({ sha, subject = "", notesText = "" }) {
  const shortSha = String(sha ?? "").trim().slice(0, 7);
  const header = shortSha ? `Internal build (${shortSha})` : "Internal build";
  const trimmedNotes = String(notesText ?? "").trim();
  if (trimmedNotes) {
    return `${header}\n\n${trimmedNotes}`;
  }
  const trimmedSubject = String(subject ?? "").trim();
  if (trimmedSubject) {
    return `${header}: ${trimmedSubject}`;
  }
  return header;
}

function runGit(args, cwd) {
  return execFileSync("git", args, { cwd, encoding: "utf8" }).trim();
}

function isAncestor(ancestor, descendant, cwd) {
  try {
    execFileSync("git", ["merge-base", "--is-ancestor", ancestor, descendant], {
      cwd,
      stdio: "ignore",
    });
    return true;
  } catch (err) {
    if (err && typeof err === "object" && err.status === 1) return false;
    throw err;
  }
}

export function selectInternalBuild({ shaInput = "", force = false, cwd = process.cwd() } = {}) {
  const rawTags = runGit(["tag", "--merged", "HEAD", "--list", "v*"], cwd);
  const tags = rawTags ? rawTags.split("\n") : [];
  const { latestTag, version, tag } = nextPatchVersion(tags);

  const explicitSha = String(shaInput ?? "").trim();
  let sha;
  let hasChanges = true;
  let reason;

  if (explicitSha) {
    sha = runGit(["rev-parse", "--verify", `${explicitSha}^{commit}`], cwd);
    reason = `Explicit commit ${sha.slice(0, 7)}.`;
  } else if (force) {
    sha = runGit(["rev-parse", "HEAD"], cwd);
    reason = "Forced upload of main head.";
  } else {
    sha =
      runGit(["log", "-n", "1", "--format=%H", "--", ...APP_PATHS], cwd) ||
      runGit(["rev-parse", "HEAD"], cwd);
    if (latestTag && isAncestor(sha, latestTag, cwd)) {
      hasChanges = false;
      reason = `No shipped app changes since ${latestTag}.`;
    } else {
      reason = latestTag ? `Shipped app changed since ${latestTag}.` : "No prior release tag.";
    }
  }

  const subject = runGit(["show", "-s", "--format=%s", sha], cwd);
  return {
    sha,
    shortSha: sha.slice(0, 7),
    subject,
    latestTag: latestTag ?? "",
    version,
    tag,
    hasChanges,
    reason,
  };
}

function formatGithubOutput(record) {
  const lines = [];
  for (const [key, rawValue] of Object.entries(record)) {
    const value = String(rawValue ?? "");
    if (value.includes("\n") || value.includes("\r")) {
      const delimiter = `EOF_${randomBytes(12).toString("hex")}`;
      lines.push(`${key}<<${delimiter}`, value, delimiter);
    } else {
      lines.push(`${key}=${value}`);
    }
  }
  return `${lines.join("\n")}\n`;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [command, ...args] = process.argv.slice(2);
  const get = (flag) => {
    const i = args.indexOf(flag);
    return i !== -1 ? args[i + 1] : undefined;
  };

  if (command === "select") {
    const result = selectInternalBuild({
      shaInput: get("--sha") ?? "",
      force: args.includes("--force"),
    });
    process.stdout.write(
      formatGithubOutput({
        sha: result.sha,
        "short-sha": result.shortSha,
        subject: result.subject,
        "latest-tag": result.latestTag,
        version: result.version,
        tag: result.tag,
        "has-changes": result.hasChanges ? "true" : "false",
        reason: result.reason,
      })
    );
  } else if (command === "whats-new") {
    const notesFile = get("--notes-file");
    const notesText = notesFile ? readFileSync(notesFile, "utf8") : "";
    process.stdout.write(
      `${formatInternalWhatsNew({
        sha: get("--sha") ?? "",
        subject: get("--subject") ?? "",
        notesText,
      })}\n`
    );
  } else {
    console.error("Usage: node scripts/testflight-internal.mjs <select|whats-new> [options]");
    process.exit(1);
  }
}
