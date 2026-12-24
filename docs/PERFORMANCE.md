# Performance and energy evidence

What ScribeKit was measured doing, on one machine, under sustained real-time
execution. Every number here came from a run described below; nothing is
projected, and nothing is a claim about battery life.

Read this as operational evidence — enough to spot a gross regression and to
tell a real bottleneck from a suspected one. It is not a benchmark suite, and
none of it is statistically rigorous.

## Environment

| | |
|---|---|
| Machine | MacBookAir10,1 (Apple M1), 8 cores, 16 GB |
| System | macOS 26.6.2 (25G83) |
| Toolchain | Xcode 26.6 (17F113) |
| Build | Release, optimised, with `ENABLE_TESTABILITY=YES` |
| Recognition | On-device `SpeechTranscriber`, locale `en-US` |
| Captured sources | Real ScreenCaptureKit application capture |
| Interface | Measured separately — see [The interface](#the-interface) |

`ENABLE_TESTABILITY=YES` adds `-enable-testing` to an otherwise ordinary
Release build; optimisation is unchanged. Debug figures are not mixed in
anywhere, and the two configurations are not compared.

## Method

Since Interval 17 the harness is committed, under `Tools/SoakValidation/`.
Its sources belong to the test target only, so nothing in it ships, and a run
is requested through a file `run-soak.sh` writes into the sandbox container and
deletes afterwards — an ordinary test run and an ordinary launch reach none of
it. Its README states what each run does. Everything below was produced by it.

The measured process runs the real subsystems: a real `SCStream` through the
real `ScreenCaptureKitAudioCapturer`, the real `AppleSpeechTranscriber` over
Apple's on-device recogniser, the real `MarkdownTranscriptStore` writing
through `FileHandle`, and the real `RetainedAudioRecorder` writing through
`AVAudioFile`. Meetings are started, paused, resumed and stopped through
`MeetingRuntime`, the same object the application owns.

Two substitutions, both at a boundary and both deliberate:

1. **Sample content.** This machine has no capturable application that
   produces speech on demand, so a consumer sitting between the real stream and
   the real pipeline replaces each buffer's silent samples with synthesised
   speech — `AVSpeechSynthesizer`, resampled to 48 kHz mono float, about 38
   seconds looped. The buffers' cadence, format, frame counts and presentation
   times are the real stream's; only the sample values are substituted. The
   recogniser therefore does real work on real speech, and the retention
   writers encode real signal rather than silence.
2. **Folder access.** The destination is the process's own temporary
   directory, reached through a granting `SecurityScopedResourceAccessing`,
   because a security-scoped bookmark can only come from a system panel.

Sampling is from inside the process — `phys_footprint` via `task_vm_info`,
CPU via `getrusage(RUSAGE_SELF)`, threads via `task_threads` — every 300
seconds in the soak and every 180 in the comparisons, so the instrument does
not become part of the workload. CPU is process CPU seconds over wall seconds:
100% means one core saturated, on a machine with eight.

## A crash, found here, resolved in Interval 16, confirmed in Interval 17

This is the most important thing the interval found. It was left open here and
diagnosed in Interval 16; the evidence below is what this interval had, and
the section that closes it is **What is not known**, corrected at the end.

ScribeKit crashes during sustained meetings with `EXC_BAD_ACCESS` / `SIGBUS`,
`KERN_PROTECTION_FAILURE` against a stack guard region, on
`quang.ScribeKit.audio-capture` — the capture stream's own delivery queue.
Three occurrences on this machine:

| When | Context | Innermost ScribeKit frames |
|---|---|---|
| 2026-08-30 19:54 | Ordinary interactive use of the application | monitor publish → activity handler → `Task.init` |
| 2026-08-31 00:44 | Measured soak, 26 min in | monitor publish → activity handler → `Task.init` |
| 2026-08-31 01:55 | Measured soak after the change below, 23 min in | monitor publish → activity handler → `Continuation.yield` |
| 2026-08-31 02:22 | Control run with **no** Pause/Resume, ~21 min in | monitor publish → activity handler → `Continuation.yield` |

The first of those has no measurement code anywhere in its stack: it is the
shipped application, used normally, crashing on its own.

In all three the chain into the fault is identical up to the last step:

```
StreamOutput.stream(_:didOutputSampleBuffer:of:)
  → BroadcastingAudioSampleConsumer.consume
  → AudioCaptureActivityMonitor.consume → record → publish
  → the activity handler installed by MeetingRuntime.init
```

### What was tried, and what it showed

The handler installed by `MeetingRuntime.init` created an unstructured
`Task { @MainActor … }`, and it runs on ScreenCaptureKit's delivery queue — so
a meeting created a main-actor task from inside the audio callback twice a
second for its whole length. That is ruled out in as many words by
`AGENTS.md`: a live capture pipeline "never routes high-frequency audio
callbacks through the main actor". It was the obvious suspect and it was
changed: the summary now crosses to the main actor through one long-lived
consumer of an `AsyncStream(bufferingPolicy: .bufferingNewest(1))`, so the
delivery queue yields a value and creates nothing.

**It did not fix the crash.** The next soak died in the same place, on the same
queue, with the same guard-page fault — the innermost frame simply became the
new operation, `AsyncStream.Continuation.yield`, instead of `Task.init`. That
is the useful result: whatever runs on that thread at that moment is what
appears in the report, so the fault is not the operation. The delivery thread's
stack is what is wrong, and the operation is only its victim.

The change was kept, because the code it replaced violated the pipeline's own
stated rule and did strictly more work on the audio callback thread. It is
recorded as a correctness fix, not as a remedy for this.

### What is known

- The fault is on ScribeKit's own delivery queue, never on the main thread.
- The captured stacks are shallow — around 30 to 46 frames, ending normally at
  `start_wqthread` — so this is not deep recursion in ScribeKit, despite the
  label the system puts on it.
- **It is a function of elapsed capture time, not of Pause/Resume.** The first
  two occurrences followed a Pause/Resume by three to five minutes, which
  looked like a lead. A control run with no Pause/Resume at all crashed too, at
  about 21 minutes. All four fall in a band of roughly **20 to 26 minutes of
  continuous capture** — around 60 000 to 80 000 delivered buffers.
- The three ten-minute retention comparisons never reproduced it, which is
  consistent: they end below the band.
- `ScreenCaptureKitAudioCapturer.stop()` invalidates its output and stops the
  stream but never calls `removeStreamOutput(_:type:)`, and a Resume registers
  a new `StreamOutput` for a new `SCStream` on the *same* serial
  `sampleQueue`. That is an untested observation about the teardown path. It is
  no longer a candidate explanation for this crash, since the control run had
  no Resume, but it is worth looking at on its own.

### What was not known here, and what it turned out to be

The mechanism. Two hypotheses were formed here and both were falsified by the
next measurement — that the main-actor hop caused it, and that Pause/Resume
caused it — so no further production change was made on a guess.

The stacks above were read as shallow, and they are not. The `.ips` format
collapses recursive frames; each of these reports carries a
`recursionInfoArray` and an `originalLength` recording what was removed. The
real stacks are about 5,570 frames deep, of which roughly 2,768 are a
repeating two-frame thunk cycle between the monitor's publish and the observer
it calls. The delivery queue's 512 KB stack was being exhausted by an observer
that grew by one wrapper per published update, at 2 Hz. Interval 16's entry in
`CONTEXT.md` has the diagnosis, the isolated reproduction and the fix.

### Confirmed from the outside

Interval 16 proved the mechanism and removed it deterministically. Interval 17
ran the thing that was missing: one continuous sixty-minute meeting against a
real `SCStream`, the real on-device recogniser, the real Markdown store and
compressed retention, ended with a normal Stop.

It did not crash. 180,205 buffers were delivered across 3,604 seconds of
captured media — more than twice the 20–26 minute band every earlier
occurrence fell in, and roughly sixty times the 2,768 published summaries that
used to exhaust the delivery queue's stack. No new crash report appeared on the
machine: the four `.ips` files there are still the four from 30 and 31 August,
none newer than 02:22.

The supported claim is that the corrected monitor completed a sixty-minute
real-time pipeline run, more than twice the historical failure window, and
finalised normally. It is not a claim that the crash can never recur; the
deterministic Interval 16 regression remains the causal proof, and this is the
external confirmation of it.

## Sixty minutes, continuous

Release build, compressed retention, TextEdit captured, sampled every five
minutes. Observations at start, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55 and
60 minutes, then a normal Stop.

| Minute | CPU | Footprint | Threads | Thermal | `transcript.md` | `audio.m4a` |
|---:|---:|---:|---:|---|---:|---:|
| 5 | 7.20% | 91.5 MB | 14 | nominal | 6 026 B | 2 433 041 B |
| 10 | 7.79% | 92.6 MB | 16 | nominal | 12 272 B | 4 805 159 B |
| 15 | 7.34% | 94.3 MB | 13 | nominal | 18 237 B | 7 180 728 B |
| 20 | 7.24% | 94.8 MB | 16 | nominal | 24 632 B | 9 547 316 B |
| 30 | 7.27% | 98.5 MB | 13 | nominal | 36 885 B | 14 288 171 B |
| 45 | 7.12% | 100.1 MB | 12 | nominal | 54 969 B | 21 407 140 B |
| 60 | 7.04% | 106.3 MB | 13 | nominal | 73 596 B | 28 523 170 B |

- **CPU is flat, and slightly declining.** 7.20% at five minutes and 7.04% at
  sixty, with no sample outside 7.04–7.79%. It agrees with the 6.9–7.1% the
  truncated Interval 15 soaks reached before dying.
- **Both files grow steadily and are only appended to.** The transcript adds
  about 1.2 KB a minute and the recording about 0.47 MB a minute — the same
  rate the ten-minute comparison measured — with no step, stall or rewrite.
- **Thermal state was `nominal` at every sample.** Threads stayed between 12
  and 16 while capturing and settled to 11 after Stop.
- **Footprint drifts upward.** 91.5 MB at five minutes to 106.3 MB at sixty:
  roughly 0.27 MB a minute, and monotonic rather than the sawtooth Interval 15
  saw over its shorter runs. What ScribeKit itself accumulates does not account
  for it — 594 finalised spans and 73 KB of transcript text, plus a 17.9 KB
  review sidecar, is under a megabyte between them. The remaining ~14 MB is
  therefore inferred, not measured, to be framework-side caching, and
  attributing it needs Instruments, which was again not run. It is bounded
  enough not to threaten an hour and large enough to be worth watching over
  eight.

**Finalisation.** Stop returned the meeting to `completed` and the runtime to
not running. The transcript parsed into 594 spans and carried its footer; the
session record read `completed`; `audio.m4a` opened at 3 604.3 s against
3 604.3 s of captured media; the review sidecar was valid JSON; exactly one
session directory existed in the destination.

## The interface

The gap Interval 15 left. The same meeting was run with the setup window
visible, hidden with `orderOut`, and with its hosting view taken down — five
minutes each in one run, two minutes each in the shorter runs used to repeat
it. Capture, recognition, retention and transcript work are identical
throughout and the meeting is never restarted, so what changes between phases
is presentation and nothing else.

| Phase | CPU, before the fix | CPU, after |
|---|---|---|
| Window visible | 26.6 / 24.1 / 26.0% | 23.0 / 22.9% |
| Window hidden (`orderOut`) | 26.2 / 23.2 / 22.4% | 21.1 / 20.7% |
| View taken down | 7.2 / 7.6% | 7.2 / 7.3% |

Three things follow, and the first is the important one.

- **Showing the interface roughly triples a meeting's cost.** About 18 points
  of one core on top of a 7.1% floor. That is not a rounding error and it is
  reproducible across five runs.
- **Hiding the window saves almost nothing.** Two to three points. An off-screen
  SwiftUI window keeps evaluating its bodies; only taking the view hierarchy
  down returns the process to the headless floor — which it does exactly,
  which is also the proof that the floor is real and the phases are honest.
- **The update rate is known.** The recogniser published 582, 578 and 583
  events in three consecutive two-minute phases — about 4.8 a second, and
  unaffected by whether anything is on screen. With the capture summary at 2 Hz
  and the elapsed clock at 1 Hz, the interface was asked to update about 7.8
  times a second, so 18 points of a core is roughly 23 ms of CPU per update.

**What was fixed.** Every one of those reads happened inside
`MeetingSetupView`'s own body, so each update invalidated all seven sections of
the form. The three high-frequency readers — the elapsed label, the capture
activity line and the live transcript — now have views of their own. That is
worth about 2.4 points, repeatably: visible fell from a 24.1–26.6% spread to
22.9–23.0%, with the floor unmoved.

**What was not fixed, and is not explained.** The other ~15 points. The
remaining cost is a SwiftUI form re-evaluating at a few hertz, and nothing
measured here says which part of it is expensive. No Time Profiler was run, so
the split between ScribeKit's own view bodies and AppKit/SwiftUI layout is
unattributed, and no further presentation change was made on a guess. The
window is also not the application's own: the harness hosts
`ScribeKitRootView` over the runtime being measured, because the app's window
observes the app's own idle runtime. That idle window exists in every phase and
does no work, but it is a difference from a real session worth stating.

**Behaviour with the window hidden and closed.** Capture, recognition and both
durable writers carried on unchanged through all three phases: buffers
continued at the same rate, `transcript.md` and `audio.m4a` kept growing
across the hidden and closed phases, no second runtime was created, and a
window opened afterwards showed the meeting still running with no finalised
span lost. Closing the window is a presentation act and remained one.

## Retention modes

Ten minutes each, same workload, same sources, one after another. Transcript
output was equivalent across all three (149 finalised spans and about 12 KB at
the nine-minute sample in every mode), so the differences are the writers'.

| Mode | CPU (avg) | Per-window CPU | Audio written | Transcript | Threads after stop |
|---|---|---|---|---|---|
| No audio file | 4.8% | 4.7 / 4.8 / 4.8 | — | 13 503 B | 12 |
| Raw (CAF) | 5.6% | 5.8 / 5.6 / 5.5 | 115 300 096 B | 13 403 B | 11 |
| Compressed (M4A) | 6.7% | 6.7 / 6.6 / 6.7 | 4 910 156 B | 13 359 B | 11 |

What that says:

- Retaining nothing costs about 4.8% of one core. That figure is capture plus
  recognition plus the transcript, and recognition dominates it.
- Raw costs roughly **+0.8 points** over retaining nothing, and grows at about
  11 MB per minute — which is 48 kHz mono float32 written as-is, so the writer
  adds essentially nothing beyond the bytes.
- Compressed costs roughly **+1.9 points** over retaining nothing and **+1.2
  points** over raw, and grows at about 0.47 MB per minute. AAC encoding is the
  most expensive retention option and produces a file about **23× smaller**.
- No mode showed drift across its three windows, and none showed writer
  latency or backpressure: sizes advanced smoothly and no retention failure was
  reported.

The default is compressed. This does not argue against that — a point of a core
on an M1 for a 23× smaller file is a reasonable trade — but it is the real
number, not an assumption.

## Sustained execution

Compressed retention. **No run of an hour completed**: all three attempts ended
in the crash above, at 26, 23 and about 21 minutes. The figures below are what
the runs reached before that, and they agree with each other and with the
ten-minute comparisons.

- **CPU is flat.** 6.9 / 6.9 / 6.9% at five, ten and fifteen minutes in the
  first soak; 7.0 / 7.0 / 7.1% in the second; 7.4% at five, ten, fifteen and
  twenty minutes in the control run. Nothing accumulates that costs time, over
  the stretch that was observed.
- **Memory is bounded.** Resident footprint moved between roughly 78 and 93 MB
  across every run measured, rising and falling rather than climbing: the
  ten-minute comparisons ended at 92.0, 78.8 and 79.3 MB having each passed
  through both ends of that band. This is a sawtooth, not growth proportional
  to meeting length.
- **Thermals stayed nominal.** `ProcessInfo.thermalState` was `.nominal` at
  every sample of every run.
- **Nothing leaks at Stop.** Threads settle from 13–14 while capturing to 11–12
  five seconds after Stop, the meeting reports `completed`, and the runtime
  reports itself no longer running. Observed in the three ten-minute runs,
  which are the ones that reached a normal Stop.

## Pause

Measured across a three-minute pause inside a running meeting. The Interval 15
figures are on the left; Interval 17 repeated the measurement through the
committed harness and is on the right.

| | Active | Paused | Active (I17) | Paused (I17) |
|---|---|---|---|---|
| CPU | 6.9% | **0.4%** | 7.56% | **0.36%** |
| Threads | 14 | 9 | 14 | 12 |
| `transcript.md` | 26 811 B | 26 811 B | 3 971 B | 3 971 B |
| `audio.m4a` | 9 517 363 B | 9 517 363 B | 1 485 074 B | 1 485 074 B |
| Captured media | — | — | 180.2 s | 180.2 s |
| Recognition events | — | — | 880 | 880 |

The second run adds two things the first did not measure. Captured media time
is frozen to the tenth of a second across the pause while wall-clock elapsed
advances from 180.6 s to 361.1 s, which is the two-clock rule holding in a
real run rather than in a test. And the recogniser publishes nothing at all
while paused — the event count does not move — so the 0.36% is not a recogniser
idling quietly, it is a recogniser that has stopped. Resume returned the
meeting to transcribing and the media clock to advancing, reaching 360.4 s by
the end of the run.

Pause does what it says. Capture and recognition stop, both durable artifacts
stop growing to the byte, five threads go away, and what is left is about 6% of
the active cost — the residue of a process holding open files, not a polling
loop. The elapsed clock keeps advancing during the pause, which is correct:
elapsed time is wall-clock and does not stop when capture does. Resume returned
the meeting to transcribing.

The App Nap assertion is deliberately **held** through a pause. Nothing is
being captured then, so it is not buying throughput; it is buying the process's
life. `beginActivity` also opts the process out of sudden termination, and a
pause is exactly when ScribeKit holds an open, unfinalised recording — which,
as Interval 14 established against the real container, is unreadable if the
process dies before it is closed.

## An unexpected capture end, observed at last

Interval 15 looked for a real `didStopWithError` and could not produce one.
Interval 17 got one by accident. The first sixty-minute attempt captured an
application whose windows went away four and a half minutes in, and
ScreenCaptureKit reported it: capture failed with *"Failed to find any
displays or windows to capture"*, the stream stopped, and
`MeetingRuntime.handleCaptureInterruption` ran.

What happened next is the open question Interval 14 raised and Interval 15
could not settle for want of exactly this event. The handler closes the session
through `closeSession()`, whose outcome defaults to `.completed`, so
`session.json` recorded a meeting that lost its capture stream as `completed`.
The durable artifacts themselves were fine — the transcript parsed and carried
its footer, and the 259-second recording opened and matched the captured
duration — but the record describes a failure as a normal end.

Nothing was changed there on the strength of one observation: that interval's
job was measurement, and altering a persisted status enum reaches recovery,
History and the recovery screen. Interval 18 changed it: the same event now
closes the session as `interrupted`, keeping every artifact and its
finalisation exactly as they were. The change was validated deterministically
through the runtime rather than by trying to force ScreenCaptureKit into an
error again — the real event above is what the semantics were chosen from, and
a second one was not manufactured to confirm arithmetic that a test states
better.

## ScreenCaptureKit and a source that quits

Asked directly, with the real framework: capture one application, quit it, and
watch.

TextEdit was captured alone and then quit. It disappeared from
`SCShareableContent.applications` between one five-second sample and the next.
ScreenCaptureKit then:

- delivered **no** stream error,
- called **no** `didStopWithError`,
- produced **no** content-change signal ScribeKit could observe,
- and **kept delivering audio buffers at an unchanged rate** — about 51 per
  second — for the remaining 45 seconds, indistinguishable in cadence from
  before the application existed.

So the answer is that there is no signal. A stream whose only source has quit
stays alive and keeps producing silence, and nothing reaches ScribeKit that
distinguishes that from an application that has simply gone quiet.

ScribeKit does not act on this, on purpose. The only way to infer source death
from what the framework provides is to watch for silence, and silence is not
death — a meeting where nobody is talking looks identical. Inventing that
inference would mean ending meetings that were merely quiet, which is worse
than the gap it would close.

## Interval 18: where the interface's time actually goes

Instruments' Time Profiler, attached to a Release soak of `presentationCost`
on the same M1, 170 seconds per attachment, once with the window visible and
once with the hosting view taken down. The soak's own sampler reported 19.8%
of a core visible and 5.0% with the view down over the same run, and the
profiler's own totals agree (33.2 s of CPU over 170 s visible; 9.8 s with the
view down), so the samples describe the phases the earlier table measured.

