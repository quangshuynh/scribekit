# Build & Run

ScribeKit is published as source only. No release has carried a signed,
notarized or prebuilt application, so building it yourself is how it is run.
See [Releases](../reference/releases.md).

## Before you start

You need a Mac with Apple Silicon on macOS 26.5 or later, and Xcode; the
versions that have been verified are in [Requirements](requirements.md). Open
Xcode once after installing it so it can finish installing its components, then
check which Xcode the command line will use:

```bash
xcode-select -p
xcodebuild -version
```

`xcode-select -p` should print a path inside `Xcode.app`. If it prints
`/Library/Developer/CommandLineTools`, see
[Troubleshooting](../development/troubleshooting.md#xcodebuild-requires-xcode-not-the-command-line-tools).
There is nothing else to install: the project has no Swift packages or other
dependencies.

## Get the source

```bash
git clone https://github.com/quangshuynh/scribekit.git
cd scribekit
```

`main` can hold work that has not been released yet. To build a release
exactly, check out its tag, for example `git checkout v0.2.0`.

## Build

```bash
xcodebuild -project ScribeKit.xcodeproj -scheme ScribeKit -destination 'platform=macOS' build
```

Or open `ScribeKit.xcodeproj` in Xcode and build the `ScribeKit` scheme. The
scheme is shared and committed, because CI depends on it.

## Signing

The project uses automatic signing with the maintainer's development team,
`W785GN4X52`. A Mac that is not signed in to that team has no certificate for
it, so choose one of these before building.

**Your own team.** Select it in Xcode's *Signing & Capabilities* tab for the
`ScribeKit` target. A free Apple ID is enough; the paid Developer Program is
needed to *distribute* ScribeKit, not to build and run it. Selecting a team
edits `project.pbxproj`, so leave that change out of anything you contribute.

**Ad-hoc signing**, the way CI does, without touching the project:

```bash
xcodebuild -project ScribeKit.xcodeproj -scheme ScribeKit -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= build
```

The plain and the ad-hoc build commands were both run against a clean clone of
the v0.2.0 source. The same three settings were added to the Release build
under [Run](#run) in Interval 34, which built and signed ad hoc, and CI passes
them to the test commands on every push. An ad-hoc signature is different for every build, so macOS may ask for a
permission again after a rebuild; see
[Troubleshooting](../development/troubleshooting.md#a-permission-stops-working-after-a-rebuild).

## Run

From Xcode, choose the `ScribeKit` scheme and *My Mac*, then **Product › Run**
(⌘R).

From the command line, build into a folder you name so the application is easy
to find, then open it:

```bash
xcodebuild -project ScribeKit.xcodeproj -scheme ScribeKit -destination 'platform=macOS' \
  -configuration Release -derivedDataPath .build/DerivedData build
open .build/DerivedData/Build/Products/Release/ScribeKit.app
```

Add the ad-hoc settings if you have not selected a team. Release is the
optimised configuration a release archive is built with; Xcode's **Run** uses
Debug. `.build/` is ignored by Git.

## Test

```bash
xcodebuild -project ScribeKit.xcodeproj -scheme ScribeKit -destination 'platform=macOS' test
```

The unit tests use [Swift Testing](https://developer.apple.com/documentation/testing)
and run inside the application as their host, so they need the same signing
choice as a build. See [Testing](../development/testing.md) for running one
suite, what the tests cover, and the tools for what they cannot.

## First launch

1. ScribeKit starts in **App Audio** mode, and macOS asks for Screen & System
   Audio Recording permission the first time ScribeKit looks for capture
   sources. Grant it, or the source list stays empty and says why. A
   Microphone meeting does not need it; it asks for Microphone access instead.
2. Choose a save location in the system open panel. See
   [Save Location](save-location.md).
3. Choose a recognition language whose on-device model is installed.

Which permission is which, and how they differ from the speech model and from
audio retention, is set out in
[Requirements](requirements.md#four-separate-things). Then go to
[First Meeting](first-meeting.md).

## When something goes wrong

- A build, signing, test or permission problem:
  [Troubleshooting](../development/troubleshooting.md).
- A meeting that failed or ended unexpectedly: **Help › Export Diagnostics…**
  writes a report that holds no transcript text, audio, titles or paths. See
  [Diagnostics & Support](../privacy/diagnostics.md).
