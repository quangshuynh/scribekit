# Troubleshooting

Problems building ScribeKit from source, running its tests, and getting a first
meeting past its permissions. Each entry names what you see, why it happens and
what to do; the pages it links to have the detail.

There is no prebuilt download to fall back on. Every release is source only, so
a `ScribeKit.app` that you did not build yourself was not published by this
project. See [Releases](../reference/releases.md).

## Building

### `xcodebuild` requires Xcode, not the Command Line Tools

`xcodebuild` refuses to run, saying that it requires Xcode and that the active
developer directory is a command line tools instance.

**Why.** The Command Line Tools are selected instead of Xcode, and building and
testing an Xcode project needs Xcode itself.

**What to do.** Install Xcode, open it once so it can finish installing its
components, then select it:

```bash
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
xcodebuild -version
```

To use another Xcode for a single command without changing the selection, set
`DEVELOPER_DIR` to that Xcode's `Contents/Developer` folder.

### Code signing fails

The build stops at signing, with an error naming team `W785GN4X52`, an account
or a missing signing certificate.

**Why.** The project uses automatic signing with the maintainer's development
team, and your Mac has no certificate for it.

**What to do.** Select your own team in Xcode's *Signing & Capabilities* tab,
or sign ad-hoc the way CI does by adding
`CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=` to the
`xcodebuild` command. [Build & Run](../getting-started/build-and-run.md#signing)
has both, in full.

### The SDK is older than the project

The build warns that the macOS deployment target of 26.5 is outside the
supported range, or fails because APIs such as `SpeechTranscriber` cannot be
found.

**Why.** The selected Xcode's macOS SDK predates what the project targets.

**What to do.** Check `xcodebuild -version` against the verified versions in
[Requirements](../getting-started/requirements.md). Earlier Xcode 26 releases
are untested. With several copies of Xcode installed, select one as above.

### macOS will not open the app

macOS refuses to open your build because it needs a newer version of macOS.

**Why.** The application declares `LSMinimumSystemVersion` 26.5.

**What to do.** Run it on macOS 26.5 or later. No lower target has been built
or tested, and none is supported.

### A build from another Mac will not open

Gatekeeper blocks a `ScribeKit.app` that was built on another Mac and copied or
downloaded to this one.

**Why.** ScribeKit has no Developer ID signature and no notarization, and
neither an Apple Development nor an ad-hoc signature passes Gatekeeper on
another Mac. See [Building](building.md#distribution).

**What to do.** Build it on the Mac that will run it.

## Running the tests

### The run fails before any test reports

`xcodebuild test` fails while signing or launching, before a single test
result.

**Why.** The unit tests run inside `ScribeKit.app` as their host, so the
application has to be signed and launchable on this Mac.

**What to do.** Make the same signing choice as for a build, on macOS 26.5 or
later. [Testing](testing.md#running-the-tests) has the ad-hoc test command.

### Tests pass on your Mac and fail in CI, or the reverse

**Why.** CI builds with its own Xcode, ad-hoc signed, into a fresh derived-data
folder.

**What to do.** Run the two commands CI runs, listed in
[Building](building.md#continuous-integration), and compare your
`xcodebuild -version` with the *Show toolchain* step of the CI log. Run a
failing suite on its own with `-only-testing`, as
[Testing](testing.md#running-the-tests) shows, to see whether it fails alone.

## Permissions, speech models and audio

ScribeKit's two permissions, its speech model and its audio retention setting
are separate things; [Requirements](../getting-started/requirements.md#four-separate-things)
sets out which is which.

### No applications are listed, and Screen & System Audio Recording reads *Action needed*

**Why.** The permission has not been granted, and App Audio meetings need it to
list applications at all. ScribeKit cannot tell a refusal from a question never
asked, so it says it does not have the access rather than that you refused it.

**What to do.** Turn ScribeKit on in System Settings › Privacy & Security ›
Screen & System Audio Recording, then choose **Refresh** on the setup screen.
Microphone meetings do not need this permission. See
[Permissions](../privacy/permissions.md#screen-system-audio-recording).

### An application is missing from the list

**Why.** Only applications with an ordinary on-screen window are listed, and
the list is read when the setup screen appears and when you ask for it.

**What to do.** Open a window in the application, then choose **Refresh**. See
[Capturing App Audio](../using/capturing-app-audio.md#discovery-and-selection).

### Microphone access reads *Action needed*

**Why.** Access was refused earlier and macOS does not ask twice, or it is
restricted by device management, which ScribeKit cannot change.

**What to do.** Turn ScribeKit on in System Settings › Privacy & Security ›
Microphone, then choose **Check Again**. See
[Permissions](../privacy/permissions.md#microphone).

### A permission stops working after a rebuild

ScribeKit reports a permission as missing, although System Settings may show it
switched on.

**Why.** macOS records a privacy decision against the application's code
signature. An ad-hoc signature is different for every build, so a decision made
for one build need not carry over to the next.

**What to do.** Quit ScribeKit, reset its entry, open it again and grant the
permission when macOS asks:

```bash
tccutil reset ScreenCapture quang.ScribeKit
tccutil reset Microphone quang.ScribeKit
```

Building with your own team instead keeps one signing identity from build to
build. The same commands bring the first-run prompts back when you want to see
them again.

### A language is marked *not installed*

The language list shows *(not installed)* beside a language, and choosing it
turns **Speech recognition** to *Action needed*.

**Why.** The on-device model for that language is not on this Mac. Recognition
runs only against an installed model: ScribeKit asks no permission for it,
never downloads one, and never falls back to network recognition.

**What to do.** Install the model through System Settings, as the setup screen
says — any download is macOS's, not ScribeKit's — then choose **Check Again**.
Nothing watches for the installation to finish. If the screen says this Mac
cannot run on-device speech recognition at all, there is no other route. See
[On-device Speech](../internals/on-device-speech.md).

### There is no audio file beside the transcript

**Why.** Audio retention is off by default: **Keep audio** starts at **No Audio
File**. It is an App Audio setting, fixed when a meeting starts, and a
Microphone meeting never keeps audio.

**What to do.** Choose **Raw (Lossless)** or **Compressed** before the next App
Audio meeting starts. A meeting that has ended cannot be given a recording. See
[Audio Retention](../getting-started/audio-retention.md).

### A meeting failed or ended unexpectedly

**What to do.** Read the explanation the window shows; an **Export
Diagnostics…** button sits beside it. Then see
[Failure Semantics](../reliability/failure-semantics.md) and
[Recovery](../using/recovery.md), and report the problem as described below if
it is not explained there.

## Reporting a problem

Report problems on the
[issue tracker](https://github.com/quangshuynh/scribekit/issues), which is
public. A useful report reproduces the problem without a word of a real meeting
in it.

**Include:**

- What you built: the output of `git rev-parse --short HEAD`, or the release
  tag.
- What you built it with: `sw_vers`, `xcodebuild -version`, the Mac's chip, and
  whether you signed with your own team or ad-hoc.
- For a build or test failure: the exact command, the first error rather than
  the last line of output, the failing test's identifier
  (`ScribeKitTests/<Suite>/<test>()`), and whether it also fails when run
  alone.
- For something the app did: the steps, the capture mode, the retention mode,
  the recognition language, and a diagnostic report from **Help › Export
  Diagnostics…**. A report holds states, counts and failure categories, and no
  transcript text, audio, titles, application names or paths;
  [Diagnostics & Support](../privacy/diagnostics.md) lists exactly what is and
  is not in it.
- If it helps, ScribeKit's own lines from the unified log, which carry no
  speech, titles or folder paths:

```bash
log show --last 30m --predicate 'subsystem == "quang.ScribeKit"' --info --debug
```

**Leave out** everything in your save folder: `transcript.md`, `audio.caf`,
`audio.m4a` and the `.scribekit/` sidecars. They are the meeting itself — even
`session.json` holds its title and the names of the applications or the
microphone it listened to, and `derived.json` holds your notes. Leave out
screenshots that show transcript text, application names or folder paths, and
read whatever you paste before you post it.

If a problem only shows with a particular meeting, try to reproduce it with a
new meeting of made-up speech, saved to a folder created for the purpose:
`say` speaking near the microphone for a Microphone meeting, or a file made
with `say -o` and played in QuickTime Player for App Audio. Share that meeting
only if it still shows the problem, and only what you are content to make
public.