Visible, by where the time is, as a share of all sampled CPU in the process:

| Where | Share |
|---|---|
| Under SwiftUI's view-graph update in total | 68.9% |
| — of which layout (`sizeThatFits` down the stack) | 30.4% |
| — of which the live transcript's scroll view (`ScrollViewLayoutComputer`) | 28.3% |
| — of which body evaluation (`ViewBodyAccessor.updateBody`) | 10.5% |
| — of which `ForEach` list application (`DynamicViewList.applyNodes`) | 7.1% |
| — of which the form's own rows (`FormCell.body`, `GroupedSection`) | ~5% |
| AppKit window layout (`layoutSubtreeIfNeeded` off the display cycle) | 17.9% |
| Text layout proper (`StyledTextLayoutEngine`, `StringDrawing`) | ~1.5% |
| ScribeKit's own capture path (`StreamOutput`, converter, transcriber input) | ~3.6% |

Three attributions follow, and the first corrects a guess this document made
before there was a profile.

- **It is not text layout.** Laying out the transcript's glyphs is about a
  point and a half. The cost is *stack and scroll-view sizing*: measuring the
  live transcript's scrolling content, and the form re-measuring around it.
- **Hiding the window changes nothing because nothing stops.** With the view
  taken down, SwiftUI accounts for 2.6% of a much smaller total; with the
  window merely off screen the graph is still attached, still updating and
  still being laid out by AppKit's display cycle. That is the mechanism behind
  the two-to-three points `orderOut` was measured to save.
