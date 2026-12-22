#!/bin/bash
#
# Checks transcript export's staged writer against real volumes: one too
# small for the copy, one mounted read-only, and an exFAT one that cannot
# exchange files atomically. Developer tooling only; nothing here ships.
#
# The application's tests run inside its sandbox, which cannot mount a disk
# image, so they inject these failures at the system-call boundary instead.
# This script provides the real-disk counterpart: it compiles the staged
# writer's own source file into a small command-line tool, makes disk images
# with hdiutil in a temporary folder, and reports what each export did and
# what it left behind: the tool says whether its staging folder survived, and
# the listing shows anything beside the destination. (On exFAT, macOS keeps a
# file's extended attributes in a `._` companion file; that is the system's
# doing, not the export's.) Everything it creates is detached and deleted on
# exit.
#
# Usage: Tools/ExportFaultCheck/run-export-fault-check.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scribekit-export-fault-check.XXXXXX")"
MOUNTS=()

cleanup() {
  for mount in "${MOUNTS[@]:-}"; do
    [ -n "$mount" ] && hdiutil detach -quiet -force "$mount" >/dev/null 2>&1 || true
  done
  rm -rf "$WORK"
}
trap cleanup EXIT

swiftc -O -o "$WORK/check" \
  "$ROOT/ScribeKit/History/StagedFileWriter.swift" "$ROOT/Tools/ExportFaultCheck/main.swift"

# volume NAME FILESYSTEM SIZE [readonly]
volume() {
  local name="$1" fs="$2" size="$3" mode="${4:-}"
  hdiutil create -quiet -size "$size" -fs "$fs" -volname "$name" "$WORK/$name.dmg"
  mkdir -p "$WORK/$name"
  hdiutil attach -quiet -nobrowse -mountpoint "$WORK/$name" "$WORK/$name.dmg"
  MOUNTS+=("$WORK/$name")
  printf 'The user'"'"'s earlier file.\n' > "$WORK/$name/copy.md"
  if [ "$mode" = "readonly" ]; then
    hdiutil detach -quiet "$WORK/$name"
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$WORK/$name" "$WORK/$name.dmg"
  fi
}

report() {
  local name="$1"
  echo "  destination now holds: $(head -c 40 "$WORK/$name/copy.md" | tr -c '[:print:]' '.') ($(stat -f %z "$WORK/$name/copy.md") bytes)"
  echo "  beside it: $(ls -A "$WORK/$name" | grep -v -e '^copy.md$' -e '^\.fseventsd$' -e '^\.Spotlight-V100$' -e '^\.Trashes$' -e '^\.TemporaryItems$' | tr '\n' ' ')"
}

echo "1. A 2 MB HFS+ volume, asked to hold a 4 MB copy over an earlier file"
volume Full HFS+ 2m
"$WORK/check" "$WORK/Full/copy.md" 4194304 replace
report Full

echo "2. A read-only HFS+ volume"
volume ReadOnly HFS+ 4m readonly
"$WORK/check" "$WORK/ReadOnly/copy.md" 65536 replace
report ReadOnly

echo "3. An exFAT volume, replacing an earlier file"
volume ExFAT ExFAT 8m
"$WORK/check" "$WORK/ExFAT/copy.md" 1048576 replace
report ExFAT

echo "4. An APFS volume, replacing an earlier file"
volume APFS APFS 16m
"$WORK/check" "$WORK/APFS/copy.md" 1048576 replace
report APFS
