# Passage Timing

`.scribekit/timing.json`, beside `session.json`. Schema-versioned from its first
release and probed for its version before anything else is interpreted.

## What it holds

The session's identity and one entry per passage written to the transcript,
carrying:

- that passage's **position in the document** (its index),
- `startSeconds` and `endSeconds`: where the recogniser placed the passage in
  the meeting's captured audio, in seconds from the first captured frame.

```json
{
  "schemaVersion" : 1,
  "sessionID" : "6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E",
  "spans" : [
    {
      "endSeconds" : 3.12,
      "spanIndex" : 0,
      "startSeconds" : 0.48
    }
  ]
}
```

The times are the segment's own offsets, copied as they were reported and
written in the shortest form that reads back as the same number. They are never
rounded, never worked out from the transcript's `**10:42:13 AM**` clock times,
and never adjusted to make one passage meet the next: a gap or an overlap
between passages is kept as the recogniser reported it.

It holds **no transcript text**. The words are read back from `transcript.md`
by index, so the sidecar cannot become a second copy of the transcript.

The index is exact rather than approximate: an entry is recorded only after the
passage has actually reached the file, and numbered by how many passages were
written before it — which is the index the transcript reader gives that passage
when the file is read back. Gap, pause and interruption remarks are not
passages and take no index.

## Which clock

Captured media time: the clock the retained recording is on, so offset *t* is
second *t* of the recording. Time spent paused is not counted, and passages
after an automatic recogniser restart continue on the meeting's timeline rather
than starting again at zero. See [Two-clock Timeline](../internals/two-clock-timeline.md).

The transcript's clock times are on the other clock — wall-clock time, stated
to the second, with no end — and no passage time is ever derived from them.

## When it is written

Once, when the meeting closes: after the transcript has been flushed and
closed, beside `review.json`, and before the session record is updated. It is
never rewritten. Reading a meeting back, exporting it or failing to use the
times leaves it byte-identical.

Writing it is **best effort by design**: a failure does not fail the meeting,
because a transcript and a recording that both closed cleanly are not thrown
away over a file that only makes a later convenience possible. Nothing about it
but the outcome is logged.

A meeting has no `timing.json` when:

- it was recorded before ScribeKit kept passage times;
- it never closed in ScribeKit — a crash, a force quit, a power loss. Recovery
  closes such a meeting without creating one;
- the file could not be written when the meeting closed.

Such a meeting is listed, searched, reviewed and exported exactly as before.
Only subtitles are unavailable, and a JSON export says why it carries no times.

## How it is used

The times are read only to
[export a transcript](../using/history-and-search.md#exporting-a-transcript) as
SubRip, WebVTT or JSON, and to decide whether subtitles can be offered for a
meeting. Before any of them is used, every check below must hold. The first
that does not is the reason given; subtitles are then refused and nothing is
written, and JSON is written without times.

| Check | Otherwise |
| --- | --- |
| The meeting has finished | Refused: still open |
| `timing.json` is there and can be read | Refused: not recorded, or unreadable |
| It is a record this version understands | Refused: damaged, or from a newer version |
| The transcript is verified against its checksum, from the bytes being exported | Refused: changed, or cannot be verified |
| It names this meeting | Refused: recorded for another meeting |
| It times exactly the transcript's passages, each once | Refused: a different count, a passage timed twice, or one not timed |
| The transcript has at least one passage | Refused: nothing to time |
| Every time is a finite, non-negative number | Refused: an invalid time |
| Every passage ends after it starts, to the millisecond | Refused: a passage with no duration |
| No passage starts before the one before it | Refused: passages out of order |

A changed transcript is refused even when the times look fine, because its
passages may no longer be the ones the times were recorded for, and an
unverified one is refused because that cannot be ruled out.

Subtitles state each time rounded to the nearest millisecond, the only change
ever made to one. JSON carries the seconds exactly as they were recorded.

## Where it is inexact, honestly

- **The times are the recogniser's placement of the words.** They say where
  Apple's recogniser put a passage in the audio it was given; ScribeKit does not
  separately measure where speech began and ended.
- **They inherit the media clock's own inexactness.** A buffer whose conversion
  to the recogniser's format failed would slide the recogniser's offsets away
  from the recording by the audio it lost. No conversion has been observed to
  fail. See
  [Two-clock Timeline](../internals/two-clock-timeline.md#where-it-is-inexact-honestly).
- **After an automatic recogniser restart, passages can run late.** The
  restarted run's offsets are anchored to the captured media clock as read
  once the restart has completed, so audio the new run had already received by
  then is counted twice and the passages after the restart are placed late by
  it. The interval is short and has not been measured.
- **A time the recogniser does not state as a number is recorded as the start
  of its run.** A passage's end is its start plus its length, so when either is
  not a number the end is not one either, and the passage ends no later than
  it starts: the checks above always refuse it.
- **Subtitles follow the recording, not the clock.** They count from the first
  captured frame and leave out time spent paused, so they line up with the
  meeting's retained recording. Another recording of the same meeting, started
  at a different moment or kept running through a pause, does not line up
  without an offset.

See [Exporting a transcript](../using/history-and-search.md#exporting-a-transcript).
