# Rhizome

Rhizome is an unofficial iOS client for Cursor Origin. It is not affiliated with SpaceXAI.

A native SwiftUI client for [Cursor Origin](https://cursor.com/docs/origin), Cursor's source-control
platform. It is built with [xtool](https://xtool.sh), so it builds, signs, and ships to TestFlight from
Linux. A Mac is optional.

This is the first slice. It covers:

- **Sign-in:** Cursor browser sign-in, or a personal Cursor user API key. Credentials live in the Keychain.
- **Browsing:** namespaces, then repositories, then branches.
- **Pull requests:** a state filter (open, closed, merged, or all), detail view, changed files with
  line-numbered diffs, reviews, and comments.
- **Reviewing:** approve, request changes, comment reviews, and general comments.
- **CI:** check runs for a pull request's head commit, with a pass, fail, or pending summary.
- **Code:** file browsing at any branch, with text and binary files.

## Repository layout

| Path | What it is | Builds on Linux |
| --- | --- | --- |
| `Package.swift`, `xtool.yml`, `Resources/`, `Sources/OriginApp` | The SwiftUI app shell that xtool packages | Needs the Darwin SDK |
| `Packages/OriginKit` | Generated Origin client, auth, domain model, diff parser, and `@Observable` screen models | Yes, with tests |
| `Packages/Release` | `origin-release`, which signs for the App Store and uploads to TestFlight | Yes, with tests |
| `Packages/SpecPin` | Pins each vendored API spec by SHA-256 and fails the build on drift | Yes, with tests |

Everything that doesn't need UIKit or SwiftUI lives in `OriginKit`, so the app's behavior is tested on
Linux. The views are thin.

## Origin API findings

- **Schema.** Origin publishes an OpenAPI 3.1 document at
  `https://cursor.com/docs/api/origin/openapi.yaml` (`v1alpha1`, generated from Origin's protobufs). It
  is vendored in `Packages/OriginKit/Sources/OriginAPI/openapi.yaml` and pinned by SHA-256 in
  `openapi.lock.json`. [swift-openapi-generator](https://github.com/apple/swift-openapi-generator)
  generates the client at build time, for the operations listed in `openapi-generator-config.yaml`.
- **Transport.** It's REST over JSON at `https://api.cursor.com/v1/origin/...`, with GitHub-shaped paths.
  Error bodies are `google.rpc.Status`. Timestamps are protobuf JSON, with 0 to 9 fractional digits.
- **Authentication.** Origin accepts `Authorization: Bearer <access token>`. A Cursor API key is *not* an
  Origin bearer token. User access tokens come from Cursor's auth host, `https://api2.cursor.sh`, in two
  ways:
  - **Browser sign-in.** This mirrors `origin auth login`. The app opens
    `https://cursor.com/loginDeepControl?challenge=<S256>&uuid=<uuid>&mode=login&redirectTarget=origin`,
    then polls `GET /auth/poll?uuid=…&verifier=…` (404 until done) for `{accessToken, refreshToken}`.
    Renewal is `POST /oauth/token` with `grant_type=refresh_token`.
  - **Personal user API key.** This mirrors `origin auth login --api-key`.
    `POST /auth/exchange_user_api_key` with the key as the bearer returns `{accessToken, refreshToken}`.
    Renewal exchanges the key again.

  These auth-host endpoints aren't in the OpenAPI document. Their shapes come from the Origin CLI, so
  that small client (`CursorAuthAPI.swift`) is hand-written and covered by contract tests.
- **Other credential types.** Cursor's [OAuth applications](https://cursor.com/docs/security/oauth-applications.md)
  (authorization code with PKCE) are limited to select partners. They need a client secret and HTTPS
  redirect URIs, which don't suit a public mobile client today. Origin Apps (app JWTs and installation
  tokens) are for integrations, not end users.
- **Rate limits.** Responses carry `X-RateLimit-*` headers. The app maps 429 to a "try again shortly"
  error and doesn't retry automatically.

## Develop on Linux

1. Install Swift 6.4 (`swiftly install 6.4`), plus the Swift dependencies for your distribution. On
   Ubuntu 24.04 that includes `libstdc++-14-dev` and `libncurses6`.
2. Build and test the non-UI packages:

   ```sh
   swift test --package-path Packages/SpecPin
   swift test --package-path Packages/OriginKit
   swift test --package-path Packages/Release
   ```

3. Lint at maximum strictness. Both commands must report no violations:

   ```sh
   swift format lint --strict --recursive --parallel Package.swift Sources Packages/*/Package.swift \
     Packages/*/Sources Packages/*/Tests Packages/SpecPin/Plugins
   swift package plugin --allow-writing-to-package-directory swiftlint --strict
   ```

   SwiftLint also runs a custom rule, `apple_framework_type_name_collision`. It rejects any top-level
   public type in `OriginKit` named like a SwiftUI, Foundation, or Swift standard library type, such as
   `Namespace`, `State`, `Binding`, or `Actor`. Such a name makes every bare use in the app ambiguous,
   and Linux checks can't type-check the app. Prefix the type instead, as in `OriginNamespace` and
   `OriginActor`. The list is curated, so `xtool dev build` remains the authoritative check.

   `.swift-format` enables every rule except `AllPublicDeclarationsHaveDocumentation`. `.swiftlint.yml`
   enables every opt-in rule with `strict: true`. Each disabled rule is listed with its reason: it
   contradicts another enabled rule, it duplicates swift-format's layout, or it would require
   boilerplate or narrating comments. `Tests/.swiftlint.yml` relaxes literal and length rules for test
   code.

All code compiles in the Swift 6 language mode (complete strict concurrency), with `ExistentialAny`,
`InternalImportsByDefault`, `MemberImportVisibility`, `NonisolatedNonsendingByDefault`, and warnings as
errors. Generated code is exempt from warnings-as-errors, because Apple's App Store Connect spec marks
some schemas deprecated.

### Updating a pinned API spec

The build fails if a vendored spec differs from its lock. To move to a newer upstream spec on purpose:

```sh
swift package --package-path Packages/OriginKit \
  --allow-writing-to-package-directory --allow-network-connections all:443 spec-pin update
```

Review the spec diff, rebuild, and commit the spec and its lock together. The same command works in
`Packages/Release` for Apple's App Store Connect spec. That spec downloads as a zip, and the lock names
the archive member to extract.

## Build and run on a device with xtool

One-time setup, from [xtool's Linux guide](https://xtool.sh/documentation/xtool/installation-linux):

1. Install Swift 6.4 and `usbmuxd` (`sudo apt-get install usbmuxd libimobiledevice-utils`).
2. Install xtool: download `xtool-$(uname -m).AppImage` from
   [the releases page](https://github.com/xtool-org/xtool/releases/latest), rename it to `xtool`, and put
   it on your `PATH`.
3. Download **Xcode 27.1** as `Xcode_27.1.xip` from
   [developer.apple.com/download/all](https://developer.apple.com/download/all/?q=Xcode), signed in with
   your Apple ID in a browser. The download needs that sign-in, so `curl` can't fetch it.
4. Run `xtool setup`. When it asks for a login mode, choose **0: API Key**. That's the recommended mode
   for a paid Apple Developer Program membership, and it uses the public App Store Connect API. Enter
   the key ID, issuer ID, and the path to the `.p8` file (see below). Then give it the path to
   `Xcode_27.1.xip`. It builds a Darwin Swift SDK under `~/.swiftpm/swift-sdks/darwin.artifactbundle`.
   Check the result with `swift sdk list`, which should list `darwin`. Password login also works, but it
   uses private Apple APIs. Use it only without a paid membership.

Then, from the repository root:

```sh
xtool dev            # build, sign for development, and install on a USB-connected device
xtool dev build      # build only; the app is at xtool/OriginApp.app
```

`xtool dev build` works as is. To build the app package with plain `swift build` against the Darwin SDK
on Swift 6.4, add `--build-system native`.

xtool's development installs prefix the bundle ID (`XTL-<team>.com.gkze.origin-ios`). TestFlight builds
don't.

### Signing team

xtool has no team setting in `xtool.yml`, and no `DEVELOPMENT_TEAM` build setting. For development
builds, the team is the one your `xtool auth login` credential belongs to. An App Store Connect API key
always belongs to exactly one team. For TestFlight builds, the team is `teamID` in `release.json`
(`Z9U7HS5RY9`). Run `xtool setup` with the same team's API key so both agree.

## Ship to TestFlight

xtool only creates development certificates and profiles, so App Store signing and upload are handled
by `origin-release` (`Packages/Release`). It's a typed Swift CLI that runs on Linux. It:

1. Looks up the bundle ID, the App Store Connect app record, and the Apple Distribution certificate
   matching your distribution key. It reuses or creates an App Store provisioning profile. All of this
   goes through a client generated from Apple's
   [App Store Connect OpenAPI spec](https://developer.apple.com/sample-code/app-store-connect/app-store-connect-openapi-specification.zip),
   pinned by hash.
2. Copies `xtool/OriginApp.app` into `dist/` and checks that its `CFBundleIdentifier` equals
   `bundleID` in `release.json`. It sets `CFBundleVersion` to `--build-number` and stamps the Xcode and SDK `DT*`
   keys from xtool's Darwin SDK. App Store ingestion reads those keys, and xtool doesn't write them.
3. Embeds the profile, signs with [rcodesign](https://github.com/indygreg/apple-platform-rs) using
   App Store entitlements (`beta-reports-active`, no `get-task-allow`), and zips `dist/OriginApp.ipa`.
4. Uploads the IPA through the App Store Connect build upload API, using presigned parts and an MD5
   commit, then waits until Apple reports `COMPLETE` or `FAILED`.

### Release target

The App Store Connect side is set up in George's individual team. Its non-secret identifiers are
committed in [`release.json`](release.json):

| Field | Value | What it is |
| --- | --- | --- |
| `teamID` | `Z9U7HS5RY9` | George's individual Apple Developer team |
| `bundleID` | `com.gkze.origin-ios` | Registered App ID "Rhizome" (no capabilities); must match `xtool.yml` |
| `bundleIDResourceID` | `H469XQA97H` | App Store Connect resource ID of that App ID |
| `appID` | `6840815914` | The App Store Connect app for `com.gkze.origin-ios`. Its store listing name may differ from the display name (for example "Forgeline" if "Rhizome" is reserved) |
| `apiKeyID` | `R5W34XRLN3` | App Store Connect API key "origin-release" (Team Key, App Manager) |
| `apiIssuerID` | `a8466951-4674-4727-9481-1c9fb76ffd5e` | The team's API issuer ID |

Before it signs anything, `origin-release` confirms that App Store Connect reports this exact bundle ID
resource and app for `com.gkze.origin-ios`. It refuses to continue on any mismatch, so an upload can
only attach to the app in `appID`.

The app is named **Rhizome**. The home-screen name is `CFBundleDisplayName` = "Rhizome" (and
`CFBundleName` = "Rhizome"), from `Resources/Info.plist`. The App Store listing name is set in App
Store Connect and is independent of it. "Cursor Origin" only ever names the service the app talks to.

The earlier App ID `com.gkze.origin` (`2V9MRA6VSK`) and app `6840801264` ("Origin for Cursor", removed) are
retired. `dev.gkze.origin` (`3T5BX3PCTV`) was also registered by mistake and is unused.

### Versioning

- **Marketing version** (`CFBundleShortVersionString`) is [SemVer](https://semver.org) `MAJOR.MINOR.PATCH`,
  starting at `0.0.1`. Its single source is `Resources/Info.plist`; bump it there in the commit that
  starts a release. `origin-release` refuses any other form, and a test checks the committed value.
- **Build number** (`CFBundleVersion`) comes only from `origin-release testflight --build-number N`
  (the committed `1` is a placeholder for development builds). Keep it a single integer that increases
  with every upload, across all marketing versions, so it never has to reset. App Store Connect rejects a
  build number it has already seen for the same version.

### Secrets

Only the private keys are secret. They come from the environment at release time and are never
committed. `.gitignore` excludes `*.p8` and `*.pem`.

| Variable | Value |
| --- | --- |
| `ASC_KEY_PATH` (or `ASC_KEY` with the contents) | Path to `AuthKey_R5W34XRLN3.p8` |
| `ORIGIN_DISTRIBUTION_KEY_PATH` (or `ORIGIN_DISTRIBUTION_KEY`) | The PEM key from `create-certificate` |

### Remaining one-time steps

1. **Xcode `.xip`.** Download it and run `xtool setup`, choosing login mode **0: API Key** with key
   `R5W34XRLN3`, issuer `a8466951-…`, and the `.p8` path. See [Build and run on a device](#build-and-run-on-a-device-with-xtool).
   Its SDK supplies the `DT*` build metadata. Done on George's machine with Xcode 27.2.
2. **Distribution certificate.** Done: `XM66436Y7S` (Apple Distribution, valid until 2027-11-29).
   `create-certificate` is idempotent. With the key configured, it reuses the unexpired certificate
   that matches the key and registers one only if none matches:

   ```sh
   export ASC_KEY_PATH=~/secrets/AuthKey_R5W34XRLN3.p8
   export ORIGIN_DISTRIBUTION_KEY_PATH=~/secrets/origin-distribution.pem
   swift run --package-path Packages/Release origin-release create-certificate   # reports XM66436Y7S
   ```

   Without a configured key, `--key-output <path>` generates a new RSA-2048 key, writes it with mode
   0600, and registers a certificate for it. Keep that file in your secret store.
3. **rcodesign.** Install
   [apple-codesign 0.29 or later](https://github.com/indygreg/apple-platform-rs/releases) and put
   `rcodesign` on `PATH`.

### App icon

The source catalog is `Resources/Assets.xcassets`, with a single 1024 × 1024 `AppIcon`. xtool can't
compile asset catalogs, so its output is committed under `Resources/Compiled/`. `xtool.yml` copies
`Assets.car` and the two fallback PNGs to the bundle root, and `Resources/Info.plist` carries actool's
`CFBundleIcons` and `CFBundleIcons~ipad` keys (`CFBundleIconName` = `AppIcon`). A test fails if
`Info.plist` or `xtool.yml` drifts from `Resources/Compiled`.

After changing the icon, regenerate on a Mac with Xcode:

```sh
xcrun actool Resources/Assets.xcassets --compile Resources/Compiled \
  --platform iphoneos --minimum-deployment-target 18.0 --target-device iphone --target-device ipad \
  --app-icon AppIcon --output-partial-info-plist Resources/Compiled/partial.plist
```

Then copy any changed keys from `partial.plist` into `Resources/Info.plist`, and list any new files in
`xtool.yml`.

### Release

Run from the repository root, so `release.json` is found. Pass `--config <path>` otherwise.

```sh
export ASC_KEY_PATH=~/secrets/AuthKey_R5W34XRLN3.p8
export ORIGIN_DISTRIBUTION_KEY_PATH=~/secrets/origin-distribution.pem
xtool dev build --configuration release
swift run --package-path Packages/Release origin-release doctor        # read-only checks
swift run --package-path Packages/Release origin-release testflight --build-number 1
```

Options:

- `--skip-upload` writes and signs `dist/OriginApp.ipa` without uploading.
- `--sdk`, `--xcode-version`, and `--xcode-build` override SDK detection, which is needed after
  `xtool sdk install --slim` because slim SDKs drop Xcode's `version.plist`.
- `--build-number` must increase with each upload of the same `CFBundleShortVersionString`. The
  version string is set in `Resources/Info.plist`.

## Status and known gaps

Blocking the first TestFlight upload:

1. **First upload not yet attempted.** The Darwin SDK (Xcode 27.2), the distribution certificate, and
   the compiled icon are in place. Run `doctor`, then `testflight`.
2. **Decisions.** Is the CLI's browser sign-in flow acceptable for this app, and may Origin's and
   Apple's OpenAPI documents be vendored in a public repo? Neither blocks the upload mechanics, but both
   should be settled before external testers.

Other known gaps:

- **iOS build runs only on George's machine.** `xtool dev build` passes there (Darwin SDK from Xcode 27.2).
  The Linux checks build and test `OriginKit`, `Release`, and `SpecPin` but can't type-check the app
  target; see the `apple_framework_type_name_collision` lint rule.
- **Live Origin API unverified.** Tests decode the pinned spec's own response examples through the
  generated client. No request has gone to the live API yet, because the VM's injected session token is
  rejected by Origin's REST API. Confirm the first sign-in and listing on a device.
- **Icon regeneration needs a Mac.** See [App icon](#app-icon).
- **Strict enums.** The generated client decodes Origin and App Store Connect string enums strictly. If
  the server adds a value, such as a new check-run conclusion, decoding that response fails with
  "unexpected response". swift-openapi-generator has no open-enum option for inline enums.
- **Browser sign-in uses the CLI's flow.** That flow is first-party and undocumented. If Cursor
  restricts `redirectTarget=origin` to its own clients, the API-key path still works.
- **Feature gaps.** There are no inline (line-anchored) review comments yet. Comments are general, and
  the diff model already carries the line numbers they need. Checks and reviews show their first page.
