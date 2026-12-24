# History & Search

The History screen lists the meetings in your save folder — completed, failed,
interrupted, and the one running right now — newest first, with any meeting
you pinned at the top.

Each row leads with the meeting's name — the title it was recorded under, or a
name you gave it — with its date and capture mode below.
A row states its status only when the meeting did not end normally —
**Interrupted**, **Failed**, **In Progress** or **Legacy** — so those stand out
in a long list. Selecting one shows its details — status, times, sources,
recognition language, transcript size and whether a recording is beside it —
with Review, notes and a preview of its transcript, and reveals the transcript
or the recording in the Finder, opens the transcript in whichever application
you use for Markdown, or exports a copy of it.

## Search

![History searched for "release": each result quotes the matching words in context, and the find field steps through the matches in one transcript.](../images/history-find.png)

Search is plain, case-insensitive substring matching over meeting titles —
both a name you gave a meeting and the title it was recorded under —
recognised speech, captured application and microphone names, and the name of
each meeting's capture mode — `App Audio` or `Microphone`. A match in speech
shows a short excerpt of the passage, verbatim, with the match highlighted and
emphasised, and the transcript timestamp it came from.

Spaces are forgiving and punctuation is literal. Leading and trailing spaces
are ignored, several spaces match one, and a phrase that happens to be wrapped
onto two lines in the file still matches. Punctuation is matched as typed:
`deploy` finds `deployment,`, while `deployment?` finds only a question.

It is deterministic text matching, not semantic or AI search: no embeddings, no
vector database, no cloud service, and no index file written anywhere near your
transcripts. Consequently there is no fuzzy matching, no stemming and no
synonyms — a search for `closures` does not find `closure`, a misheard word is
found only by searching for what the recogniser actually wrote, and a phrase
split across two finalised spans is not matched.

Search does not match ScribeKit's own writing in a transcript — the header,
minute headings, gap markers, the interruption notice and the footer — so a
query for `Transcription gap` finds nothing. Titles and source names are
searched as metadata.

## Filtering by source

Under the search field, **All / App Audio / Microphone** narrows the list to
meetings from one capture mode. The filter and the search combine — `deployment`
with **Microphone** lists only Microphone meetings that mention it — and each is
kept when the other changes: clearing the search keeps the filter. The footer
counts what is shown, such as `3 of 41`.

Meetings from before Microphone transcription existed, including every v0.1.0
meeting, have no capture mode in their record; ScribeKit could capture only
application audio then, so they are listed as App Audio. A transcript with no
session record at all has no known mode and appears only under **All**.

There is no date filter. Sorting by date, newest or oldest first, and search
cover finding a recent or a specific meeting without a second set of controls.

## Naming, pinning and sorting

**Rename…** (⇧⌘R) gives a meeting a name of your own, and **Pin** (⇧⌘P) keeps
it at the top of the list. Both are among a meeting's actions, in the File
menu for the selected meeting, and on a secondary click on any row.

A name is a label, not an edit. It is kept in `.scribekit/derived.json` beside
the transcript, with your notes; the title in `session.json`, the transcript's
own heading and the folder's name keep the title the meeting was recorded
under, and the details show that title under the name — *Recorded as “Weekly
sync”*. Search finds a renamed meeting by either. **Use Recorded Title** in the
rename sheet, or typing the recorded title, removes the name. A meeting with no
ScribeKit session record has no identity to keep a name or pin beside, so
neither is offered for it.

The **Sort** menu in the list's footer orders the list **Newest First** (the
default), **Oldest First**, by **Title** (the name shown, in Finder's order, so
`Item 2` comes before `Item 10`) or **Longest First**; a meeting with no
recorded length comes last rather than being given one. Pinned meetings come
first in every order. While a search is on screen the menu is unavailable:
results are listed by how well they match, and a pin does not move a result.
The order is remembered between launches as an application preference, not in
your save folder.

If a name or pin cannot be saved — the folder is read-only, or the meeting's
`derived.json` is damaged or from a newer ScribeKit — an alert says why and
nothing is changed, on screen or on disk.

## Finding within a transcript

A meeting's details have a find field pinned at the top, which stays in view
while the transcript preview below scrolls. Type a phrase to see how many times it occurs; press Return or ⌘G for the next
match and ⇧⌘G for the previous one — both wrap around — and Escape to clear.
The current match is drawn in the system's find highlight and in bold, other
matches are tinted, and the preview scrolls to the current one.

