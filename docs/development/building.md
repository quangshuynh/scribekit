# Building

## Requirements

macOS 26.5 or later on Apple Silicon, and an Xcode whose macOS SDK supports the
26.5 deployment target. The versions that have been verified, and the ones that
have not, are in [Requirements](../getting-started/requirements.md).

Xcode is the whole toolchain: the project uses the Swift compiler Xcode
provides, and has no Swift packages or other third-party dependencies to
resolve.

## Project configuration

| Setting | Value |
| --- | --- |
| Deployment target | macOS 26.5 (`MACOSX_DEPLOYMENT_TARGET`) |
| Swift | Swift 5 language mode (`SWIFT_VERSION = 5.0`); the app target also sets main-actor default isolation and approachable concurrency |
| Bundle identifier | `quang.ScribeKit` |
| Signing | Automatic, development team `W785GN4X52` |
| Entitlements | App Sandbox, audio input, app-scoped bookmarks and user-selected read/write files, with the hardened runtime — from `ScribeKit.entitlements` and the target's build settings. No network client. |
| Configurations | Debug for the scheme's Run, Test and Analyze actions; Release for Profile and Archive |

The bundle identifier is also what ScribeKit's permissions, sandbox container
and log subsystem are filed under.

## Build

```bash
xcodebuild -project ScribeKit.xcodeproj -scheme ScribeKit -destination 'platform=macOS' build
```

Without the maintainer's team, select your own or sign ad-hoc; both are in
[Build & Run](../getting-started/build-and-run.md#signing). Other build
failures are in [Troubleshooting](troubleshooting.md#building).

## Test

```bash
xcodebuild -project ScribeKit.xcodeproj -scheme ScribeKit -destination 'platform=macOS' test
```

The `ScribeKit` scheme is shared and must stay committed; CI depends on it.
See [Testing](testing.md).

## Continuous integration

`.github/workflows/ci.yml` runs on GitHub's `macos-26` runner image, an Apple
Silicon one, for pushes to `main`, for pull requests and on demand. It prints
the toolchain with `xcodebuild -version`, then runs `build-for-testing` and
`test-without-building`, both with ad-hoc signing so the sandboxed app is
launchable for unit tests without provisioning profiles or team credentials.

To reproduce a CI run locally, run the same two commands:

```bash
xcodebuild build-for-testing -project ScribeKit.xcodeproj -scheme ScribeKit \
  -destination 'platform=macOS' -derivedDataPath .build/DerivedData \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
xcodebuild test-without-building -project ScribeKit.xcodeproj -scheme ScribeKit \
  -destination 'platform=macOS' -derivedDataPath .build/DerivedData \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
```

When something passes on your Mac and fails in CI, or the other way round,
compare your `xcodebuild -version` with the *Show toolchain* step of the CI
log first.

CI runs build and unit tests only — no linting, formatting, coverage or UI
tests.

The documentation workflows are separate from application CI, and neither can
block the other. See [Documentation](documentation.md).

## Dependencies

ScribeKit prefers Apple platform frameworks over third-party dependencies. A
dependency is added only when the platform genuinely cannot do the job, and the
pull request has to say why.

## Distribution

A distributable ScribeKit is a Developer ID signed, notarized and stapled disk
image, `ScribeKit-<version>.dmg`, holding `ScribeKit.app` beside an
`Applications` alias. `Tools/Release/package.sh` runs the sequence: archive,
export, verify, notarize, staple, build the image, notarize and staple the
image, and report the Gatekeeper assessment and the SHA-256.

It stores no credentials. Notarization reads a `notarytool` keychain profile,
created once and interactively so no secret is ever written to the repository
or to a shell history:

```bash
xcrun notarytool store-credentials ScribeKit --apple-id <apple-id> --team-id <team-id>
```

Set `SCRIBEKIT_NOTARY_PROFILE` to use a differently named profile. Everything
the script writes lands in `build/release`, which is not tracked.

**The signing half of this has never run.** A Developer ID Application
certificate and Apple's notary service both require a paid Apple Developer
Program membership. The project's team is a personal one, which can be issued
neither, so the archive step is the last step that has been exercised. What
that archive proves is recorded in [Releases](../reference/releases.md); an
Apple Development signature is not a substitute, and neither is ad-hoc
signing, because neither passes Gatekeeper on another Mac. v0.1.0 and v0.2.0
therefore ship as source, and there is no download.

## The application icon

`Tools/AppIcon/make-appicon.swift` regenerates the ten macOS representations in
`ScribeKit/Assets.xcassets/AppIcon.appiconset` from the brand mark in
`docs/images/scribekit-logo2.png`. Run it from the repository root after
changing the mark; the generated PNGs are tracked, because the build needs
them.
