#!/bin/bash
set -euo pipefail

PHRASE="The quick brown fox jumps over the lazy dog."
WAV=/tmp/voice-roundtrip.wav

echo "=== Voice Roundtrip Test ==="
echo "Input phrase: \"$PHRASE\""
echo

echo "[1/2] TTS: synthesizing with kokoro..."
t0=$(date +%s.%N)
curl -fsS -X POST http://localhost:8880/v1/audio/speech \
  -H "Content-Type: application/json" \
  -d "{\"model\":\"kokoro\",\"voice\":\"af_heart\",\"input\":\"$PHRASE\",\"response_format\":\"wav\"}" \
  -o "$WAV"
t1=$(date +%s.%N)
printf "       WAV: %s (%.2fs)\n" "$(ls -lh "$WAV" | awk '{print $5}')" "$(echo "$t1-$t0" | bc)"
echo

echo "[2/2] STT: transcribing with speaches..."
t0=$(date +%s.%N)
RESPONSE=$(curl -fsS -X POST http://localhost:8000/v1/audio/transcriptions \
  -F "file=@$WAV" \
  -F "model=Systran/faster-whisper-large-v3" \
  -F "language=en")
t1=$(date +%s.%N)
TEXT=$(echo "$RESPONSE" | jq -r .text 2>/dev/null || echo "$RESPONSE")
printf "       Latency: %.2fs\n" "$(echo "$t1-$t0" | bc)"
echo
echo "Expected:    \"$PHRASE\""
echo "Transcribed:\"$TEXT\""
echo

# Loose match: strip punctuation + lowercase
norm() { echo "$1" | tr '[:upper:]' '[:lower:]' | tr -d '[:punct:]' | tr -s ' '; }
if [ "$(norm "$TEXT")" = "$(norm " $PHRASE")" ] || [ "$(norm "$TEXT")" = "$(norm "$PHRASE")" ]; then
  echo "Result: MATCH"
else
  echo "Result: MISMATCH (may still be acceptable — check by eye)"
fi