- **ScribeKit's own code is a small fraction of a visible meeting.** The
  capture path — sample delivery, conversion, the recogniser's input — is
  under four points of the process, and it is what remains when the view is
  gone.

### Two optimisations were measured and neither was kept

Both were tried against the 19.8% visible baseline, in the same twelve-minute
three-phase run, with the view-down floor as a control.

1. **Move the partial hypothesis out of the scrolling list**, so a partial no
   longer reapplies the `ForEach` over every finalised span. Visible rose to
   **29.2%** — nine points *worse*. The fixed-height scroll view is a layout
   barrier: a row that grows inside it re-measures that content and stops,
   while the same row in the form re-measures the form.
2. **Keep it inside the list but give it its own view**, so the section's body
   no longer reads the partial at recognition rate. Visible was **20.9%**
   against a 19.8% baseline and a floor that moved by 0.7 points between runs
   — no improvement, inside the noise.

Both were reverted. The remaining cost is SwiftUI re-measuring a scroll view
whose content changes several times a second, which is what a live transcript
is; nothing narrow and safe was found that removes it, and the policy here is
not to ship an optimisation that no measurement supports. What the profile does
say is where a *design* change would have to act — at the presentation
lifecycle, not inside these views — which is left as evidence rather than
attempted here.

## Interval 18: the RSS drift, measured against the heap

