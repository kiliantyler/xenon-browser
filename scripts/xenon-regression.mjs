// Run on a single Mac, only in its dedicated detached checkout. launchd serializes
// invocations. A tick resumes verified groups, never an interactive working tree.
import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";

const context = "Xenon / native regression";
const output = (tool, ...args) => execFileSync(tool, args, { encoding: "utf8", timeout: 60000 }).trim();
const git = (...args) => output("git", ...args);
const api = (path, ...args) => JSON.parse(output("gh", "api", "repos/xenonbrowser/browser/" + path, ...args));
const shaPattern = /^[a-f0-9]{40}$/;
const progress = "../regression.json";

export function idle(pool) {
  const sim = pool.simlock;
  return pool.config.enabled && pool.config.simlock && pool.pressure === 1 &&
    !pool.jobs.some(job => job.state !== "remote") && !pool.external.some(job => job.counted) &&
    sim?.leases === 0 && sim.running === 0 && sim.queueDepth === 0 && !sim.reserved;
}

export function target(latest, jobs) {
  for (const job of jobs) {
    if (job.status !== "in_progress") continue;
    const sha = /^Native regression ([a-f0-9]{40})$/.exec(job.name)?.[1];
    if (sha) return { sha, release: true };
  }
  return { sha: latest, release: false };
}

function next() {
  const runs = api("actions/workflows/release.yml/runs?branch=main&event=workflow_dispatch&status=in_progress").workflow_runs;
  const jobs = runs.flatMap(run => api("actions/runs/" + run.id + "/jobs").jobs);
  const latest = git("log", "-1", "--first-parent", "--format=%H", "origin/main", "--",
    "Core", "Config", "UITests", "XenonApp", "Xenon.xcodeproj", "project.yml", "Package.swift",
    "Package.resolved", "pnpm-lock.yaml", "scripts/xenon-tests.mjs", "scripts/xenon-regression.mjs");
  return target(latest, jobs);
}

// Every concrete UI class gets one lease. If the file convention changes, run the
// entire target instead of dropping an unrecognized class from release coverage.
export function groups(files) {
  const classes = [];
  for (const [file, source] of files) {
    const name = file.replace(/\.swift$/, "");
    const declarations = [...source.matchAll(/\bclass\s+(\w+)\s*:/g)];
    if (name === "BrowserUITests" && declarations.length === 1 && !/func test/.test(source)) continue;
    if (declarations.length !== 1 || declarations[0][1] !== name || !name.endsWith("UITests")) return [["ui"]];
    classes.push(["focus", "XenonUITests/" + name]);
  }
  return classes.length ? classes : [["ui"]];
}

function save(state) {
  writeFileSync(progress + ".tmp", JSON.stringify(state));
  renameSync(progress + ".tmp", progress);
}

function report({ sha, state, description }) {
  api("statuses/" + sha, "-f", "context=" + context, "-f", "state=" + state, "-f", "description=" + description);
}

function clean(sha) {
  if (git("rev-parse", "HEAD") !== sha || git("status", "--porcelain")) {
    throw new Error("Regression checkout changed");
  }
}

function failure(group) {
  const root = ".build/xenon-results";
  if (!existsSync(root) || group[0] === "fast") return "Failed " + group.join(" ");
  for (const dir of readdirSync(root)) {
    const path = join(root, dir, "results.json");
    if (!existsSync(path)) continue;
    const failed = JSON.parse(readFileSync(path)).tests.filter(test => test.result === "Failed");
    if (failed.length) return (failed.length + " failed including " + failed[0].id).slice(0, 135);
  }
  return "Build, simulator or missing coverage in " + group.join(" ");
}

function tick() {
  if (!existsSync("../.xenon-regression-worker") || git("status", "--porcelain") ||
      git("branch", "--show-current") || git("remote", "get-url", "origin") !== "https://github.com/xenonbrowser/browser.git") {
    throw new Error("Expected the dedicated clean detached Xenon regression clone");
  }
  const { sha, release } = next();
  if (!shaPattern.test(sha)) throw new Error("Invalid regression revision");
  git("merge-base", "--is-ancestor", sha, "origin/main");
  const previous = existsSync(progress) && JSON.parse(readFileSync(progress));
  if (previous?.sha === sha && previous.state !== "pending") {
    if (!previous.published) {
      report(previous);
      save({ ...previous, published: true });
    }
    return;
  }
  const pool = JSON.parse(output("test-pool", "status", "--json"));
  if (!idle(pool)) return;
  // The pool can have recovered while Simlock is still pausing new devices.
  const { capacity } = JSON.parse(output("simlock", "--local", "status", "--json"));
  if (capacity.memoryPressure?.step !== "none" || capacity.ios.atRamBudget) return;
  if (output("realpath", output("which", "xcodebuild")) !== output("realpath", output("which", "test-pool"))) {
    throw new Error("The regression worker needs the Simlock test-pool wrapper");
  }
  if (previous?.sha !== sha) {
    const existing = api("commits/" + sha + "/status").statuses.find(row => row.context === context);
    if (["success", "failure"].includes(existing?.state)) {
      save({ sha, state: existing.state, published: true });
      return;
    }
    if (previous?.state === "pending") {
      report({ ...previous, state: "error", description: "Superseded between test groups" });
    }
    git("switch", "--detach", sha);
    // Keep the last failing revision for diagnosis, even after a new main arrives.
    if (previous?.state === "failure" && existsSync(".build/xenon-results")) {
      rmSync("../failed-results", { recursive: true, force: true });
      renameSync(".build/xenon-results", "../failed-results");
    } else {
      rmSync(".build/xenon-results", { recursive: true, force: true });
    }
    const state = { sha, state: "pending", description: "Queued native regression", index: 0 };
    report(state);
    save(state);
  }
  clean(sha);
  const state = JSON.parse(readFileSync(progress));
  const files = readdirSync("UITests", { recursive: true }).filter(file => file.endsWith(".swift")).sort()
    .map(file => [file, readFileSync(join("UITests", file), "utf8")]);
  const steps = [["install", "--frozen-lockfile"], ["fast"], ["integration"], ...groups(files), ["phone"]];
  const group = steps[state.index];
  console.log(sha, release ? "release" : "main", group);
  const command = group[0] === "install" ? group : ["test:" + group[0], ...group.slice(1)];
  const result = spawnSync("pnpm", command, { stdio: "inherit", env: { ...process.env, TEST_POOL_HOST: "local" } });
  clean(sha);
  if (result.error || result.status !== 0) {
    state.state = "failure";
    state.description = failure(group);
  } else if (++state.index === steps.length) {
    state.state = "success";
    state.description = "Package, iPad and iPhone regression passed";
  }
  save(state);
  if (state.state !== "pending") {
    report(state);
    save({ ...state, published: true });
  }
}

if (import.meta.main) {
  if (resolve("..") !== import.meta.dirname) throw new Error("Run the main worker from its dedicated clone");
  tick();
}
