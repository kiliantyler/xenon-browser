#!/usr/bin/env node
// Runs the pinned XcodeGen, the one place its version lives. Contributors run `pnpm xcodegen generate`, CI runs it in
// .github/actions/setup-ios, and scripts/tool-updates.cjs compares the pin with upstream's latest release.
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");
const { existsSync, mkdirSync, readFileSync, writeFileSync, rmSync } = require("node:fs");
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
    const binary = install();
    const root = join(__dirname, "..");
    execFileSync("scripts/third-party.sh", ["--build"], { stdio: "inherit", cwd: root });
    // Xcode's script sandbox grants individual files. Derive those paths from the copy manifest.
    const inputs = new Set(["scripts/third-party.sh", "scripts/third-party.json", "package.json"]);
    const { packages, filters } = require("./third-party.json");
    const bundle = "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)";
    const outputs = ["$(SRCROOT)/.build/FilterLists", `${bundle}/FilterLists/catalog.json`];
    for (const { id, defaultOn } of filters) {
      if (defaultOn) outputs.push(`$(SRCROOT)/.build/FilterLists/${id}.txt`, `${bundle}/FilterLists/${id}.txt`);
    }
    for (const { package: name, files, destination } of packages) {
      inputs.add(`node_modules/${name}/package.json`);
      for (const file of files) {
        inputs.add(`node_modules/${name}/${file}`);
        outputs.push(`${bundle}/${join(destination, file.split("/").pop())}`);
      }
    }
    writeFileSync(join(root, "node_modules/.cache/third-party.json"), JSON.stringify({
      targets: { Xenon: { preBuildScripts: [{
        name: "Bundle third-party resources",
        script: 'scripts/third-party.sh --copy "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"',
        basedOnDependencyAnalysis: false,
        inputFiles: [...inputs].map(path => `$(SRCROOT)/${path}`),
        outputFiles: outputs,
      }] } },
    }));
    execFileSync(binary, process.argv.slice(2), { stdio: "inherit", cwd: root });
  } catch (error) {
    if (error.status == null) console.error(error.message);
    process.exit(error.status ?? 1);
  }
}
