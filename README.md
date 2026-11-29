# Origin for iOS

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

xtool's development installs prefix the bundle ID (`XTL-<team>.com.gkze.origin`). TestFlight builds
don't.

### Signing team

xtool has no team setting in `xtool.yml`, and no `DEVELOPMENT_TEAM` build setting. For development
builds, the team is the one your `xtool auth login` credential belongs to. An App Store Connect API key
always belongs to exactly one team. For TestFlight builds, the team is the `APPLE_TEAM_ID` environment
variable. That's the single value to fill in once you know it.

## Ship to TestFlight

xtool only creates development certificates and profiles, so App Store signing and upload are handled
by `origin-release` (`Packages/Release`). It's a typed Swift CLI that runs on Linux. It:

1. Looks up the bundle ID, the App Store Connect app record, and the Apple Distribution certificate
   matching your distribution key. It reuses or creates an App Store provisioning profile. All of this
   goes through a client generated from Apple's
   [App Store Connect OpenAPI spec](https://developer.apple.com/sample-code/app-store-connect/app-store-connect-openapi-specification.zip),
   pinned by hash.
2. Copies `xtool/OriginApp.app` into `dist/` and checks that its `CFBundleIdentifier` equals
   `ORIGIN_BUNDLE_ID`. It sets `CFBundleVersion` to `--build-number` and stamps the Xcode and SDK `DT*`
   keys from xtool's Darwin SDK. App Store ingestion reads those keys, and xtool doesn't write them.
3. Embeds the profile, signs with [rcodesign](https://github.com/indygreg/apple-platform-rs) using
   App Store entitlements (`beta-reports-active`, no `get-task-allow`), and zips `dist/OriginApp.ipa`.
4. Uploads the IPA through the App Store Connect build upload API, using presigned parts and an MD5
   commit, then waits until Apple reports `COMPLETE` or `FAILED`.

### One-time setup in George's Apple developer account

The account is an individual Apple Developer Program membership, so George is its Account Holder.

1. **Team ID.** Copy it from [developer.apple.com/account](https://developer.apple.com/account) ›
   Membership details. It's 10 characters, such as `ABCDE12345`. This becomes `APPLE_TEAM_ID`.
2. **App Store Connect API key.** In [App Store Connect](https://appstoreconnect.apple.com) › Users and
   Access › Integrations › App Store Connect API › **Team Keys**, generate a key with the **App Manager**
   role. That's the role xtool documents. If certificate or profile creation returns 403, use **Admin**.
   Note the **Key ID** and **Issuer ID**, and download the `.p8` file. Apple lets you download it only
   once. The same key serves `xtool setup` and `origin-release`.
3. **Bundle ID.** In Certificates, Identifiers & Profiles › Identifiers, register an explicit App ID
   `com.gkze.origin` for iOS. If you choose another ID, also change `bundleID` in `xtool.yml`.
4. **App record.** In App Store Connect › Apps › **New App**, create an iOS app with that bundle ID. The
   App Store Connect API can't create app records.
5. **Xcode 27.1 `.xip`.** Downloaded as in the xtool setup above. Its SDK supplies the `DT*` build
   metadata.
6. **Distribution certificate.** Run this once:

   ```sh
   export ASC_KEY_ID=… ASC_ISSUER_ID=… ASC_PRIVATE_KEY_PATH=~/secrets/AuthKey_XXXX.p8
   export APPLE_TEAM_ID=… ORIGIN_BUNDLE_ID=com.gkze.origin
   swift run --package-path Packages/Release origin-release create-certificate --key-output ~/secrets/origin-distribution.pem
   ```

   It generates an RSA-2048 key, which never leaves your machine, and registers an Apple Distribution
   certificate for it. Store the key file's contents as the `ORIGIN_DISTRIBUTION_KEY` secret.
7. **rcodesign.** Install
   [apple-codesign 0.29 or later](https://github.com/indygreg/apple-platform-rs/releases) and put
   `rcodesign` on `PATH`.

### Environment

`origin-release` reads only environment variables, so nothing secret or account-specific is committed.

| Variable | Value |
| --- | --- |
| `ASC_KEY_ID` | App Store Connect API key ID |
| `ASC_ISSUER_ID` | App Store Connect issuer ID |
| `ASC_PRIVATE_KEY` or `ASC_PRIVATE_KEY_PATH` | The `.p8` key, inline or as a file path |
| `APPLE_TEAM_ID` | Your 10-character team ID |
| `ORIGIN_BUNDLE_ID` | `com.gkze.origin`, which must match `xtool.yml` |
| `ORIGIN_DISTRIBUTION_KEY` or `ORIGIN_DISTRIBUTION_KEY_PATH` | The PEM key from `create-certificate` |

### Release

```sh
xtool dev build --configuration release
swift run --package-path Packages/Release origin-release doctor        # read-only checks
swift run --package-path Packages/Release origin-release testflight --build-number 7
```

Options:

- `--skip-upload` writes and signs `dist/OriginApp.ipa` without uploading.
- `--sdk`, `--xcode-version`, and `--xcode-build` override SDK detection, which is needed after
  `xtool sdk install --slim` because slim SDKs drop Xcode's `version.plist`.
- `--build-number` must increase with each upload of the same `CFBundleShortVersionString`. The
  version string is set in `Resources/Info.plist`.

## Status and known gaps

- **Not yet built for iOS.** The app target has never been compiled. This repository was produced on a
  Linux VM without the Darwin SDK, which needs George's Xcode `.xip`, and xtool can't run in that VM's
  sandbox. `OriginKit`, `Release`, and `SpecPin` build and pass their tests on Linux. The SwiftUI views
  are written against iOS 18 APIs, but they're unverified until the first `xtool dev build`.
- **Live Origin API unverified.** Tests decode the pinned spec's own response examples through the
  generated client. No request has gone to the live API yet, because the VM's injected session token is
  rejected by Origin's REST API. Confirm the first sign-in and listing on a device.
- **App icon.** None yet. App Store processing requires an asset-catalog app icon (`Assets.car` with
  `CFBundleIconName`). xtool can't compile asset catalogs, and its `iconPath` writes a loose PNG, which
  TestFlight is likely to reject. Compile `Assets.car` once with `actool` on any Mac, then add it as a
  top-level resource in `xtool.yml` with `CFBundleIconName` in `Resources/Info.plist`.
- **Strict enums.** The generated client decodes Origin and App Store Connect string enums strictly. If
  the server adds a value, such as a new check-run conclusion, decoding that response fails with
  "unexpected response". swift-openapi-generator has no open-enum option for inline enums.
- **Browser sign-in uses the CLI's flow.** That flow is first-party and undocumented. If Cursor
  restricts `redirectTarget=origin` to its own clients, the API-key path still works.
- **Feature gaps.** There are no inline (line-anchored) review comments yet. Comments are general, and
  the diff model already carries the line numbers they need. Checks and reviews show their first page.
