# Derived Metadata

`.scribekit/derived.json`, beside `session.json` and `review.json`. Schema
versioned from its first release and probed for its version before anything
else is interpreted. This build reads versions 1 and 2.

This is the only file ScribeKit writes on your behalf after a meeting has
closed, and it is the only one on the writable side of the
[source/derived boundary](../internals/session-artifacts.md).

## Fields

| Field | Meaning |
| --- | --- |
| `schemaVersion` | Probed before anything else is interpreted. |
| `sessionID` | The meeting this state belongs to. |
| `revision` | What the editor loaded, used to refuse a conflicting write. |
| `notes` | Your Markdown source, verbatim. |
| `reviewedSpanIndexes` | Which flagged passages you marked, sorted and deduplicated. |
| `updatedAt` | ISO-8601. |
| `displayName` | Version 2. The name you gave the meeting; absent when you gave none. |
| `pinned` | Version 2. `true` when you pinned the meeting; absent otherwise. |

And nothing else. No transcript text, no confidence, no review reasons, no
audio metadata, no source names: all of that stays in the artifacts that own
it, and this file holds only what you decided. A name is your label for the
meeting; it never replaces the recorded title in `session.json`, the
transcript's heading or the folder's name.

## Versions 1 and 2

Version 2 adds `displayName` and `pinned`. A record that uses neither is still
written as version 1, key for key what ScribeKit 0.2.0 wrote, so a meeting you
have not renamed or pinned stays readable by 0.2.0. A record that uses either
is version 2, which 0.2.0 refuses — it shows that meeting's notes as written by
a newer version and leaves the file untouched, as it does for any version it
does not know. Removing the name and the pin writes version 1 again.

A name is kept with its wording intact. Only whitespace is tidied: runs of
spaces, tabs and line breaks become one space and the ends are trimmed, and a
name that is only whitespace is no name. Because marks are stored sorted
and deduplicated and dates are ISO-8601, the same state always serialises to
the same bytes.

## Identity by position

A mark is identified by `spanIndex` — the position `review.json` already
numbers a candidate by, and the same index the transcript reader gives that
span. Nothing is identified by wording.

A mark whose index no longer names a candidate resolves to nothing. It is never
shown against another passage, and it is **left in the file** rather than
discarded: a sidecar that has outlived a review record is not a licence to throw
away what the user marked.

## Four refusals

Each of these leaves the file exactly as it is, disables notes and marks for
that meeting, and never overwrites anything:

1. Bytes that are not a record.
2. A schema version this build does not know.
3. A `sessionID` naming another meeting.
4. A `revision` that is not the one the editor loaded.

None of it is load-bearing. A meeting whose derived state cannot be read still
lists, opens, previews, searches and plays exactly as it would otherwise, and
History reports no problem for it — the detail pane says what was found and
what ScribeKit refused to do about it.

## Writes

Writes are atomic, so there is no partial `derived.json`. A reviewed mark, a
name and a pin are written as they are made; notes are written when you press
Save — no debounce, no timer, no write per keystroke. Every write starts from
what is on disk and changes only its own part: marking a passage, renaming or
pinning writes the notes already on disk, not the draft, and saving notes
carries the marks, the name and the pin already on disk through unchanged.
"Saved" is only ever said after a write returned.

History reads the name and pin of every meeting when it loads the folder. A
sidecar that is damaged, from a newer ScribeKit or naming another meeting
gives that meeting no name and no pin in the list, and is reported in its
details as above.

See [Meeting Notes](../using/meeting-notes.md).
