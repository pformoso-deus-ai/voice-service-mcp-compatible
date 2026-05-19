#!/bin/bash
curl -fsS http://localhost:8000/v1/models > /dev/null 2>&1
curl -fsS -X POST http://localhost:8880/v1/audio/speech \
  -H "Content-Type: application/json" \
  -d '{"model":"kokoro","voice":"af_heart","input":"warm"}' \
  -o /dev/null 2>&1