Interval 17 recorded RSS climbing 91.5 → 106.3 MB over sixty minutes and called
it monotonic. A twenty-six-minute headless Release soak with `malloc` heap
snapshots at four minutes and twenty-four minutes says the number was the wrong
instrument:

| At | RSS | Footprint | Malloc heap | Nodes |
|---|---|---|---|---|
| 4 min | 109.5 MB | 110 MB | 55.2 MB | 344,445 |
| 24 min | 101.2 MB | 100 MB | 59.1 MB | 360,705 |

**RSS fell while the heap grew.** Over the same twenty minutes the process's
resident size dropped about eight megabytes and its malloc heap grew 3.9 MB, so
resident size is tracking reclaim rather than retention, and "monotonic" was a
property of one run rather than of the program.

Retained growth, by class, over those twenty minutes:

- One `[(Double, UInt64?)]` array, 512 KB → 2 MB, holding about one element per
  captured buffer. No ScribeKit type has that shape — the largest ScribeKit
  array in the snapshot is `[TranscriptSegment]` — and this is Swift-typed
  framework storage. It is the single biggest grower and it is *inferred*, not
  proven, to be the recogniser's own timeline.
- `[ScribeKit.TranscriptSegment]`, +18 KB: the live transcript's finalised
  spans, one array, growing with the meeting. That is required user-visible
  state, and at roughly 50 KB an hour it is not worth bounding.
- About 2,300 AppKit `HIDEvent`/`NSEvent` objects and their appendices, ~350 KB:
  the test host's own event stream, not a meeting's.
- The remainder is untyped `non-object` malloc (+900 KB) and Objective-C class
  metadata caches.

Nothing here is ScribeKit-owned duration-proportional state that is
unnecessary, so nothing was released or bounded. Fifteen megabytes was not
optimised because the number looked large.

## Interval 19: closing the window stops paying for it

Interval 17 measured that hiding the main window saved almost nothing and that
taking its hosting view down returned the process to the headless floor.
Interval 18 profiled why: about 30% of the process's CPU was SwiftUI layout,
28.3% of it the live transcript's `ScrollViewLayoutComputer`. A closed SwiftUI
`Window` scene keeps its view graph installed, so a closed window was paying
almost exactly what an open one paid.

The main window scene now holds `MainPresentationScene`, which builds
`ScribeKitRootView` only while its window is on screen. Closing the window
releases the interface; opening it builds a new one over the runtime that has
been running throughout.

**Measurement.** Two Release `presentationCost` soaks, three minutes each, one
uninterrupted meeting split into three one-minute phases, capturing Brave
Browser with compressed retention, sampled every twenty seconds. The harness
now hosts `MainPresentationScene` itself, so the middle phase is the shipping
lifecycle rather than the harness reaching into AppKit: `window.close()` is the
only act, and everything that follows from it is production code.

| Phase | Interval 17/18 | Interval 19, run 1 | Interval 19, run 2 |
|---|---|---|---|
| Window visible | 23.0 / 22.9% | 23.9 / 21.7 / 22.4% | 23.4 / 21.3 / 26.3% |
| Window hidden (`orderOut`) | 21.1 / 20.7% | — | — |
| Window closed (detached) | — | 6.7 / 6.3 / 6.7% | 7.9 / 7.2 / 6.8% |
| Window reopened | — | 23.8 / 28.7 / 33.5% | 29.4 / 24.8 / 23.5% |
| View taken down (control) | 7.2 / 7.3% | — | — |

Four things follow.

- **A closed window now costs what no window costs.** 6.3–7.9% against the
  7.2–7.6% floor Interval 17 measured with the hosting view removed by hand.
  The lifecycle reaches the control, which is the whole point of the interval.
- **The hierarchy really is released.** The harness counts the views under the
  window: 148 with it open, 3 with it closed — the shell and its reporter.
  That is printed alongside the CPU figure so a phase that failed to detach
  cannot be read as a phase that detached cheaply.
- **The meeting did not notice.** Buffers, recognised events, `transcript.md`
  and `audio.m4a` continued at the same rate across the detached phase, the
  capturer was never restarted, and the run finished with 30 spans, a footer,
  `completed`, a 180.8 s recording against 180.7 s of captured media and one
  session directory.
- **Reopening costs a rebuild and then costs what it used to.** The sample
  taken at the instant of reopening read 85–100% of one core; the phase around
  it settled to visible cost. The interface is built from nothing, so that
  burst grows with the transcript being rebuilt, and it has not been measured
  after a long meeting.

**Visible cost is unchanged, deliberately.** No transcript view change was
attempted this interval. Interval 18 tried two and both measured worse; the
lever the evidence pointed at was the lifecycle, and that is the only one
pulled. The reopened phase reads a little higher than the visible phase in
run 1 because the transcript is longer by then, which is the same cost, not a
new one.

## Interval 31: History search and transcript find

