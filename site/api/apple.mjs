import { createHmac, timingSafeEqual } from "node:crypto";
import { REPO } from "../repository.mjs";

// App Store Connect signs the original bytes. No delivery fields are forwarded
// to the workflow or used to select a branch, build, version or distribution.
const events = new Map([
  ["buildBetaDetailExternalBuildStateUpdated", "buildBetaDetails"],
  ["appStoreVersionAppVersionStateUpdated", "appStoreVersions"],
]);

export default {
  async fetch(request) {
    if (request.method !== "POST") return new Response(null, { status: 405 });
    const secret = process.env.APPLE_WEBHOOK_SECRET;
    const signature = request.headers.get("x-apple-signature")?.match(/^hmacsha256=([a-f0-9]{64})$/u);
    if (!secret || !signature) return new Response(null, { status: 401 });
    const bytes = Buffer.from(await request.arrayBuffer());
    const digest = createHmac("sha256", secret).update(bytes).digest();
    if (!timingSafeEqual(digest, Buffer.from(signature[1], "hex"))) return new Response(null, { status: 401 });
    let data;
    try {
      data = JSON.parse(bytes).data;
    } catch {
      return new Response(null, { status: 400 });
    }
    const instance = data?.relationships?.instance?.data;
    if (!instance?.id || !events.has(data?.type) || events.get(data.type) !== instance.type) {
      return new Response(null, { status: 204 });
    }
    const token = process.env.CHANGELOG_DISPATCH_TOKEN;
    if (!token) return new Response(null, { status: 503 });
    const response = await fetch(`https://api.github.com/repos/${REPO}/actions/workflows/distribution.yml/dispatches`, {
      method: "POST",
      headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" },
      body: JSON.stringify({ ref: "main", inputs: { dry_run: false } }),
    });
    return new Response(null, { status: response.ok ? 202 : 502 });
  },
};
