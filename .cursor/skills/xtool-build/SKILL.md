---
name: xtool-build
description: Build, sign, and ship this iOS app from Linux with xtool and origin-release. Use when setting up a build host, running `xtool dev build`, compiling the app icon, or uploading to TestFlight, and when a build or upload fails.
---

# Build and ship Heartwood (origin-ios) from Linux

The app builds on Linux with [xtool](https://xtool.sh). App Store signing and upload use this repo's
`origin-release` CLI (`Packages/Release`). Only an asset-catalog compile needs a Mac.

## One-time host setup

1. **Swift 6.4.x toolchain, matching the Xcode SDK's compiler.** Xcode 27.2's SDK was built by Swift
   6.4.2, so install that with swiftly:
   ```sh
   curl -sSLO https://download.swift.org/swiftly/linux/swiftly-$(uname -m).tar.gz
   tar zxf swiftly-$(uname -m).tar.gz && ./swiftly init --assume-yes --skip-install
   . ~/.local/share/swiftly/env.sh
   swiftly install --use --assume-yes 6.4.2
   ```
   swiftly prints an `apt-get install …` line of system libraries; install them, or `swift` fails with
   missing `libncurses.so.6`. Check the SDK's compiler with the `swift-compiler-version` line at the top
   of any `.swiftinterface` in the SDK.
2. **xtool.** Download `xtool-$(uname -m).AppImage` from the releases page and make it executable.
3. **Darwin SDK.** `xtool sdk install <path>` accepts an `Xcode.app` folder, not only a `.xip`. It reads
   only `Contents/{Info.plist,version.plist}` and, under `Contents/Developer`:
   - `Toolchains/XcodeDefault.xctoolchain/usr/lib/{swift,swift_static,clang}`
   - for `iPhoneOS`, `iPhoneSimulator`, `MacOSX`: `Platforms/<p>.platform/Info.plist` and
     `Developer/{SDKs,Library/Frameworks,Library/PrivateFrameworks,usr/lib}`

   So a tarball of just those paths from a Mac's Xcode (about 800 MB gzipped for 27.2) is enough.
   Any Xcode version works if the SDK folders are named like `iPhoneOS27.2.sdk`. The install needs
   `swift` on `PATH` (it copies the host clang headers); without it the install silently does nothing,
   so confirm with `xtool sdk status`. The SDK lands in `~/.swiftpm/swift-sdks/darwin.artifactbundle`.
4. **rcodesign** 0.29 or later on `PATH` (apple-codesign release, verify its `.sha256`).

## Build

```sh
. ~/.local/share/swiftly/env.sh
xtool dev build                          # development build: xtool/OriginApp.app
xtool dev build --configuration release  # what origin-release signs
```

- Plain `swift build --swift-sdk arm64-apple-ios` fails on Swift 6.4 with "unable to find platform for
  'iphoneos'". Use xtool, or add `--build-system native`.
- `ld64.lld: warning: … does not support linking for platform iOS` is expected.
- Don't copy a `.build/` folder to another path; its module caches hold absolute paths. Delete it.
- The app target treats warnings as errors. Type names that collide with SwiftUI or Foundation (for
  example `Namespace`, `Actor`) are ambiguous in views; OriginKit prefixes them (`OriginNamespace`), and
  SwiftLint enforces it.

## App icon

xtool can't compile asset catalogs. The source is `Resources/Assets.xcassets` (one 1024×1024 sRGB PNG,
no alpha). Compile it on a Mac, then commit the output in `Resources/Compiled/`:

```sh
xcrun actool Assets.xcassets --compile out --platform iphoneos \
  --minimum-deployment-target 18.0 --app-icon AppIcon --output-partial-info-plist out/partial.plist
```

`xtool.yml` ships `Assets.car` and the two fallback PNGs to the bundle root, and `Resources/Info.plist`
carries `partial.plist`'s `CFBundleIcons` keys. A test checks they agree.

## Versions

`CFBundleShortVersionString` in `Resources/Info.plist` is SemVer `MAJOR.MINOR.PATCH` (starting `0.0.1`).
The build number comes only from `--build-number` and must increase with every upload.

## Ship to TestFlight

Secrets come only from the environment and never go in the repo (`*.p8`, `*.pem` are git-ignored).
Never print their contents.

```sh
export ASC_KEY_PATH=/path/to/AuthKey_<id>.p8
export ORIGIN_DISTRIBUTION_KEY_PATH=/path/to/origin-distribution.pem
swift run --package-path Packages/Release origin-release doctor        # read-only; must be all ✓
xtool dev build --configuration release
swift run --package-path Packages/Release origin-release testflight --build-number <N>
```

`doctor` fails until `release.json` has the real numeric `appID`. `create-certificate` is idempotent
with a configured key. `testflight` reuses or creates the App Store profile, signs, uploads, and waits
for processing.

## Known failures and their fixes

| Symptom | Cause | Fix (already in the repo) |
| --- | --- | --- |
| `ITMS-90725: SDK version issue … built with the iOS 18.0 SDK` | xtool's lld link writes the deployment target as `LC_BUILD_VERSION` sdk | `Package.swift` passes `-Xlinker -platform_version ios 18.0 27.2`; bump `27.2` with the SDK. Check with `llvm-objdump --macho --private-headers <binary>` |
| `CMS error: Time-Stamp Protocol error: bad HTTP response` | The build host can't reach `timestamp.apple.com` | `Signing.swift` passes `--timestamp-url none`; iOS App Store signatures don't need a timestamp |
| `Expected date string to be ISO8601-formatted` | App Store Connect dates have fractional seconds | Client uses a fractional-seconds date transcoder |
| `'X' is ambiguous for type lookup` | Model type named like a SwiftUI/Foundation type | Rename with an `Origin` prefix |
| Duplicate build number rejected | Build numbers are per marketing version and never reusable | Use the next integer |
