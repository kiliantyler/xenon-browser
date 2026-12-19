#!/usr/bin/env node
// `pnpm tool-updates`: compares every pinned release binary (scripts/pinned-releases.cjs) and every action and package.json commit pin (@maudecode/ci and the
// site's @xenonbrowser/design) with upstream, and exits 1 when one is behind. It only reports: `pnpm design-update`
// proposes the design package's updates. A repository with releases is compared with its latest release, one without
// (MaudeCode/.github) with its default branch. Set GITHUB_TOKEN or GH_TOKEN to lift the anonymous API rate limit.
const { readdirSync, readFileSync } = require("node:fs");
const { join, relative } = require("node:path");
const { releases } = require("./pinned-releases.cjs");

const root = join(__dirname, "..");
const token = process.env.GITHUB_TOKEN || process.env.GH_TOKEN;

async function api(path) {
  const response = await fetch(`https://api.github.com/${path}`, {
    headers: { accept: "application/vnd.github+json", ...(token && { authorization: `Bearer ${token}` }) },
  });
  if (response.status === 404) return null;
  if (!response.ok) throw new Error(`GET ${path}: ${response.status} ${await response.text()}`);
  return response.json();
}

/** Each pinned repository with the commit and the files that pin it. */
function commitPins() {
  const pins = new Map();
  const add = (repo, sha, file) => {
    const pin = pins.get(repo) ?? { sha: new Set(), files: new Set() };
    pin.sha.add(sha);
    pin.files.add(relative(root, file));
    pins.set(repo, pin);
  };
  const yaml = readdirSync(join(root, ".github"), { recursive: true }).filter((name) => /\.ya?ml$/.test(name));
  for (const name of yaml) {
    const file = join(root, ".github", name);
    for (const [, repo, sha] of readFileSync(file, "utf8").matchAll(/uses:\s*([\w.-]+\/[\w.-]+)[^@\s]*@([0-9a-f]{40})/g)) {
      add(repo, sha, file);
    }
  }
  for (const manifest of [join(root, "package.json"), join(root, "site", "package.json")]) {
    for (const [, repo, sha] of readFileSync(manifest, "utf8").matchAll(/"github:([\w.-]+\/[\w.-]+)#([0-9a-f]{40})"/g)) {
      add(repo, sha, manifest);
    }
  }
  return pins;
}

async function latest(repo) {
  const release = await api(`repos/${repo}/releases/latest`);
  const ref = release ? release.tag_name : (await api(`repos/${repo}`)).default_branch;
  return { ref, sha: (await api(`repos/${repo}/commits/${encodeURIComponent(ref)}`)).sha };
}

async function main() {
  const rows = [];
  for (const [tool, { repo, tag }] of Object.entries(releases)) {
    const release = await api(`repos/${repo}/releases/latest`);
    rows.push({ tool, pinned: tag, latest: release.tag_name, current: release.tag_name === tag, where: "scripts/pinned-releases.cjs" });
  }
  for (const [repo, pin] of commitPins()) {
    const upstream = await latest(repo);
    const current = pin.sha.size === 1 && pin.sha.has(upstream.sha);
    const pinned = [...pin.sha].map((sha) => sha.slice(0, 12)).join(", ");
    rows.push({ tool: repo, pinned, latest: `${upstream.ref} ${upstream.sha.slice(0, 12)}`, current, where: [...pin.files].join(", ") });
  }
  for (const row of rows) console.log(`${row.current ? "current" : "BEHIND "}  ${row.tool}  pinned ${row.pinned}  latest ${row.latest}  (${row.where})`);
  if (rows.some((row) => !row.current)) process.exitCode = 1;
}

module.exports = { api };

if (require.main === module) {
  main().catch((error) => {
    console.error(error.message);
    process.exitCode = 2;
  });
}
