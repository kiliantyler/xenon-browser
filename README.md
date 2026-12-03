# Xenon Browser

Xenon Browser is a SwiftUI and WebKit browser for iPhone and iPad. Its iOS bundle identifier is `dev.kil.xenon`.

## What works

- Scrollable horizontal tabs on wide windows and a full-screen overview with in-memory page previews for switching, closing, or splitting tabs
- A bottom address bar on the Duo cover in either orientation and a top toolbar with horizontal tabs on the open display
- An editable address bar that shrinks in place while reading, light and dark appearances, saved shortcuts, and native settings
- Multiple persistent tabs and non-persistent private tabs
- Two live pages on an unfolded Duo or wide iPad, with panes arranged around an active fold
- Address/search field with HTTPS-first navigation and common local `!bangs`
- WebKit content-rule blocker for ads, trackers, cookie banners, and tracking cookies
- Per-site Shields override, standard/aggressive modes, script blocking, and fingerprint hardening
- Bookmarks, local history, search-engine choice, share sheet, and find/reload/back/forward basics
- No analytics, accounts, first-party ads, or Google service dependency
- Privacy manifest, core tests, and routed GitHub Actions CI

## Engine choice

The worldwide build uses `WKWebView`. Apple App Review Guideline 2.5.6 requires WebKit for ordinary browser apps. Apple allows alternative engines only through special regional entitlements (currently the EU and, with different limits, Japan), and Chromium documents iOS Blink as experimental/analysis-only.

For that reason, Blink is **not** hidden behind a fake setting in this project. A real Blink edition would require a separate BrowserEngineKit host plus rendering, networking, and content extensions; Apple approval; an engine security program; and region-specific distribution. See [ENGINE.md](ENGINE.md) for the practical path.

## Build

Requirements: macOS with Xcode 27.2 (the version `.github/actions/setup-ios` pins for CI), the Node version in
`.node-version` and pnpm. The project builds in Swift 6 language mode and deploys to iOS 17.

`Xenon.xcodeproj` is generated from `project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen). Its version is
pinned in `scripts/xcodegen.cjs`, which downloads and checks that release on first use, so a Homebrew XcodeGen is not
needed:

```sh
pnpm install --frozen-lockfile
pnpm xcodegen generate
open Xenon.xcodeproj
```

Commit the regenerated project with every `project.yml` change; CI regenerates it and fails when the two differ.

Choose the `Xenon` scheme and an iPhone or iPad simulator. Set your development team before installing on a physical device.

If command-line tools are selected instead of Xcode:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project Xenon.xcodeproj -scheme Xenon \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Run the platform-independent tests with:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test
```

The checked-in `XenonUITests` target checks the web viewport, scrolling address bar, tab overview, settings route, and Shields panel on an iPad simulator. Run it together with `XenonTests` through the `Xenon` scheme, naming any installed iPad simulator:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project Xenon.xcodeproj -scheme Xenon \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' CODE_SIGNING_ALLOWED=NO test
```

Turn on the pre-push hook once per clone, after `pnpm install --frozen-lockfile`:

```sh
git config core.hooksPath .githooks
```

The hook runs the fast checks of the suites a push reaches. Never push with `--no-verify`; fix what it reports and push again.

CI (`.github/workflows/ci.yml`) runs on every pull request, every push to `main` and on manual dispatch. It routes each change through `.github/ci-suites.json`, following the shared [CI contract](https://github.com/MaudeCode/.github/blob/main/CI.md): documentation runs nothing, app changes run the `ios` suite (Swift package tests on macOS and a simulator build that boots no simulator), routing changes run the `tooling` suite, and workflow, toolchain and unknown paths run every suite. A manual run runs every suite. `CI Gate` reports whether the selected suites passed and is the check `main` requires. UI tests stay local, as the command above shows.

## Tool updates

`pnpm tool-updates` compares the XcodeGen pin and every commit-pinned action and `@maudecode/ci` with upstream, and
exits 1 when one is behind. It reads the GitHub API, so set `GITHUB_TOKEN` (for example `GITHUB_TOKEN=$(gh auth token)`)
to avoid the anonymous rate limit. To update XcodeGen, set `version` and `sha256` in `scripts/xcodegen.cjs` (the SHA-256
of the release's `xcodegen.zip`), run `pnpm xcodegen generate` and commit the regenerated project. Xcode is pinned in
`.github/actions/setup-ios` and follows the `xcode-27` runner image; `project.yml`'s `xcodeVersion` stays at 16.0 until
Xcode's recommended project settings are reviewed and adopted.

## Release

Releases follow the shared tag-last contract ([RELEASES.md](https://github.com/MaudeCode/.github/blob/main/RELEASES.md)
and [IOS.md](https://github.com/MaudeCode/.github/blob/main/IOS.md)). Dispatch `.github/workflows/release.yml` on
`main` with a version and, optionally, the full SHA of a commit on `main` since the last release:

```sh
gh workflow run release.yml --repo kiliantyler/xenon-browser --ref main -f tag=v0.1.0
```

The workflow reuses the `ios` suite when CI already passed it on that commit and runs it otherwise. It then archives
`dev.kil.xenon` at that commit with the release's version and the next App Store Connect build number, uploads it to
TestFlight from the `testflight` environment and waits for Apple to process it. Only then does it create the `vX.Y.Z`
tag and the GitHub release. A failed release leaves no tag. Release the same version again after fixing the cause;
re-running or re-dispatching the same version from the same commit reuses the upload instead of sending a second
build. While a release runs, the `release-freeze` status holds pull requests that change a workflow file; the last job
lifts it however the release ended.

`Config/Info.plist` declares `ITSAppUsesNonExemptEncryption` as `false`: the app's only encryption is the HTTPS that
WebKit and the system provide. Review that value before adding any other cryptography.

## Default-browser entitlement

Apple separately approves the `com.apple.developer.web-browser` entitlement. After Apple grants it for your App ID, copy the keys from `Config/DefaultBrowser.entitlements.example` into a real entitlements file, add it to the target's code-signing settings, and register the required HTTP/HTTPS URL schemes. Do not add the entitlement to an unapproved signing profile.

## Privacy model

Block rules are compiled on-device by `WKContentRuleListStore`. Private tabs use `WKWebsiteDataStore.nonPersistent()`. Settings and the small built-in filter set live on-device. Browsing history is never written for private tabs.

This is a useful privacy baseline, not a claim of feature parity with Brave's native engine-level Shields or the upstream Helium desktop blocker. A production blocker should add signed, regularly updated public filter lists and regression tests.

## License and upstream

Xenon Browser is a GPL-3.0-only fork of [the unofficial Helium iOS port](https://github.com/exlon360/helium-ios). See [the notices](NOTICE.md) for attribution.
