# xenonbrowser.com

The public home page, privacy policy and support page for Xenon Browser. Static HTML, CSS and a small self-hosted
WebGL script (`duo3d.js`): `build.mjs` wraps each page in `src/` in `src/layout.html` and writes the result to `dist/`.

```sh
node site/build.mjs
node --test site/build.test.mjs
```

Everything in `src/` that is not a page is served as it is:

- `icon.png` is the app icon, rendered at 360 px by Icon Composer's `ictool` (`--platform iOS --rendition Default`).
  `symbol.svg` is the icon's Symbol layer as it is, and `warp.svg` is its field of streaks, redrawn wide and
  transparent to sit behind text. Replace all three when the icon changes.
- `shots/` holds light and dark captures (`*-light.webp`, `*-dark.webp`, and the looping `reading-*.mp4` clips) of the
  app on iPhone 18 Pro, iPad Pro 11-inch, and iPhone Duo simulators, switched automatically with `prefers-color-scheme`.
  Retake them when the app's look changes, and keep the footer attribution in step with what the captures show.
- `og-image.png` is the 1200×630 Open Graph preview card for link shares.
- `fonts/Unbounded.woff2` is the heading face, Unbounded under the SIL Open Font License (`fonts/Unbounded-LICENSE.txt`),
  cut down to the Latin characters the pages use.

`vercel.json` deploys `site/` as its own Vercel project, with `site` as the project's root directory: it runs the
build, serves `dist/` with clean URLs and adds the security headers, including a content security policy that allows
only this site's own scripts, styles, images, media and fonts. It skips a build
(`node build.mjs --ignore`) when a push does not change `site/` and the changelog it serves already lists every
release, so that the release workflow's deploy hook, which builds whatever commit leads `main`, still publishes a
new release's notes.

On Vercel (`VERCEL=1`) or with `FETCH_RELEASES=1`, `build.mjs` fetches published GitHub Releases for
`kiliantyler/xenon-browser` (falling back to `src/releases.json` offline) and generates static changelog pages at
`/changelog`, `/changelog/<version>`, `/changelog/latest`, and `/changelog/index.json` (with `/changelog/v<version>`
redirecting to `/changelog/<version>`). `.github/workflows/release.yml` calls `secrets.VERCEL_DEPLOY_HOOK_URL` right
after creating each GitHub release so every shipped version publishes automatically.

Update the privacy policy, and its date, in the same change as any app change to what leaves the device.
