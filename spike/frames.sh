#!/bin/bash
# frames.sh <mp4> <t1,t2,…>: saves the frame shown at each second of the video as a JPEG in <mp4 dir>/frames/.
set -euo pipefail
export LC_ALL=C
if [ $# -ne 2 ]; then
  echo "usage: frames.sh <mp4> <t1,t2,...>   (seconds from the start of the video)" >&2
  exit 64
fi
mp4="$1"
ffmpeg=/opt/homebrew/bin/ffmpeg
out="$(dirname "$mp4")/frames"
mkdir -p "$out"
IFS=',' read -ra times <<< "$2"
for t in "${times[@]}"; do
  jpg="$out/frame-$(printf '%07.1f' "$t")s.jpg"
  rm -f "$jpg"
  # Idle frames are not recorded, so the frame on screen at t is the last one written at or before t.
  from=$(awk -v t="$t" 'BEGIN { s = t - 120; if (s < 0) s = 0; print s }')
  span=$(awk -v t="$t" -v s="$from" 'BEGIN { print t - s + 0.05 }')
  "$ffmpeg" -v error -y -ss "$from" -i "$mp4" -t "$span" -an -update 1 -q:v 2 "$jpg" || true
  if [ ! -s "$jpg" ]; then
    "$ffmpeg" -v error -y -i "$mp4" -t "$(awk -v t="$t" 'BEGIN { print t + 0.05 }')" -an -update 1 -q:v 2 "$jpg" || true
  fi
  if [ -s "$jpg" ]; then echo "$jpg"; else echo "no frame at ${t}s" >&2; fi
done
