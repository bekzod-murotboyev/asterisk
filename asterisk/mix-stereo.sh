#!/bin/sh
# Post-MixMonitor hook: merge caller (receive, left) and agent (transmit, right)
# mono WAV legs into a single 2-channel stereo WAV, atomically replacing the mono
# fallback file. Cleans up temp leg files and empty unbridged recordings.
#
# Usage: mix-stereo.sh <base_path_without_ext>
set -u

BASE="${1:-}"
if [ -z "$BASE" ]; then
  echo "mix-stereo.sh: missing base path argument" >&2
  exit 1
fi

OUT="${BASE}.wav"
IN_LEG="${BASE}-in.wav"
OUT_LEG="${BASE}-out.wav"
TMP="${BASE}.stereo.wav"

file_size() {
  if [ -f "$1" ]; then
    stat -c %s "$1" 2>/dev/null || echo 0
  else
    echo 0
  fi
}

IN_SIZE="$(file_size "$IN_LEG")"
OUT_SIZE="$(file_size "$OUT_LEG")"

# Unbridged or empty recording (44 bytes = empty WAV header only)
if [ "$IN_SIZE" -le 44 ] && [ "$OUT_SIZE" -le 44 ]; then
  rm -f "$IN_LEG" "$OUT_LEG" "$TMP"
  if [ "$(file_size "$OUT")" -le 44 ]; then
    rm -f "$OUT"
  fi
  exit 0
fi

# If one leg is missing or truncated (< 44 bytes), generate a silent 0-sample WAV
# header so sox -M pads it to match the other channel.
if [ "$IN_SIZE" -lt 44 ]; then
  sox -n -r 8000 -c 1 -b 16 -e signed-integer "$IN_LEG" trim 0 0 2>/dev/null || true
fi
if [ "$OUT_SIZE" -lt 44 ]; then
  sox -n -r 8000 -c 1 -b 16 -e signed-integer "$OUT_LEG" trim 0 0 2>/dev/null || true
fi

# Merge: Left = caller (-in.wav / receive leg), Right = agent (-out.wav / transmit leg)
if sox -M "$IN_LEG" "$OUT_LEG" "$TMP" 2>/dev/null && [ "$(file_size "$TMP")" -gt 44 ]; then
  mv -f "$TMP" "$OUT"
  rm -f "$IN_LEG" "$OUT_LEG"
  exit 0
else
  echo "mix-stereo.sh: stereo merge failed for ${OUT}, keeping mono fallback" >&2
  rm -f "$TMP" "$IN_LEG" "$OUT_LEG"
  exit 1
fi
