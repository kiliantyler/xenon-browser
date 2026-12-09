# xenonbrowser.com

The public home page, privacy policy and support page for Xenon Browser. Plain HTML and CSS with no scripts:
`build.mjs` wraps each page in `src/` in `src/layout.html` and writes the result to `dist/`.

```sh
node site/build.mjs
node --test site/build.test.mjs
```

Everything in `src/` that is not a page is served as it is:

- `icon.png` is the app icon, rendered at 360 px by Icon Composer's `ictool` (`--platform iOS --rendition Default`).
  `symbol.svg` is the icon's Symbol layer as it is, and `warp.svg` is its field of streaks, redrawn wide and
  transparent to sit behind text. Replace all three when the icon changes.
- `shots/` holds captures of the app on iPhone 18 Pro, iPad Pro 11-inch and iPhone Duo simulators, as WebP, each
  named for its device. The home page shows all three, as the app targets iPhone, iPad, and Duo. Retake
  them when the app's look changes. They show Wikipedia articles, which the footer credits; keep the credit in step
  with what the captures show.
- `fonts/Unbounded.woff2` is the heading face, Unbounded under the SIL Open Font License (`fonts/Unbounded-LICENSE.txt`),
  cut down to the Latin characters the pages use.

`vercel.json` deploys `site/` as its own Vercel project, with `site` as the project's root directory: it runs the
build, serves `dist/` with clean URLs and adds the security headers, including a content security policy that allows
only this site's own styles, images and fonts. It skips a build when a push does not change `site/`.

Update the privacy policy, and its date, in the same change as any app change to what leaves the device.
