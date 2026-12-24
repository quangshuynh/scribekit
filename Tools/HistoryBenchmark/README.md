# History benchmark

Measures the History screen over large synthetic save folders: how long a load
takes and where that time goes, how long the search index takes to build, how
long searches and find-in-transcript take, how much memory the loaded folder
holds, and how long the main actor is held while a load runs and while someone
types into the search field.

Developer tooling only. Nothing here ships in the application, nothing runs in
an ordinary test run or in CI, and nothing is sent anywhere.

## Running it

```bash
Tools/HistoryBenchmark/run-benchmark.sh [label] [scales] [languages]
```

- `label` names the run in its report, such as `before` or `after`.
- `scales` is a comma-separated list of meeting counts; the default is
  `200,1000,2000`.
- `languages` is `english`, `french` or both; the default is both.

The build is Release with `ENABLE_TESTABILITY=YES`: the shipping optimisation,
plus only what lets the harness link against the module it measures. A run at
the default scales takes several minutes on an M1.

Each figure is printed as a `BENCH` line as it is taken, and the whole run is
written as JSON to `history-benchmark-<label>.json` in the application's
sandbox container (`~/Library/Containers/quang.ScribeKit/Data/tmp/`), or to the
folder named by `SCRIBEKIT_HISTORY_BENCHMARK_OUTPUT`.

Interval 34's and Interval 35's before-and-after figures, and the conditions
they were taken under, are in [`docs/PERFORMANCE.md`](../../docs/PERFORMANCE.md).

## What it builds

`ScribeKitTests/HistoryCorpus.swift` writes each meeting exactly as ScribeKit
does: the transcript through `TranscriptMarkdownFormatter`, with minute
headings, clock lines, a gap remark every 97 spans and a footer; a
`session.json` carrying the transcript's SHA-256 seal; and a review sidecar for
every tenth meeting. Each meeting has 240 spans, fifteen seconds apart — an
hour — and the words come from a fixed vocabulary through a fixed-seed
generator, so the same options always write the same bytes.

The English corpus is almost entirely ASCII, with an accented name in about
one span in twenty-five. The French corpus puts accented characters in most
spans, which is what sends matching down the path for text outside ASCII. One
meeting in each holds a rare phrase, so a search for it has exactly one right
answer.

Every meeting is synthetic. The folder is written to, and removed from, the
sandbox container's temporary directory. Spotlight indexes it as it is
written, which loads the machine for up to a minute after each write; a short
run is measured beside that work, so record the background load with the
figures, as [`docs/PERFORMANCE.md`](../../docs/PERFORMANCE.md) does for
Interval 35.

## What it measures

| Name | What |
| --- | --- |
| `phase.*` | Each kind of work a load does, summed over every meeting: listing, reading and decoding the session record, reading, decoding, hashing and parsing the transcript, reading the review sidecar. |
| `service.load` | `HistoryService.load`, three runs. |
| `index.build` | Building `TranscriptSearchIndex` on one thread, three runs. |
| `index.build.concurrent` | Building it as the History screen does, off the main actor over several documents at once, three runs. |
| `memory.loadedAndIndexed` | The process footprint while the report and the index are held, less the footprint before the loads. It is taken after the three loads and the three one-thread index builds, before the concurrent ones, as it was before they existed, so it compares across revisions. A footprint counts memory the allocator kept from earlier work, so it varies from run to run. |
| `search.*` | `TranscriptSearch.results`, on one thread, slowest of five runs after a warm-up, for a rare phrase, a common word, a title fragment, a word that occurs nowhere, a non-ASCII word and an empty query, with and without a capture filter. |
| `search.concurrent.*` | The same queries through `TranscriptSearch.concurrentResults`, as the History screen runs them: off the main actor, over several documents at once. Slowest of five after a warm-up. |
| `find.*` | Finding a common word in the transcript a linear lookup reaches last. |
| `model.load` | `HistoryModel.load()`, as the screen runs it, with the longest main-actor stall during it. |
| `model.typing.*` | Typing a common word into the model's query one character every 30 ms: total time until the results settle on the right answer, time from the last keystroke to that moment, the longest time spent inside the query's setter, and the longest main-actor stall. |

A main-actor stall is measured by a task on the main actor that wakes every
millisecond and records the longest gap between two wake-ups.

## Requesting a run

`xcodebuild` passes `TEST_RUNNER_`-prefixed environment variables to the test
host with the prefix removed, which is how the script asks for a run. It also
writes the same keys to `.scribekit-history-benchmark-run` in the sandbox
container when it can, for a toolchain that does not pass the environment on,
and removes that file on exit.
