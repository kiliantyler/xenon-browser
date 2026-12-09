# Agent instructions

Before editing anything, open and apply the
[agent instructions and working agreement](https://github.com/MaudeCode/.github/blob/main/REPOSITORIES.md#agent-instructions).
This file adds only what is local to this repository. A change to a shared rule goes to that page, not here.

**Tracker.** Kanvil project `XEN`. Scopes:

- `app`: the iOS and iPadOS app: `XenonApp/`, `Core/`, `UITests/`, `Config/`, `project.yml`, `Package.swift`
  and `Xenon.xcodeproj/`
- `site`: the xenonbrowser.com website in `site/`
- `tooling`: CI (`.github/`, `.githooks/`, `scripts/`, `package.json`), release and agent documentation, including this
  file

**Local rules.**

- `project.yml` is the source of the Xcode project. After changing it, run `pnpm xcodegen generate` (the pinned
  XcodeGen) and commit the regenerated `Xenon.xcodeproj` in the same change.
- App icons are Icon Composer `.icon` bundles in `XenonApp/Resources/` listed by category in
  `XenonApp/Resources/AppIcons.json` (Settings reads that manifest directly, so adding an icon or category needs no
  Swift edits). Scaffold a new alternate icon with
  `pnpm app-icons --new <IconId> --title "<Title>" [--subtitle "<Subtitle>"] --category <id> [--category-title "<Title>"]`,
  keep the shared sculpted Liquid Glass X (`AppIcon.icon/Assets/Symbol.svg`) over a full-bleed `fill-specializations`
  (Default + Dark) and a non-blank atmospheric `Field.svg` (no Safari-style compass dials or wireframe dev grids), then
  run `pnpm app-icons` to validate, regenerate Light/Dark Settings previews via `ictool`, and update `Xenon.xcodeproj`.
  Preview Default, Dark, Clear, and Tinted renders with `ictool` before committing icon changes, and get approval before
  changing the primary `AppIcon.icon`.
- The browser engine is WebKit. Read [ENGINE.md](ENGINE.md) before proposing another engine.
- Never add the default-browser entitlement to a signing profile Apple has not approved; see the README's
  default-browser section.
- There is no `docs/testing.md`. The test commands live in the README's [Build](README.md#build) section, and `Docs/`
  holds design evidence only.
- CI routes each change to its suites through `.github/ci-suites.json`; `CI Gate` is the required check. A new
  top-level path runs every suite until a rule in that file names it, and `scripts/ci-routing.test.cjs` covers the
  routing. Hosted CI boots no simulator, so UI tests run locally.

**Validation.** Commands are in the README's [Build](README.md#build) section; use the `Xenon` scheme.

- `xcrun swift test` runs `XenonCoreTests` (`Core/Tests/XenonCoreTests`) for `Core/`.
- `xcodebuild ... test` on an iPad simulator runs `XenonTests` and `XenonUITests` (`UITests/`) for app changes.
- `pnpm app-icons --check` verifies `AppIcons.json`, `.icon` bundles, and Settings preview imagesets match.
- `node --test scripts/ci-routing.test.cjs` runs the routing test for CI changes.
- `node --test site/build.test.mjs` builds and tests the website for `site/` changes.
