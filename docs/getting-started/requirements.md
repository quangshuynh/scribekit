# Requirements

| Requirement | Version | Why |
| --- | --- | --- |
| macOS | 26.5 or later | The built application declares `LSMinimumSystemVersion` 26.5, so macOS refuses to launch it on anything earlier, and the unit tests run inside the application, so they need it too. The APIs it uses — `SpeechAnalyzer`/`SpeechTranscriber` and the ScreenCaptureKit behaviour ScribeKit relies on — are available from macOS 26.0, but no build has been made or tested against a lower target. |
| Mac | Apple Silicon | The only architecture ScribeKit has been built and validated on. A Release archive is a universal binary, but its Intel slice has never been run. |
| Xcode | Verified with 26.6 and 27.2 | Building from source is the only way to get a running ScribeKit, and Xcode's macOS SDK must support the 26.5 deployment target. CI builds with Xcode 26.6 (17F113), the version GitHub's `macos-26` runner image provided at the time of writing; the maintainer builds and tests with Xcode 27.2 (27B52) on macOS 27.2.1. Earlier Xcode 26 releases are untested. |
| On-device speech model | Installed for the recognition language | Recognition is local; ScribeKit does not download models, and there is no network fallback. |

**There is no prebuilt download.** Every release is source only — no signed,
notarized or prebuilt application has been published — so
[building from source](build-and-run.md) is the only way to run ScribeKit. See
[Releases](../reference/releases.md).

## Four separate things

Two macOS permissions, one installed model and one optional setting are
involved in a meeting, and none of them stands in for another:

| | What it is | Needed for | How it is settled |
| --- | --- | --- | --- |
| **Screen & System Audio Recording** | macOS permission to list applications and capture their audio through ScreenCaptureKit | [App Audio](../using/capturing-app-audio.md) meetings | macOS asks the first time ScribeKit looks for applications |
| **Microphone** | macOS permission to listen to a sound input | [Microphone](../using/microphone-transcription.md) meetings | macOS asks the first time a Microphone meeting starts, or when you choose **Allow Microphone Access…** |
| **On-device speech model** | The model `SpeechTranscriber` uses for the recognition language, installed on this Mac | Every meeting | Installed through macOS. ScribeKit never downloads one, and no permission is involved |
| **Audio retention** | Whether an App Audio meeting also writes `audio.caf` or `audio.m4a` beside the transcript | Nothing — it is optional | **Keep audio** on the setup screen, **No Audio File** by default. A Microphone meeting keeps no audio |

An App Audio meeting never asks for the microphone, and a Microphone meeting
never asks for Screen & System Audio Recording. Transcription asks for no
permission at all, because it runs against a model on this Mac rather than
through a service, and nothing is sent anywhere: the app ships without the
network client entitlement. See [Permissions](../privacy/permissions.md),
[Audio Retention](audio-retention.md) and
[Network Policy](../privacy/network-policy.md).

## Language models

The recognition language is chosen explicitly from the locales the recogniser
supports. A supported locale whose on-device model is not installed is still
listed, marked *(not installed)*, rather than silently left out; choosing it
shows **Speech recognition** as *Action needed*, and ScribeKit refuses to start
a meeting in that language rather than installing a model on your behalf.
Install the model through System Settings, as the setup screen says, then press
**Check Again**. See [On-device Speech](../internals/on-device-speech.md).

If something here does not behave as described, see
[Troubleshooting](../development/troubleshooting.md).