The preview shows up to 50 passages at a time and moves to wherever the
current match is, so a match three hours into a meeting is reached without
laying out the whole transcript. In **Review**, **Show in Transcript** moves the
preview to a flagged passage the same way.

A secondary click on a passage's time in the preview offers **Copy Passage**
and **Copy Passage with Time**, which copy its words exactly as the transcript
has them, the second after the time it was said. VoiceOver offers Copy Passage
as an action on the passage. The words themselves can be selected, so a
secondary click on them offers the usual text menu instead, with **Copy** for
part of a passage.

Finding reads the text History already loaded and changes nothing: the
highlight is drawn over the words, `transcript.md` is not opened, and nothing
is written. Transcription gaps and interruption notices are not yet a find
target — they are ScribeKit's structural remarks rather than speech, and the
preview does not show them.

## Exporting a transcript

**Export…** beside *Open Transcript* saves a copy of the meeting's
`transcript.md` wherever you choose in a standard save panel, offered under the
meeting folder's own name. The copy is the file byte for byte: Markdown,
Unicode, line endings and timestamps arrive exactly as they are in the
transcript, with nothing summarised, cleaned up or re-encoded on the way. That
exact copy is the Markdown export, and it stays the default.

A finished meeting can also be exported in another format. The save panel has
a **Format** menu beneath it, with **Markdown (Exact Copy)** chosen to begin
with, so pressing Return saves the exact copy as before. Choosing another
format changes the type of file the panel saves, and the extension of its name
with it. SubRip and WebVTT are dimmed for a meeting that cannot be exported as
subtitles, and the panel says why before you choose where to save. Plain Text
and JSON are always offered.

| Format | Extension | What it holds |
| --- | --- | --- |
| Markdown (exact copy) | `.md` | `transcript.md`, byte for byte |
| Plain text | `.txt` | The title, the header's facts as `Key: Value` lines, then each passage: its time as the transcript states it, and its words |
| JSON | `.json` | The recorded facts — title, identity, start and end, capture mode, sources, language — the transcript's integrity verdict, and each passage's index, clock time, minute heading and words, with its recorded start and end when those pass every check |
| SubRip | `.srt` | One subtitle per passage, timed by its recorded start and end |
| WebVTT | `.vtt` | The same, as WebVTT |

- Every format is made from one read of the transcript — the read its
  integrity verdict comes from — and a passage's words are never reflowed,
  trimmed, corrected or summarised. Plain text and JSON carry the header and
  the passages; gap, pause and interruption remarks and the closing block stay
  in the Markdown. Subtitles change only what their formats cannot hold: a
  carriage return becomes a line feed, a blank line inside a passage is left
  out because it would end the subtitle there, and WebVTT writes `&`, `<` and
  `>` as `&amp;`, `&lt;` and `&gt;`.
- A name you gave the meeting yourself is written in plain text and JSON
  labelled as yours, beside the recorded title and never in its place.
- **Subtitles are timed only by what was measured.** They are possible only for
  a meeting that recorded each passage's start and end in its captured audio
  when it closed — see [Passage Timing](../reference/passage-timing.md) — and
  whose transcript is verified as the file ScribeKit closed. No time is ever
  worked out from the transcript's clock times, filled in, padded or guessed:
  when the recorded times are missing, damaged, for another meeting or no
  longer match the transcript's passages, subtitles are refused with the
  reason, and nothing is written. Meetings recorded before ScribeKit kept
  passage times have none. A JSON export of such a meeting is still written,
  without times, and says why.
- Subtitle times are the recorded seconds rounded to the millisecond. They
  count from the first captured frame and leave out time spent paused, so they
  line up with the meeting's retained recording rather than with the clock.
- A transcript that is not laid out the way ScribeKit writes one can only be
  exported as an exact copy: another format chosen for it is refused, with the
  reason, and nothing is written.
- Every format is written the same way. The file is first written to a private
  staging folder on the destination's disk, flushed, read back and compared
  with what was meant to be written, and only then moved into place in one
  step, where it is read back and compared once more. An export that does not
  match is never left to be mistaken for the real thing.
- A file you agreed to replace is exchanged for the export in one step, and
  exchanged back if the export then fails its check or cannot be read back, so
  it is put back as it was. The replacement keeps the earlier file's
  permissions, so a file only you could read stays that way. Two cases are
  narrower. Some disks cannot exchange two files in one step; on one of those
  the earlier file is replaced outright, so an export that then fails its
  check leaves neither, and the message says so. And if an earlier file cannot
  be put back, ScribeKit keeps it rather than deleting it, and the message says
  where it is.
