#!/bin/bash
set -e
echo "=== Voice Server Smoke Test ==="
echo
echo "[1/4] GPU..."
nvidia-smi --query-gpu=name,driver_version,memory.free --format=csv,noheader
echo
echo "[2/4] Services..."
docker compose -f /opt/voice-server/docker-compose.yml ps --format "table {{.Service}}\t{{.Status}}"
echo
echo "[3/4] STT endpoint..."
curl -fsS http://localhost:8000/v1/models | jq -r '.data[0].id' 2>/dev/null || curl -fsS http://localhost:8000/v1/models
echo
echo "[4/4] TTS endpoint (synthesizing /tmp/voice-smoke.wav)..."
curl -fsS -X POST http://localhost:8880/v1/audio/speech \
  -H "Content-Type: application/json" \
  -d '{"model":"kokoro","voice":"af_heart","input":"All systems operational.","response_format":"wav"}' \
  -o /tmp/voice-smoke.wav
ls -lh /tmp/voice-smoke.wav
echo
echo "=== All checks passed ==="
