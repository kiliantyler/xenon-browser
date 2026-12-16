import { execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { packageNotes, verifyPackage } from "./archive-notes.mjs";
import { deployIfChanged, reconcile, storeBase, publish } from "./distribution.mjs";
import { history, publication } from "../site/distribution.mjs";
import { build } from "../site/build.mjs";

const first = { tag: "v1.5.0", version: "1.5.0", sha: "a".repeat(40), number: "1",
  notes: "### New\n- Save tabs.\n- Restore windows.", delta: "### New\n- Restore windows." };
const second = { ...first, number: "2", sha: "b".repeat(40), notes: first.notes + "\n- Pin tabs.", delta: "- Pin tabs." };

function scratch(t) {
  const dir = mkdtempSync(join(tmpdir(), "xenon-builds-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

test("installed copies retain their own cumulative notes and reject stale archive resources", t => {
  const one = scratch(t);
  const two = scratch(t);
  const releases = [{ tag_name: first.tag, ...publication([first]) }];
  const receipt = packageNotes(one, { current: first, releases });
  packageNotes(two, { current: second, releases });
  const page = dir => readFileSync(join(dir, "1.5.0.html"), "utf8");
  assert.match(page(one), /Installed build 1[\s\S]*Save tabs\.[\s\S]*Restore windows\./u);
  assert.doesNotMatch(page(one), /Pin tabs/u);
  assert.match(page(two), /Installed build 2[\s\S]*Pin tabs/u);
  verifyPackage(one, receipt, first);
  assert.throws(() => verifyPackage(one, receipt, second), /mismatch/u);
  writeFileSync(join(one, "1.5.0.html"), page(two));
  assert.throws(() => verifyPackage(one, receipt, first), /1\.5\.0\.html/u);
  assert.throws(() => packageNotes(two, { current: { ...second, notes: "" }, releases }), /Missing current/u);
});

function appleFixture() {
  const state = { beta: "WAITING_FOR_BETA_REVIEW", store: false, expired: false, group: true };
  const row = (id, attributes) => ({ id, attributes });
  const api = async (method, path) => {
    assert.equal(method, "GET");
    const { pathname, searchParams } = new URL(path, "https://example.com");
    switch (pathname) {
      case "/v1/apps/42/buildUploads":
        return { data: [row("u", { state: { state: "COMPLETE" }, cfBundleVersion: "1" })] };
      case "/v1/buildUploads/u/buildUploadFiles": return { data: [row("file", { fileName: state.file })] };
      case "/v1/apps": return { data: [row("42", { bundleId: "dev.kil.xenon" })] };
      case "/v1/betaGroups": return { data: [row("g", { name: "Public", isInternalGroup: false,
        publicLinkEnabled: true, publicLink: "https://testflight.apple.com/join/JKPsp9T6" })] };
      case "/v1/betaGroups/g/relationships/builds": return { data: state.group ? [{ id: "one" }] : [] };
      case "/v1/builds":
        assert.equal(searchParams.get("filter[app]"), "42");
        assert.equal(searchParams.get("filter[preReleaseVersion.platform]"), "IOS");
        assert.equal(searchParams.get("filter[preReleaseVersion.version]"), "1.5.0");
        return { data: [row("one", { version: "1", processingState: "VALID", expired: state.expired }),
          row("two", { version: "2", processingState: "VALID", expired: false })] };
      case "/v1/builds/one/buildBetaDetail": return { data: row("d", { externalBuildState: state.beta }) };
      case "/v1/apps/42/appStoreVersions": return { data: state.store ? [row("s", {
        platform: "IOS", versionString: "1.5.0", appVersionState: "READY_FOR_DISTRIBUTION",
      })] : [] };
      case "/v1/appStoreVersions/s/build": return { data: row("one", { version: "1" }) };
      default: throw new Error(path);
    }
  };
  const lookup = async () => ({ results: [{ trackId: 42, bundleId: "dev.kil.xenon", version: "1.5.0",
    currentVersionReleaseDate: "2026-01-10T00:00:00Z" }] });
  return { api, lookup, state };
}

test("only verified distribution selects a build and delayed or repeated events preserve store history", async () => {
  const { api, lookup, state } = appleFixture();
  const release = { id: 7, tag_name: first.tag, ...publication([first, second]) };
  const writes = [];
  const github = async (method, path, data) => {
    assert.equal(method, "PATCH");
    assert.equal(path, "/releases/7");
    writes.push(data);
    return { status: 200, data };
  };
  const run = options => reconcile({ api, lookup, github, releases: [release], ...options });
  await run();
  assert.equal(writes.length, 0);
  state.beta = "IN_BETA_TESTING";
  state.group = false;
  await run();
  assert.equal(writes.length, 0);
  state.group = true;
  await run({ dryRun: true });
  assert.equal(writes.length, 0);
  await run();
  assert.equal(release.prerelease, true);
  assert.ok(release.body.startsWith(first.delta));
  assert.equal(await storeBase([release], api, lookup), null);
  state.store = true;
  await assert.rejects(storeBase([release], api, lookup), /Reconcile/u);
  await assert.rejects(run({ lookup: async () => ({ results: [] }) }), /Waiting for storefront/u);
  assert.equal(writes.length, 1);
  await run();
  assert.equal(release.prerelease, false);
  assert.equal(await storeBase([release], api, lookup), first.sha);
  assert.ok(release.body.startsWith(first.notes));
  assert.ok(release.body.endsWith("<!-- testflight-build:2 " + second.sha + " -->"));
  state.store = false;
  state.expired = true;
  await run();
  assert.equal(history(release)[0].storeAt, "2026-01-10T00:00:00Z");
  assert.equal(release.prerelease, false);
  assert.ok(release.body.startsWith(first.notes));
  assert.deepEqual((await run()).changes, []);
  assert.equal(writes.length, 3);
});

test("a missed deployment retries once and verifies the served release before declaring success", async t => {
  const dir = scratch(t);
  const releases = [{ tag_name: first.tag, ...publication([first]) }];
  build(dir, { releases });
  const manifest = JSON.parse(readFileSync(join(dir, "changelog/index.json")));
  let live = { latest: null, releases: [] };
  let deployments = 0;
  const run = () => deployIfChanged(releases, async () => live, async () => { deployments++; }, async () => { live = manifest; });
  assert.equal(await run(), true);
  assert.equal(await run(), false);
  assert.equal(deployments, 1);
});

test("a normal tag starts as a prerelease and rebuilding advances only its TestFlight cursor", async () => {
  let release;
  const writes = [];
  const github = async (method, path, body) => {
    if (method === "GET") {
      if (path === "/git/ref/tags/v1.5.0") return { status: 200, data: { object: { type: "commit", sha: first.sha } } };
      if (path === "/compare/" + first.sha + "..." + second.sha) return { status: 200, data: { status: "ahead" } };
      assert.equal(path, "/releases/tags/v1.5.0");
      return { status: release ? 200 : 404, data: release };
    }
    writes.push([method, path]);
    release = { id: 8, ...release, ...body };
    return { status: method === "POST" ? 201 : 200, data: release };
  };
  await publish(github, first);
  assert.equal(release.prerelease, true);
  assert.equal(release.tag_name, first.tag);
  Object.assign(release, publication([{ ...first, publicAt: "2026-01-01T00:00:00Z", active: true }]));
  await publish(github, second, first.sha);
  await publish(github, second, first.sha);
  assert.deepEqual(writes, [["POST", "/releases"], ["PATCH", "/releases/8"]]);
  assert.ok(release.body.startsWith(first.delta));
  assert.deepEqual(history(release).map(b => b.sha), [first.sha, second.sha]);
});

test("backfill previews verified legacy uploads, flags ambiguous ones and applies only once", async t => {
  const dir = scratch(t);
  const cwd = process.cwd();
  t.after(() => process.chdir(cwd));
  process.chdir(dir);
  const git = (...args) => execFileSync("git", args, { encoding: "utf8" }).trim();
  git("init", "-q");
  git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.com", "-c", "commit.gpgSign=false",
    "commit", "--allow-empty", "-qm", "Release");
  const sha = git("rev-parse", "HEAD");
  const release = { tag_name: first.tag, id: 9, body: first.delta, prerelease: false };
  const { api, state, lookup } = appleFixture();
  const writes = [];
  const github = async (method, path, body) => {
    if (path === "/git/ref/tags/v1.5.0") return { status: 200, data: { object: { type: "commit", sha } } };
    if (method === "GET") return { status: 200, data: release };
    writes.push(body);
    return { status: 200, data: body };
  };
  const run = dryRun => reconcile({ releases: [release], api, lookup, github, dryRun, evidence: [] });
  state.file = sha + "-internal.ipa";
  assert.equal((await run(false)).uncertain.length, 1);
  state.file = sha + ".ipa";
  const plan = await run(true);
  assert.equal(plan.changes[0].builds[0].sha, sha);
  assert.equal(writes.length, 0);
  await run(false);
  assert.equal(release.prerelease, true);
  assert.ok(release.body.startsWith(first.delta));
  await run(false);
  assert.equal(writes.length, 1);
});