Search gained a capture-mode filter and a transcript gained Find, so the
keystroke path was measured again. **The budget was set before measuring**,
from the threshold Interval 10 recorded for when an on-disk index would be
justified: a keystroke's search completes within **100 ms** over **200
one-hour meetings**, and finding within one **three-hour** transcript
completes within one 60 Hz frame, **16 ms**. Both are optimised-build budgets.

Same machine as above, with Xcode 27.0 (27A266a); the build was Release with
`ENABLE_TESTABILITY=YES`, run through `HistorySearchPerformanceTests`. The
corpus is synthetic and deterministic — generated from a fixed seed, in
memory — with Interval 10's shape: 200 meetings of 240 spans, alternating App
Audio and Microphone, 48,000 spans and 6.9 MB of recognised text. It measures
matching over the loaded index; loading from disk is unchanged since Interval
10 and was not re-measured. Each figure is the slowest of five runs after a
warm-up.

| Path | Optimised |
|---|---|
| Index built from 200 loaded meetings (once per load) | 32.6 ms |
| Phrase in one meeting, All | 10.3 ms |
| Phrase in one meeting, Microphone filter | 5.5 ms |
| Common word, All | 20.0 ms |
| Common word, App Audio filter | 9.4 ms |
| Title fragment, All | 13.1 ms |
| No match, All | 11.0 ms |
| No query, Microphone filter | 0.06 ms |
| Find in one 720-span transcript, 183 matches, with next and previous | 0.19 ms |

The worst keystroke is 20 ms against a 100 ms budget, and find is two orders
of magnitude inside a frame. A filter halves the work, because meetings it
excludes are skipped before their text is looked at. Nothing was optimised,
and no persistent index was added: nothing measured calls for one.

For comparison only, the same test in a debug build took 52–136 ms per
keystroke and 2 ms for find; Interval 10's debug figure at this size was
100–160 ms.

## Interval 34: History at 200, 1,000 and 2,000 meetings

Issue 42 asked how History holds up as a save folder grows. Interval 31
measured search over 200 meetings held in memory. This measures the whole
screen over folders on disk of 200, 1,000 and 2,000 one-hour meetings:
reading the folder, building the index, searching, typing into the search
field and finding. It compares the code before and after this interval's
changes.

| | |
|---|---|
| Machine | MacBookAir10,1 (Apple M1), 8 cores, 16 GB |
| System | macOS 27.2.1 |
| Toolchain | Xcode 27.2 |
| Build | Release with `ENABLE_TESTABILITY=YES`, through `Tools/HistoryBenchmark/run-benchmark.sh` |
| Before | `6aadceb`: the benchmark and the export changes, none of the History changes |
| After | `9feb504` and `ca8746e`, this interval's final code; they differ only in where the benchmark takes its memory sample |

The corpus is synthetic and deterministic, and `Tools/HistoryBenchmark/README.md`
describes it. It is written through ScribeKit's own formatter into the sandbox
container's temporary directory. Each meeting has 240 spans and a sealed
`session.json`, and every tenth has a review sidecar. The English corpus is
almost entirely ASCII; the French one puts accented characters in most spans.

Each revision ran twice, in turn on one morning: before at 10:08, after at
10:57, before at 11:20 and after at 11:43. The first started once the load
average had stayed low for three minutes, and the others once no build had run
for two minutes. The Mac was not otherwise idle: other work kept an application
running in the iOS Simulator during the first three runs and built
intermittently. Sampled every 15 seconds, the busiest other processes used
between 0.4 and 0.9 of a core on average during each run, and a build was
running in up to a sixth of the samples.

Every figure below is the range of a revision's two runs. The two runs mostly
agree to within a few percent; loading as the screen does, the main-actor
stalls and memory vary more, by up to a third.

Before, the screen read the folder one meeting after another, and built the
index and searched on the main actor. After, it reads the folder on six tasks
on this Mac (one per processor less two). It builds the index and searches off
the main actor, over several documents at once, and abandons a search when the
next keystroke arrives. The after search figures are that concurrent search,
which is what the screen now runs.

A search is the slowest of five runs after a warm-up, and a load or an index
build is the median of three. Typing enters a common word one character every
30 ms and measures until the results are right for the whole word. Memory is
how much the process footprint grew across the loads. For after it comes from
the second run alone, because the first sampled it after three more index
builds.

### English

| | 200 meetings | 1,000 meetings | 2,000 meetings |
|---|---|---|---|
| Read the folder (`HistoryService.load`) | 164–171 ms → 57.3–59.5 ms | 823–843 ms → 283–297 ms | 1.64–1.66 s → 558–564 ms |
| Load as the screen does (`HistoryModel.load`) | 180–189 ms → 67.6–68.0 ms | 1.09–1.14 s → 336–379 ms | 2.24–2.27 s → 700–824 ms |
| Longest main-actor stall during that load | 19.1–19.8 ms → 7.1–10.1 ms | 91.5–93.8 ms → 2.40–6.69 ms | 182 ms → 3.79–5.96 ms |
| Build the index as the screen does | 20.6–20.7 ms → 12.8–14.1 ms | 100–102 ms → 64.0–69.6 ms | 199–200 ms → 132–145 ms |
| Search: rare phrase | 37.1–42.8 ms → 8.78–9.17 ms | 190–199 ms → 42.5 ms | 375–377 ms → 82.2–88.8 ms |
| Search: common word | 43.6–46.4 ms → 11.9–12.0 ms | 225–229 ms → 63.7–63.8 ms | 433–449 ms → 124–144 ms |
| Search: common word, App Audio only | 21.5–22.0 ms → 6.04–6.15 ms | 111–113 ms → 31.5–32.0 ms | 223–224 ms → 63.3–72.8 ms |
| Search: no match | 37.7–38.7 ms → 8.44–8.55 ms | 191–203 ms → 42.5–42.8 ms | 380–384 ms → 87.8–97.2 ms |
| Search: word with an accent | 768–769 ms → 175–179 ms | 3.74–3.81 s → 864–920 ms | 7.44–7.51 s → 1.69–2.02 s |
| Typing a word: longest main-actor stall | 60.2–62.1 ms → 7.97–8.22 ms | 299–304 ms → 3.94–4.24 ms | 608–626 ms → 9.8–11.2 ms |
| Typing a word: until the results are right | 777–778 ms → 307–308 ms | 2.58–2.59 s → 342–347 ms | 4.89–4.94 s → 408–414 ms |
| Find in the last transcript | 0.33–0.35 ms → 0.32 ms | 0.41–0.42 ms → 0.40–0.41 ms | 0.63–0.65 ms → 0.62–0.80 ms |
| Memory held, folder and index | 24–25 MB → 26 MB | 126 MB → 104 MB | 252–276 MB → 226 MB |

### French

