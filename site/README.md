# xenonbrowser.com

The public home page, privacy policy and support page for Xenon Browser. Plain HTML and CSS with no scripts:
`build.mjs` wraps each page in `src/` in `src/layout.html` and writes the result to `dist/`.

```sh
node site/build.mjs
node --test site/build.test.mjs
```

`src/icon.png` is the app icon (`XenonApp/Resources/AppIcon.icon`), rendered at 360 px.

`vercel.json` deploys `site/` as its own Vercel project, with `site` as the project's root directory: it runs the
build, serves `dist/` with clean URLs and adds the security headers, including a content security policy that allows
only this site's own styles and images. It skips a build when a push does not change `site/`.

Update the privacy policy, and its date, in the same change as any app change to what leaves the device.
