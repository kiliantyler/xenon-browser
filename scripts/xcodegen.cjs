#!/usr/bin/env node
// Runs the pinned XcodeGen, the one place its version lives. Contributors run `pnpm xcodegen generate`, CI runs it in
// .github/actions/setup-ios, and scripts/tool-updates.cjs compares the pin with upstream's latest release.
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");
const { existsSync, mkdirSync, readFileSync, rmSync } = require("node:fs");
const { join } = require("node:path");

const version = "2.49.0";
const sha256 = "ae5598b33a19ad1e23e775d6648f97375c3529c970905f489358a21055b65e53"; // xcodegen.zip
const repo = "yonaskolb/XcodeGen";
module.exports = { version, repo };

function install() {
  const dir = join(__dirname, "..", "node_modules", ".cache", "xcodegen", version);
  const binary = join(dir, "xcodegen", "bin", "xcodegen");
  if (existsSync(binary)) return binary;
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const zip = join(dir, "xcodegen.zip");
  try {
    execFileSync("curl", ["-fsSL", `https://github.com/${repo}/releases/download/${version}/xcodegen.zip`, "-o", zip], { stdio: "inherit" });
    const actual = createHash("sha256").update(readFileSync(zip)).digest("hex");
    if (actual !== sha256) throw new Error(`xcodegen.zip ${version} has SHA-256 ${actual}, expected ${sha256}`);
    execFileSync("unzip", ["-q", zip, "-d", dir], { stdio: "inherit" });
  } catch (error) {
    rmSync(dir, { recursive: true, force: true }); // a partial download or extraction never counts as installed
    throw error;
  }
  return binary;
}

if (require.main === module) {
  try {
    execFileSync(install(), process.argv.slice(2), { stdio: "inherit", cwd: join(__dirname, "..") });
  } catch (error) {
    if (error.status == null) console.error(error.message);
    process.exit(error.status ?? 1);
  }
}