| | 200 meetings | 1,000 meetings | 2,000 meetings |
|---|---|---|---|
| Read the folder (`HistoryService.load`) | 172–185 ms → 58.0–63.4 ms | 884–902 ms → 299–307 ms | 1.72–1.85 s → 590–750 ms |
| Load as the screen does (`HistoryModel.load`) | 183–217 ms → 67.2–75.5 ms | 1.13–1.19 s → 341–504 ms | 1.80–2.38 s → 710–971 ms |
| Longest main-actor stall during that load | 6.39–7.19 ms → 2.10–5.27 ms | 25.6–25.7 ms → 4.81–9.13 ms | 49.7–56.6 ms → 2.90–7.97 ms |
| Build the index as the screen does | 4.83–4.98 ms → 8.51–9.27 ms | 24.4–24.5 ms → 44.3–44.7 ms | 49.0–53.6 ms → 88.9–90.8 ms |
| Search: rare phrase | 895–908 ms → 206–241 ms | 4.50–4.53 s → 1.02–1.23 s | 8.84–9.07 s → 2.03–2.48 s |
| Search: common word | 954–966 ms → 230–268 ms | 4.80–4.83 s → 1.10–1.51 s | 9.48–9.65 s → 2.34–2.83 s |
| Search: common word, App Audio only | 479–482 ms → 114–123 ms | 2.40–2.41 s → 572–691 ms | 4.75–4.80 s → 1.25–1.47 s |
| Search: no match | 896–901 ms → 215–229 ms | 4.51–4.53 s → 1.08–1.37 s | 8.74–8.89 s → 2.25–2.89 s |
| Search: word with an accent | 1.41–1.47 s → 352–379 ms | 7.17 s → 1.77–2.18 s | 13.9–14.3 s → 3.71–4.59 s |
| Typing a word: longest main-actor stall | 0.98–1.01 s → 10.2–10.5 ms | 4.84–4.94 s → 11.2–11.3 ms | 9.68–9.78 s → 10.1–15.0 ms |
| Typing a word: until the results are right | 10.9–11.0 s → 532–573 ms | 52.8–53.9 s → 1.47–1.69 s | 105.3–106.8 s → 2.73–3.31 s |
| Find in the last transcript | 4.85–5.12 ms → 4.75–5.39 ms | 4.91–4.95 ms → 4.92–6.49 ms | 5.21–5.93 ms → 5.20–6.53 ms |
| Memory held, folder and index | 2 MB → 3 MB | 29 MB → 29 MB | 121–135 MB → 49 MB |

### On one thread

The same work on one thread, at 2,000 meetings, is unchanged within the runs'
spread. That includes the byte comparison this interval added for pure-ASCII
text, `memchr` and `memcmp` in place of a Swift loop, which made no measurable
difference.

| | Before | After |
|---|---|---|
| English, build the index | 199–200 ms | 190–205 ms |
| English, rare phrase | 375–377 ms | 348–352 ms |
| English, common word | 433–449 ms | 423–437 ms |
| English, word with an accent | 7.44–7.51 s | 7.35–7.45 s |
| French, build the index | 49.0–53.6 ms | 50.4–57.3 ms |
| French, rare phrase | 8.84–9.07 s | 8.84–9.40 s |
| French, common word | 9.48–9.65 s | 9.48–9.62 s |
| French, word with an accent | 13.9–14.3 s | 13.9–14.2 s |

### What changed, and what did not

- **Reading the folder** takes between a third and two fifths of the time at
  every size, because six meetings are read at once.
- **The main actor is no longer held by History's work.** At 2,000 meetings,
  loading held it for up to 182 ms before. Each keystroke held it for up to
  626 ms in English and 9.8 s in French, because the search ran inside the
  keystroke. After, the longest stall in any run was 15 ms.
- **Typing waits for one search, not one per keystroke.** Each keystroke
  abandons the search before it. At 2,000 meetings the results were right
  about 0.1 s after the last keystroke in English, and 2.4–3.0 s after it in
  French.
- **Search is three to five times faster as the screen runs it**, all of it
  from running on several tasks. Anything through French text, or for a word
  with an accent, is still the slowest search: 3.7–4.6 s over 2,000 French
  meetings. A span or a query with a character outside ASCII is compared
  through `String.range(of:options:)`, so that search is still linear in the
  text and only shorter.
- **The index is built off the main actor.** For English the concurrent build
  is also faster. For French it is slower than the one-thread build it
  replaces, 89–91 ms against 49–54 ms at 2,000; why splitting it costs more
  than it saves there was not investigated.
- **Memory did not grow** beyond what varies between runs, and find within
  one transcript is unchanged: under a millisecond in English and about
  5–6.5 ms in French.

### What these figures do not show

- **Synthetic meetings.** Every meeting is generated, and every meeting is one
  hour long. Real folders mix lengths and languages.
- **A warm file cache.** Each corpus is read just after it is written, so its
  files are in the system's cache. A first load after a restart reads them
  from disk and is slower.
- **No rendering.** The figures drive History's model directly. Drawing the
  list is not included.
- **Memory is not the size of a folder in memory.** It is the growth of the
  footprint of a process that had already written and read the corpus once.
  It counts memory the allocator kept from that earlier work, so it understates
  what the folder takes and varies from run to run.
- **Two runs of each revision, on one machine.** That is enough to separate
  the changes above from noise. It is not enough to publish a coefficient.

## Interval 35: search through text outside ASCII

Interval 34 left one slow path in search. A span or a query with a character
outside ASCII was compared through `String.range(of:options:)`, one character
at a time, so searching French text, or for any word with an accent, took
seconds over 2,000 meetings even as the screen ran it. This interval gives each
character of such text a key when the index is built, the one scalar its case
folding composes to, so that text is matched on bytes too, with exactly the
matches, offsets, lengths, ranking and order it had.
`TranscriptSearchEquivalenceTests` holds every path to a frozen copy of
Interval 34's search, and **Search index lifetime** in `CONTEXT.md` says which
characters get a key. These figures compare the screen before and after, with
Interval 34's benchmark and corpus, and measure Interval 34's `memchr` and
`memcmp` matcher again.

| | |
|---|---|
| Machine | MacBookAir10,1 (Apple M1), 8 cores, 16 GB |
| System | macOS 27.2.1 |
| Toolchain | Xcode 27.2 |
| Build | Release with `ENABLE_TESTABILITY=YES`, through `Tools/HistoryBenchmark/run-benchmark.sh` |
| Power | AC power, with Low Power Mode off, in every run |
| Before | `bb72046`, Interval 34's final code, merged to `main` as `c272a61` |
| After | `dda19b9`, this interval's search code |

Each revision ran twice on 24 December: after at 10:48 and 11:17, before at
10:54 and 12:20, around the `memchr` runs below. Another run of the earlier
code, at 11:23, is not used: other work began during its last phase, at 2,000
French meetings — another application, `corespotlightd` and `aned`, then a
build of another project — and its French searches there took up to half as
long again. Each run started once the load average had stayed under 3 for
three minutes with no build running, and from 11:17 also with every other
process together under one core. Sampled every 15 seconds, and every 5 from
11:17, other processes used 0.54 and 0.72 of a core on average during the two
runs of the earlier code, and no build ran during any run that is used.

The benchmark brings load of its own. Spotlight indexed each corpus as it was
written, and its processes used two to three and a half cores for up to a
minute after each write. A run of the earlier code spends most of its quarter
of an hour in searches that take seconds, after that indexing has finished. A
run of the after code lasts under a minute, so the indexing covered most of
it: other processes averaged 2.4 and 2.7 cores during the two. The after
figures were taken beside that work.

