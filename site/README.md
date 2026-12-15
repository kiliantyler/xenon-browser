# xenonbrowser.com

The public home page, FAQ, privacy policy, support page, and custom `404.html` / `500.html` error pages for Xenon Browser. Static HTML, CSS and a small self-hosted
WebGL script (`duo3d.js`): `build.mjs` wraps each page in `src/` in `src/layout.html` and writes the result to `dist/`.

```sh
node site/build.mjs
node --test site/build.test.mjs
```

Everything in `src/` that is not a page is served as it is:

- `icon.png` is the app icon, rendered at 360 px by Icon Composer's `ictool` (`--platform iOS --rendition Default`).
  `symbol.svg` is the icon's Symbol layer as it is, and `warp.svg` is its field of streaks, redrawn wide and
  transparent to sit behind text. Replace all three when the icon changes.
- `shots/` holds light and dark captures (`*-light.webp`, `*-dark.webp`, and the looping `reading-*.mp4` and `tabs-*.mp4` clips) of the
  app on iPhone 18 Pro, iPad Air 11-inch and iPhone Duo simulators, switched automatically with `prefers-color-scheme`.
  Use the free Default theme in both appearances and the shipping toolbar order from `ToolbarButton.standard`.
  Choose readable sites, dismiss overlays and inspect every visible tab preview and the entire clip for popups.
  Capture Website Settings fully expanded. Check the sheet meets the device frame along both sides and the bottom.
  Update posters, reduced-motion fallbacks, alt text, video labels and footer attribution with each capture change.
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
`xenonbrowser/browser` (falling back to `src/releases.json` offline) and generates static changelog pages at
`/changelog`, `/changelog/<version>`, `/changelog/latest`, and `/changelog/index.json` (with `/changelog/v<version>`
redirecting to `/changelog/<version>`). `.github/workflows/release.yml` calls `secrets.VERCEL_DEPLOY_HOOK_URL` right
after creating each GitHub release so every shipped version publishes automatically.

Update the privacy policy, and its date, in the same change as any app change to what leaves the device.

## Website tips

The hearts in the website header and footer open `/contribute`. The static build includes only the choices with
distinct, public Stripe Payment Links. With none, it omits both hearts and the page. The offline app changelog
never includes the link. Tips for using Xenon give no in-app benefits.

Create one [Payment Link](https://docs.stripe.com/payment-links/create) per row. For the first, select
**Customers choose what to pay** and USD. For the others, select **Products or subscriptions**, use a recurring
USD price with quantity fixed at one, and leave trials and optional extras off.

| Vercel build environment variable | Stripe checkout |
| --- | --- |
| `XENON_STRIPE_ONCE` | Customer chooses the USD amount, once |
| `XENON_STRIPE_MONTHLY_3` | $3 every month |
| `XENON_STRIPE_MONTHLY_5` | $5 every month |
| `XENON_STRIPE_MONTHLY_10` | $10 every month |
| `XENON_STRIPE_ANNUAL_30` | $30 every year |
| `XENON_STRIPE_ANNUAL_50` | $50 every year |
| `XENON_STRIPE_ANNUAL_100` | $100 every year |

Before offering recurring tips, [activate Stripe’s customer portal](https://docs.stripe.com/customer-management/activate-no-code-customer-portal),
allow cancellation and payment method updates, and enable customer emails. Verify the portal link in a sandbox
email. Contributors use their checkout email address to sign in to the portal and manage or cancel their subscription.

Use only the original public `https://buy.stripe.com/…` URLs without query parameters. No Stripe keys are needed.
Use sandbox links for local checks. The build ignores `test_` links when `VERCEL_ENV=production`. Open each live
link with the owner and confirm the recipient, currency, amount and renewal interval without submitting payment.
The build cannot infer a price from a URL. With approval, stage the verified URLs in Vercel’s Production
environment. Leave `XENON_STRIPE_ENABLED` unset so routine changelog builds keep live links hidden.
Only after deployment approval, set `XENON_STRIPE_ENABLED=1` in Production.

For a settings-only change, including replacing a link or disabling tips, open the current production deployment
of `main` in Vercel and choose **Redeploy**. Clear **Use project's Ignore Build Step** as described in
[Vercel’s redeploy instructions](https://vercel.com/docs/project-configuration/project-settings#ignore-build-step-on-redeploy).
Otherwise the changelog check can skip the build and leave the old links online.

After every rollout, verify both hearts and every amount, interval and destination on the public site.
When disabling tips, confirm both hearts are gone and `/contribute` returns 404. To stop a link that people
already have, deactivate it in Stripe as well.
