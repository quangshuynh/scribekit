#!/bin/bash
#
# Measures History over large synthetic collections: loading, indexing,
# search, find, memory, and how long the main actor is held. Developer tooling:
# nothing here is part of the shipping application, and nothing runs unless
# this script is invoked.
#
# Usage:
#   Tools/HistoryBenchmark/run-benchmark.sh [label] [scales] [languages]
#
#   label      Written into the report, such as `before` or `after`.
#              Default: unlabelled.
#   scales     Comma-separated meeting counts. Default: 200,1000,2000.
#   languages  Comma-separated: english, french. Default: english,french.
#
# The build is Release with ENABLE_TESTABILITY=YES: the shipping
# optimisation, plus only what lets the harness link against the module it is
# measuring.
#
# The run is requested through `TEST_RUNNER_`-prefixed environment variables,
# which `xcodebuild` passes to the test host without the prefix; with Xcode
# 27.2 they reach a Release-configured host. The script also writes the same
# keys to a run file inside the application's sandbox container when it can,
# for toolchains that do not pass the environment on, and removes it on exit.
# Every meeting it measures is synthetic and is written to, and removed from,
# the sandbox container's own temporary directory.

set -euo pipefail

LABEL="${1:-unlabelled}"
SCALES="${2:-200,1000,2000}"
LANGUAGES="${3:-english,french}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CONTAINER="$HOME/Library/Containers/quang.ScribeKit/Data"
RUN_FILE="$CONTAINER/.scribekit-history-benchmark-run"

export TEST_RUNNER_SCRIBEKIT_HISTORY_BENCHMARK=1
export TEST_RUNNER_SCRIBEKIT_HISTORY_BENCHMARK_SCALES="$SCALES"
export TEST_RUNNER_SCRIBEKIT_HISTORY_BENCHMARK_LANGUAGES="$LANGUAGES"
export TEST_RUNNER_SCRIBEKIT_HISTORY_BENCHMARK_LABEL="$LABEL"
if [ -n "${SCRIBEKIT_HISTORY_BENCHMARK_OUTPUT:-}" ]; then
  export TEST_RUNNER_SCRIBEKIT_HISTORY_BENCHMARK_OUTPUT="$SCRIBEKIT_HISTORY_BENCHMARK_OUTPUT"
fi

trap 'rm -f "$RUN_FILE"' EXIT
if mkdir -p "$CONTAINER" 2>/dev/null && {
  echo "SCRIBEKIT_HISTORY_BENCHMARK=1"
  echo "SCRIBEKIT_HISTORY_BENCHMARK_SCALES=$SCALES"
  echo "SCRIBEKIT_HISTORY_BENCHMARK_LANGUAGES=$LANGUAGES"
  echo "SCRIBEKIT_HISTORY_BENCHMARK_LABEL=$LABEL"
  if [ -n "${SCRIBEKIT_HISTORY_BENCHMARK_OUTPUT:-}" ]; then
    echo "SCRIBEKIT_HISTORY_BENCHMARK_OUTPUT=$SCRIBEKIT_HISTORY_BENCHMARK_OUTPUT"
  fi
} > "$RUN_FILE" 2>/dev/null; then
  echo "Also requested through: $RUN_FILE"
else
  echo "Requested through the environment only; the container could not be written from here."
fi

echo "ScribeKit History benchmark: $LABEL, scales $SCALES, languages $LANGUAGES"
echo

cd "$ROOT"
xcodebuild \
  -project ScribeKit.xcodeproj \
  -scheme ScribeKit \
  -configuration Release \
  -destination 'platform=macOS' \
  -only-testing:"ScribeKitTests/HistoryBenchmarkTests/benchmark()" \
  ENABLE_TESTABILITY=YES \
  test
