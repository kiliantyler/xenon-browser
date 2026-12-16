// Keep the shared TestFlight marker last. Its SHA is the rebuild cursor, which
// may be newer than the build people can actually install.
import { deflateRawSync, inflateRawSync } from "node:zlib";

export function history(release) {
  const body = release.body ?? "";
  const marker = body.match(/<!-- xenon-builds:v1 ([A-Za-z0-9+/=]+) -->/u);
  if (!marker) {
    if (body.includes("<!-- xenon-builds:")) throw new Error("Unknown build history format");
    return [];
  }
  const builds = JSON.parse(inflateRawSync(Buffer.from(marker[1], "base64"), { maxOutputLength: 4194304 }));
  if (!builds.length || new Set(builds.map(b => b.number)).size !== builds.length ||
      builds.some(b => !/^\d+(?:\.\d+)*$/u.test(b.number) || !/^[0-9a-f]{40}$/u.test(b.sha) || !b.notes?.trim())) {
    throw new Error("Invalid build history for " + release.tag_name);
  }
  return builds;
}

export function distribution(builds) {
  const store = builds.find(b => b.storeAt);
  const beta = builds.findLast(b => b.publicAt && b.active) ?? builds.findLast(b => b.publicAt);
  const selected = store ?? beta ?? builds.at(-1);
  return {
    status: store ? "store" : beta?.active ? "testflight" : beta ? "historical" : "pre",
    publicBeta: Boolean(beta),
    storeAt: store?.storeAt ?? null,
    number: selected?.number ?? null,
    body: store?.notes ?? selected?.delta ?? selected?.notes,
  };
}

export function publication(builds) {
  const selected = distribution(builds);
  const encoded = deflateRawSync(JSON.stringify(builds)).toString("base64");
  const last = builds.at(-1);
  const body = [
    selected.body.trimEnd(),
    `<!-- xenon-builds:v1 ${encoded} -->`,
    `<!-- testflight-build:${last.number} ${last.sha} -->`,
  ].join("\n\n");
  if (body.length > 125000) throw new Error("Release history exceeds GitHub body limit");
  return { body, prerelease: !selected.storeAt };
}