- The save panel asks before replacing an existing file. ScribeKit refuses the
  meeting's own transcript as a destination, and anywhere inside a meeting
  folder — a symbolic link there included, even one that points elsewhere —
  so an export can never add to or replace a meeting's own files. A copy
  directly in the save folder, beside the meeting folders, is allowed.
- A meeting that is still being written cannot be exported until it finishes.
  A transcript that has gone missing or cannot be read is reported, and
  nothing is written. So is a full disk, a location ScribeKit may not write
  to, a read-only disk, a locked file, or a file that appeared after you chose
  the location.
- The result appears under the actions and is announced to VoiceOver: what was
  written — an exact copy, or what was made from the transcript and whether
  passage times were left out — and where, with **Show in Finder**; or why
  nothing was written. **Try Again…** offers the same name and format. The
  button is in the Tab order with the other file actions.

Export is local. The file goes only to the place you chose; ScribeKit does not
upload it, share it with another service or log anything about it but its
format, its length and the outcome. There is deliberately no Share menu,
because its destinations — Mail, Messages, AirDrop — send the file off the Mac;
share the exported file from the Finder if that is what you want.

## Transcript integrity

When a meeting closes, ScribeKit records a SHA-256 checksum of its finished
`transcript.md` in the meeting's [session record](../reference/session-metadata.md#transcript-seal).
History compares the transcript with it every time it reads the folder, and the
meeting's Details state the result:

- **Verified** — the transcript is byte for byte the file ScribeKit wrote when
  the meeting closed.
- **Not verified** — there is no checksum to compare with. This is the ordinary
  state of every meeting recorded before checksums existed (v0.1.0, v0.2.0 and
  earlier), of a meeting that is still running, and of one ScribeKit stopped
  during; it does not mean anything is wrong and is stated quietly.
- **Changed since ScribeKit closed it** — the transcript's bytes differ from the
  checksum, with both lengths stated, so a file that has become shorter reads
  differently from one that was edited. The meeting is still listed, previewed,
  searched, opened and exported; export warns that the copy is the file as it
  is now.

A transcript that is not in the folder at all, or cannot be read, is listed
under *Could Not Be Read* as before.

What it does and does not guarantee: the check detects any change to the
file's bytes after ScribeKit closed it — truncation, an edit, a re-save that
only changed line endings. It is not tamper-proofing: the checksum sits in an
ordinary JSON file beside the transcript, so someone who edits both can make a
changed transcript verify. It says nothing about whether the recogniser heard
the meeting correctly, and nothing about a meeting that never closed. ScribeKit
never repairs or rewrites a changed transcript, and never updates the checksum
to agree with it.

## History never writes

Listing, previewing, refreshing and searching leave every transcript,
recording, session record and review sidecar byte-identical, including their
modification dates. The boundary is a type: the protocol History reads through
has no method that creates, replaces, appends to or deletes anything.

- A meeting whose session record is damaged, missing or written by a newer
  ScribeKit is reported as such and left exactly as it is, and never stops the
  rest of the folder from listing.
- A directory holding a ScribeKit transcript with no session record — written
  before session records existed — is listed as a legacy meeting with only the
  facts its transcript actually states. Markdown ScribeKit did not write is not
  listed as a meeting.
- A meeting that is running shows as **In Progress**, and its transcript is
  read as it grows. History cannot start or stop it.

## Scope and freshness

History lists the save folder you chose, one level deep. It does not search
your Mac for transcripts, does not follow a folder you moved a session out of,
and does not remember meetings from a folder you have since replaced.

It reads the folder when it opens, when you refresh, and when a meeting
finishes. There is no filesystem watcher, so a session added by something else
while History is open appears on the next refresh.

Whole transcripts are held in memory while History is open, so its cost grows
with the folder. It was measured on this Mac in an optimised build, over
synthetic folders of one-hour meetings. 2,000 of them loaded in under a second.
Searching runs beside the window rather than holding it: while a word was typed
into the search field, the window was never held for more than 15 ms. Over
2,000 meetings no search took more than about a tenth of a second, in English
or in French, words with accents included. A passage with a character such as
`ß`, a ligature or an emoji sequence is still compared character by character,
which is slower; meanwhile the list keeps the earlier results and shows its
progress. Finding within one transcript took under a millisecond. See
[Performance](../PERFORMANCE.md#interval-35-search-through-text-outside-ascii).

There is no transcript editor and no delete, and no file or folder is ever
renamed: a name you give a meeting is kept beside its notes. The files are
yours to manage in the Finder; export writes a copy only where you choose.
