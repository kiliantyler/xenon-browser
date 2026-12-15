import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

export const REPO = "xenonbrowser/browser";

// Read each fragment as added, even if later releases edit or remove the file.
// Only first-parent merge subjects ending in a PR number establish ownership.
export function releaseSources(online) {
  let cwd = fileURLToPath(new URL(".", import.meta.url));
  let scratch;
  const git = (args, input) => execFileSync("git", args, {
    cwd, input, encoding: "utf8", stdio: ["pipe", "pipe", "pipe"], timeout: 30000, maxBuffer: 16 * 1024 * 1024,
  });
  try {
    let head = "HEAD";
    if (git(["rev-parse", "--is-shallow-repository"]).trim() === "true") {
      if (!online) return [];
      // The site and archive jobs may have just one commit. Fetch commit/tree
      // metadata and then the required blobs in one batch, outside the checkout.
      head = git(["rev-parse", "HEAD"]).trim();
      scratch = mkdtempSync(join(tmpdir(), "xenon-notes-"));
      cwd = scratch;
      git(["init", "--bare", "--quiet"]);
      git(["remote", "add", "origin", `https://github.com/${REPO}.git`]);
      git(["fetch", "--quiet", "--no-tags", "--filter=blob:none", "origin", head]);
    }

    const log = git(["log", "--first-parent", "--no-renames", "--diff-filter=A", "--no-abbrev",
      "--raw", "--format=@%s", head, "--", ":(top)changelog.d/*.json"]);
    const owners = new Map();
    let pr;
    for (const line of log.split("\n")) {
      if (line.startsWith("@")) pr = Number(line.match(/\(#(\d+)\)$/u)?.[1]);
      const blob = line.match(/^:000000 100644 [0-9a-f]+ ([0-9a-f]+) A\t/u)?.[1];
      if (blob && pr) owners.set(blob, owners.has(blob) && owners.get(blob) !== pr ? null : pr);
    }
    if (!owners.size) return [];
    const ids = [...owners.keys()].join("\n") + "\n";
    if (scratch) git(["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "--stdin", "origin"], ids);
    // JSON cannot contain an unescaped record separator.
    const records = git(["cat-file", "--batch=\x1e%(objectname)"], ids);
    return records.split("\x1e").slice(1).map(record => {
      const end = record.indexOf("\n");
      const { entries = [] } = JSON.parse(record.slice(end + 1));
      return { pr: owners.get(record.slice(0, end)), entries };
    });
  } catch {
    console.warn("[site/build] Fragment history unavailable. Keeping explicit release links only.");
    return [];
  } finally {
    if (scratch) rmSync(scratch, { recursive: true, force: true });
  }
}
