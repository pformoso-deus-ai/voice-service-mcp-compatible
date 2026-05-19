# voiceservice

JARVIS-style local voice loop for Claude Code. Whisper STT + Kokoro TTS run on a
GPU host (`jarvis`); the workstation captures mic and plays audio over LAN /
Tailscale via the VoiceMode MCP plugin.

See [`CLAUDE.md`](CLAUDE.md) for the full implementation brief (architecture,
decisions, step-by-step setup).

## Layout

```
.
├── CLAUDE.md              Full implementation brief
├── docker-compose.yml     Speaches (STT) + Kokoro (TTS) services
├── scripts/
│   ├── voice-smoke.sh     End-to-end smoke test (GPU, services, endpoints)
│   ├── voice-roundtrip.sh TTS→STT round-trip with text-match check
│   └── voice-warmup.sh    Cron-friendly keep-warm ping
└── docs/
    ├── WORKSTATION-SETUP.md  Phase 2: Windows client setup
    └── TROUBLESHOOTING.md    Symptom → fix playbook
```

## Server deploy (Ubuntu + NVIDIA GPU)

Follow [`CLAUDE.md`](CLAUDE.md) sections 6.1–6.11. Short version, assuming
driver + Docker + NVIDIA Container Toolkit are already in place:

```bash
sudo mkdir -p /opt/voice-server && sudo chown $USER:$USER /opt/voice-server
cp docker-compose.yml /opt/voice-server/
cd /opt/voice-server && docker compose up -d

sudo install -m 0755 scripts/voice-smoke.sh     /usr/local/bin/
sudo install -m 0755 scripts/voice-roundtrip.sh /usr/local/bin/
sudo install -m 0755 scripts/voice-warmup.sh    /usr/local/bin/
(crontab -l 2>/dev/null; echo "*/10 * * * * /usr/local/bin/voice-warmup.sh") | crontab -
```

## Verify

```bash
voice-smoke.sh        # GPU + services + endpoints reachable
voice-roundtrip.sh    # synthesize a phrase, transcribe it back, check match
```

## Workstation (client)

See [`docs/WORKSTATION-SETUP.md`](docs/WORKSTATION-SETUP.md) for the Windows +
Claude Code + VoiceMode MCP setup.

## Troubleshooting

See [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md).