Runs taken two days earlier are not used: the earlier code's run was taken on
battery in Low Power Mode, and a restart lost their logs.

Every figure below is the range of a revision's two runs, measured as in
Interval 34: a search is the slowest of five runs after a warm-up, a load or
an index build is the median of three, and typing enters a common word one
character every 30 ms. Both revisions have the concurrent search, so the
search figures in the first two tables are the ones the screen runs; the third
gives the same work on one thread. Every search listed the same number of
meetings before and after, at every size, and every find the same number of
matches.

### English

| | 200 meetings | 1,000 meetings | 2,000 meetings |
|---|---|---|---|
| Read the folder (`HistoryService.load`) | 55.6–56.6 ms → 55.4 ms | 277–283 ms → 276 ms | 559 ms → 555–639 ms |
| Load as the screen does (`HistoryModel.load`) | 67.1–68.0 ms → 64.5 ms | 336 ms → 322–325 ms | 670–674 ms → 647–654 ms |
| Longest main-actor stall during that load | 3.86–6.32 ms → 3.65–10.0 ms | 8.09–10.0 ms → 5.95–8.03 ms | 6.29–7.60 ms → 8.65–10.1 ms |
| Build the index as the screen does | 13.2–13.7 ms → 11.8–12.0 ms | 63.1–66.2 ms → 57.5–57.8 ms | 122–131 ms → 116–134 ms |
| Search: rare phrase | 8.60–8.84 ms → 3.01–3.03 ms | 42.3–42.4 ms → 14.3–14.4 ms | 83.8–84.0 ms → 30.5–31.1 ms |
| Search: common word | 11.9–12.0 ms → 6.13–6.18 ms | 62.9–63.1 ms → 34.2–35.0 ms | 125–126 ms → 69.6–70.1 ms |
| Search: common word, App Audio only | 6.09–6.11 ms → 3.00–3.01 ms | 31.1–31.2 ms → 16.7–17.2 ms | 63.3–63.7 ms → 34.1–34.5 ms |
| Search: no match | 8.50–9.41 ms → 3.04–3.14 ms | 42.9–43.1 ms → 15.5–15.8 ms | 84.5–85.0 ms → 31.1–31.7 ms |
| Search: word with an accent | 175–179 ms → 3.57 ms | 854–869 ms → 19.7–20.7 ms | 1.69–1.71 s → 39.9 ms |
| Typing a word: longest main-actor stall | 8.10–8.23 ms → 2.53–3.72 ms | 2.10–7.96 ms → 2.15–10.1 ms | 3.90–5.93 ms → 5.95–7.43 ms |
| Typing a word: until the results are right | 309 ms → 308–310 ms | 342–343 ms → 312–314 ms | 406–421 ms → 347–349 ms |
| Find in the last transcript | 0.32–0.33 ms → 0.08 ms | 0.40–0.43 ms → 0.26 ms | 0.62–0.64 ms → 0.48 ms |
| Memory held, folder and index | 26–27 MB → 38–39 MB | 104–105 MB → 126 MB | 226–227 MB → 195–196 MB |

### French

| | 200 meetings | 1,000 meetings | 2,000 meetings |
|---|---|---|---|
| Read the folder (`HistoryService.load`) | 57.8–58.5 ms → 56.8–57.1 ms | 294–298 ms → 291 ms | 591–596 ms → 582–589 ms |
| Load as the screen does (`HistoryModel.load`) | 67.3–67.5 ms → 79.4–79.9 ms | 339–344 ms → 399–402 ms | 703–704 ms → 799–810 ms |
| Longest main-actor stall during that load | 3.29–5.15 ms → 2.08–5.08 ms | 8.13 ms → 5.98–10.8 ms | 5.92–8.46 ms → 5.94–9.70 ms |
| Build the index as the screen does | 8.66–8.69 ms → 23.9–24.4 ms | 44.2 ms → 125 ms | 88.4–88.9 ms → 246–249 ms |
| Search: rare phrase | 207–217 ms → 3.11–3.21 ms | 1.00–1.08 s → 16.0 ms | 2.02–2.10 s → 31.8–32.1 ms |
| Search: common word | 223–228 ms → 6.58–6.61 ms | 1.10–1.13 s → 36.9–37.0 ms | 2.30–2.34 s → 76.1–78.4 ms |
| Search: common word, App Audio only | 114–122 ms → 3.22–3.28 ms | 550–552 ms → 18.0–18.2 ms | 1.19–1.20 s → 37.1–37.3 ms |
| Search: no match | 212–218 ms → 3.19–3.29 ms | 1.07–1.08 s → 15.7–16.0 ms | 2.21–2.25 s → 32.5–33.2 ms |
| Search: word with an accent | 333–338 ms → 7.39–7.48 ms | 1.73–1.75 s → 40.6–45.8 ms | 3.63–3.66 s → 83.4–86.2 ms |
| Typing a word: longest main-actor stall | 9.38–11.2 ms → 3.14–3.32 ms | 11.0–11.6 ms → 3.89–4.21 ms | 10.5–11.0 ms → 2.10–3.61 ms |
| Typing a word: until the results are right | 537–538 ms → 337 ms | 1.45–1.46 s → 348 ms | 2.66–2.72 s → 385–386 ms |
| Find in the last transcript | 4.74–4.95 ms → 0.09 ms | 4.90–5.48 ms → 0.27 ms | 5.80–5.93 ms → 0.50 ms |
| Memory held, folder and index | 3 MB → 3 MB | 29 MB → 41 MB | 49 MB → 66–67 MB |

### On one thread

The same work on one thread, at 2,000 meetings.

| | Before | After |
|---|---|---|
| English, build the index | 190–191 ms | 198–203 ms |
| English, rare phrase | 340–344 ms | 30.1–33.3 ms |
| English, common word | 424–425 ms | 114 ms |
| English, word with an accent | 7.35–7.39 s | 50.6–51.3 ms |
| French, build the index | 48.6–48.7 ms | 274–275 ms |
| French, rare phrase | 8.84–8.85 s | 56.2–57.0 ms |
| French, common word | 9.47–9.49 s | 129–132 ms |
| French, word with an accent | 13.8–14.0 s | 162 ms |

### `memchr` and `memcmp`, measured again

Interval 34 found that finding folded bytes with `memchr` and `memcmp`, in
place of a Swift loop, made no measurable difference, and kept it as no
slower. Keys are found the same way, so it was measured again at 2,000
meetings: the after code ran twice as it is and twice with the loop put back,
alternately, at 11:51, 12:00, 12:06 and 12:12, on the same terms as the runs
above, with Spotlight indexing through each as through the after runs.

