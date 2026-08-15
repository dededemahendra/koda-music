#!/bin/bash
# Regenerate the gapless test fixtures.
#
# One continuous 660 Hz sine at 44.1 kHz, four seconds long, cut at exactly 88,200
# frames. 660 Hz for two seconds is 1,320 whole cycles, so the two halves are
# phase-continuous: a correctly trimmed A followed by B is one unbroken tone, and any
# encoder delay or padding left in shows up as a phase jump at the join.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/Tests/KodaTests/Fixtures/gapless"
rm -rf "$OUT"; mkdir -p "$OUT"
cd "$OUT"

ffmpeg -v error -f lavfi -i "sine=frequency=660:sample_rate=44100:duration=4" \
       -ac 2 -c:a pcm_s16le whole.wav
ffmpeg -v error -i whole.wav -ss 0 -t 2 -c:a pcm_s16le A.wav
ffmpeg -v error -i whole.wav -ss 2 -t 2 -c:a pcm_s16le B.wav
rm whole.wav

for f in A B; do
  # libmp3lame writes the Xing/LAME tag GaplessTrimReader parses.
  ffmpeg -v error -i $f.wav -c:a libmp3lame -b:a 192k $f.mp3
  # AAC in MP4 carries iTunSMPB-equivalent priming in the packet table.
  ffmpeg -v error -i $f.wav -c:a aac        -b:a 192k $f.m4a
  ffmpeg -v error -i $f.wav -c:a flac                 $f.flac
done

echo "wrote $(ls "$OUT" | wc -l | tr -d ' ') files to $OUT"
