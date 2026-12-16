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

**Before any native UI work**, open and apply [XenonApp/AGENTS.md](XenonApp/AGENTS.md). This includes
app-facing features in `Core/`, `Config/` and `UITests/` as well as `XenonApp/`. Review the feature against the
same rules before handoff, even if the request never mentioned styling or motion.

**Local rules.**

- Follow the [haptics rules](XenonApp/AGENTS.md#haptics) for every new or changed interaction.
- Animate changes to Xenon’s controls and pages by default. Use the shared `browserAnimation` and control styles,
  follow the finger during drags, and tie haptics to the action they acknowledge. Respect Reduce Motion.
  Keep startup, typing, web content and privacy changes immediate.
- `project.yml` is the source of the Xcode project. After changing it, run `pnpm xcodegen generate` (the pinned
  XcodeGen) and commit the regenerated `Xenon.xcodeproj` in the same change.
- App icons are Icon Composer `.icon` bundles in `XenonApp/Resources/` listed by category in
  `XenonApp/Resources/AppIcons.json` (Settings reads that manifest directly, so adding an icon or category needs no
  Swift edits). Scaffold a new alternate icon with
  `pnpm app-icons --new <IconId> --title "<Title>" [--subtitle "<Subtitle>"] --category <id> [--category-title "<Title>"]`,
  by default keep the shared sculpted Liquid Glass X (`AppIcon.icon/Assets/Symbol.svg`) over a full-bleed `fill-specializations`
  (Default + Dark) and a non-blank atmospheric `Field.svg` (no Safari-style compass dials or wireframe dev grids), then
  run `pnpm app-icons` to validate, regenerate Light/Dark Settings previews via `ictool`, and update `Xenon.xcodeproj`.
  Preview Default, Dark, Clear, and Tinted renders with `ictool` before committing icon changes, and get approval before
  changing the primary `AppIcon.icon`. Preserve approved alternate silhouettes, including Xe.
- A change to the shipped app (`XenonApp/`, `Core/Sources/`, `Config/`, `project.yml`) adds its release note,
  `changelog.d/XEN-<number>.json`, written as
  [Release notes](https://github.com/MaudeCode/.github/blob/main/RELEASES.md#release-notes) says: one line per change
  in the words of someone using the browser, or a `skip` reason when nobody using it can see the change. CI refuses
  the pull request without one, and the release prints the notes in TestFlight and the GitHub release.
- xenonbrowser.com takes its brand tokens, the Unbounded font and the X, stars and warp artwork from
  [`@xenonbrowser/design`](https://github.com/xenonbrowser/design), pinned to a release's full commit in
  `site/package.json`. Change shared styles or artwork there, then update the pin with `pnpm design-update` (see
  [Design updates](site/README.md#design-updates)); keep only site-specific composition in `site/src/`. Use the
  package's `--xn-*` tokens instead of brand hex values, and never copy its font or artwork into `site/src/`:
  `site/build.test.mjs` runs the package's shared audit on the built site and offline changelog. See
  [site/README.md](site/README.md#shared-design).
- The browser engine is WebKit. Read [ENGINE.md](ENGINE.md) before proposing another engine.
- Never add the default-browser entitlement to a signing profile Apple has not approved; see the README's
  default-browser section.
- There is no `docs/testing.md`. The test commands live in the README's [Build](README.md#build) section, and `Docs/`
  holds design evidence only.
- CI routes each change to its suites through `.github/ci-suites.json`; `CI Gate` is the required check. Every
  tracked path needs a rule there: `scripts/ci-routing.test.cjs` fails CI for a path no rule names, so a change that
  adds a file a rule does not cover adds or extends a rule in the same change. Hosted CI boots no simulator, so UI tests run locally.
- CI holds the `ios` suite on draft pull requests, so open app PRs as drafts and mark them ready (`gh pr ready`) after
  the review round.

**Validation.** Read the [native test workflow](README.md#native-test-workflow) before adding or changing tests.
Use the `Xenon` scheme. Preview `pnpm test:affected --dry-run` or use `pnpm test:focus` while editing.
Run `pnpm test:full` for app PRs unless the [copy-only exception](README.md#copy-only-app-revisions) applies.
For that exception, run focused UI tests and verify screenshots of the revised text.
Inspect existing results with `pnpm test:health <bundle.xcresult>`.
Rerun only failures with `pnpm test:failed <bundle.xcresult>` and report the original result separately.

- `xcrun swift test` runs `XenonCoreTests` (`Core/Tests/XenonCoreTests`) for `Core/`.
- `xcodebuild ... test` on an iPad simulator runs `XenonTests` and `XenonUITests` (`UITests/`) for app changes.
- `pnpm app-icons --check` verifies `AppIcons.json`, `.icon` bundles, and Settings preview imagesets match.
- `node --test scripts/ci-routing.test.cjs` runs the routing test for CI changes.
- `node --test site/build.test.mjs` builds and tests the website for `site/` changes.

**Responsiveness is a release requirement on iPhone and iPad.** Tabs, Close, the address field, Return and Report a
Problem must work with storage or WebKit held. Never join a worker from the main actor, wait for a snapshot to
present controls, rely on a page timer for first paint, or run Keychain, image preparation, file access, library
decoding or ranking in a view update. Keep defaults notifications on main and preserve private isolation across
late replies. Use the [responsiveness budgets and release checklist](README.md#responsiveness) on every app PR.
Run `node scripts/check-responsiveness.mjs`, `xcrun swift test` and the documented Xenon simulator tests. A change to
these owners must extend the applicable deterministic checks. A timing sample alone cannot prove independence.