| 2,000 meetings | `memchr` and `memcmp` | Plain loop |
|---|---|---|
| English, rare phrase | 30.0–30.9 ms | 36.8 ms |
| English, common word | 69.6 ms | 77.8–82.9 ms |
| English, no match | 30.7–31.4 ms | 39.5–40.9 ms |
| English, word with an accent | 39.6–39.7 ms | 51.4–52.0 ms |
| English, title fragment | 35.1 ms | 39.5–43.4 ms |
| English, rare phrase, one thread | 29.2–29.5 ms | 53.6–54.1 ms |
| English, no match, one thread | 34.1–35.1 ms | 61.3–62.7 ms |
| English, title fragment, one thread | 89.7–91.5 ms | 88.5–91.7 ms |
| French, rare phrase | 31.5–31.9 ms | 48.0–48.9 ms |
| French, common word | 75.5–77.6 ms | 94.1–95.6 ms |
| French, no match | 32.5–32.7 ms | 48.6–50.0 ms |
| French, word with an accent | 82.3 ms | 95.9–96.0 ms |
| French, title fragment | 40.0–40.2 ms | 50.4–51.1 ms |
| French, rare phrase, one thread | 56.2–58.1 ms | 73.5–74.5 ms |
| French, no match, one thread | 32.6–32.7 ms | 67.1–68.1 ms |
| French, title fragment, one thread | 108–113 ms | 102–103 ms |

It now makes a difference, and is kept. As the screen runs them, searches took
10–36% less time with it. On one thread, a search for a word that occurs
nowhere took about half the time, in either language, and so did the English
rare phrase. It gained nothing for the title fragment on one thread, and that
search in French took 5–11% longer with it. In Interval 34 the spans compared
through `String.range(of:options:)` — every French span, and every English
span with an accented name — took most of each search's time, which would have
hidden a difference of this size.

### What changed, and what did not

- **French text is searched about as fast as English.** At 2,000 meetings, as
  the screen runs them, French searches without a capture filter took 32–86 ms
  where they took 2.0–3.7 s, and the same searches in English took 30–70 ms.
  On one thread, French searches took 30–162 ms against 4.4–14.0 s, 70 to 270
  times faster.
- **A word with an accent is found about as fast as a word without one.** As
  the screen runs them, `été` took 83.4–86.2 ms over French meetings and
  `josé` 39.9 ms over English ones, against 3.63–3.66 s and 1.69–1.71 s:
  before, such a query sent every span through `String.range(of:options:)`.
- **English searches are faster too.** About one English span in twenty-five
  has an accented name, and before, those spans were compared one character at
  a time for every query; on one thread they took most of an English search's
  time. A rare phrase took 30.1–33.3 ms on one thread, against 340–344 ms, and
  30.5–31.1 ms as the screen runs it, against 83.8–84.0 ms.
- **English loads changed by a few per cent at most.** At 2,000 meetings,
  reading the folder took 555–639 ms against 559 ms, loading it as the screen
  does 647–654 ms against 670–674 ms, and the screen's index build 116–134 ms
  against 122–131 ms. On one thread the build took 198–203 ms against
  190–191 ms, for the keys of the spans with an accented name.
- **Typing settles within 50 ms of the last keystroke, in either language.** At
  2,000 meetings French results were right 44.9–48.5 ms after it, against
  2.31–2.38 s, and English results 39.4–39.7 ms after it, against 96–111 ms.
  In the after runs the main actor was held for at most 11 ms while loading or
  typing.
- **Finding within a French transcript** takes under a millisecond, against
  4.7–5.9 ms.
- **Building the index costs more for French, so a French load is slower.**
  Each French span now gets keys, as each ASCII span already got folded bytes,
  so the build does for French what it does for English: 274–275 ms on one
  thread at 2,000 meetings, against 48.6–48.7 ms, and 246–249 ms as the screen
  builds it, against 88.4–88.9 ms. Loading 2,000 French meetings as the screen
  does took 799–810 ms, against 703–704 ms. For French the screen's concurrent
  build gains little over one thread, as Interval 34 found when it was slower;
  for English it takes about three fifths of the one-thread time. A scratch
  program that built the same keys for as much synthetic French text, in 24
  parts on six tasks, took about a quarter of its one-thread time, so the work
  itself seems to divide; it ran once, on a machine still busy after a
  restart, so that is a rough figure. Why the build does not divide inside the
  application was not found.
- **Memory.** The index now holds keys for French text, about as many bytes as
  the text, some 82 MB for 2,000 meetings, where before it held nothing for a
  span outside ASCII; for English it adds keys for about one span in
  twenty-five. The footprint figure rose for French, from 49 MB to 66–67 MB,
  and fell for English, from 226–227 MB to 195–196 MB. It counts memory the
  allocator kept from earlier work, as Interval 34 notes, and understates this
  growth.
- **What is still compared one character at a time.** A span or a query with a
  character that has no key: `ß` and `ẞ`, a ligature such as `ﬁ`, `ŉ`, `İ`,
  Cherokee, a mark that composes with nothing, an emoji sequence or a flag, or
  a CRLF. German text, where `ß` is common, has such spans; neither corpus has
  any.

### What these figures do not show

- **The same limits as Interval 34's.** Synthetic one-hour meetings, a warm
  file cache, no rendering, and a memory figure that understates what the
  folder takes.
- **One kind of text outside ASCII.** The French corpus uses precomposed
  letters and the typographic apostrophe, which are read where they lie. Text
  with combining marks is read one character at a time when the index is
  built, and text with a character that has no key is compared through
  `String.range(of:options:)` at search time; neither corpus has any, so
  neither cost is measured here.
- **The load the benchmark brings.** Spotlight indexed each corpus as it was
  written, and the after runs were measured beside it.
- **Two runs of each revision, on one machine.** Enough to tell the changes
  above from the difference between runs; a difference of a few per cent, such
  as in the English loads, may be noise.

## What this does not show

- **Most of what the interface costs is unattributed.** The measurement exists
  and is reproducible; the explanation covers about 2.4 points of 18. What the
  other fifteen are spent on is not known, and nothing here should be read as
  saying SwiftUI is or is not at fault.
- **No Instruments profiling was run.** No Time Profiler, Allocations, Leaks or
  energy trace. The crash was diagnosed from the system's own crash reports;
  the CPU and memory figures are process-level sampling. Where recognition
  spends its time inside Apple's framework was not attributed, and neither is
  the interface's remaining cost or the hour-long footprint drift.
- **The interface measured is not the application's own window.** The harness
  hosts the application's own scene content — `MainPresentationScene` since
  Interval 19 — over the runtime it is measuring, in a window it creates
  itself; the application's own window observes the application's own runtime,
  which is idle in that process. The comparison between phases is sound because
  the difference is isolated, but it is not a recording of a user's session.
- **The Interval 19 phases are one minute each.** Long enough for three
  twenty-second samples that agree with each other and short enough to repeat,
  but shorter than the five-minute phases Interval 17 used. The detached
  figures are the ones that matter and they are flat; the reopened ones carry
  the rebuild's tail.
- **Sample content is substituted, not captured.** Speech reached the pipeline
  through the real stream's buffers but was synthesised rather than played by a
  captured application, for the reason given in [Method](#method). Timing and
  format are real; provenance is not.
- **One machine, one locale**, and the hour-long run happened once.
- **One machine, one locale, short comparisons.** Ten minutes per retention
  mode on one M1 laptop. Enough to see that AAC costs more than raw and that
  neither drifts; not enough to publish a coefficient.
- **Energy was not measured directly.** The App Nap assertion's lifetime is
  reasoned about and tested at the seam, not observed through a power trace.
