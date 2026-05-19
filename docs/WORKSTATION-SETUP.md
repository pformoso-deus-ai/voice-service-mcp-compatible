# Workstation (Windows) Setup — Phase 2

This document is the client-side counterpart to the Phase 1 install that runs
on **jarvis** (the Ubuntu laptop with the RTX 4090). The workstation captures
audio from the mic, sends it to jarvis for STT, sends Claude's reply text
back for TTS, and plays the resulting audio.

Hostname assumed: `jarvis` (mDNS `jarvis.local`, or Tailscale `jarvis`).

---

## 1. Prerequisites

- Windows 11 Pro 25H2 (already in place)
- **Node.js 18+** — install from https://nodejs.org
- **Python 3.11 or 3.12** — install from https://python.org with "Add to PATH" enabled.
  Prefer 3.11 because PyAudio binary wheels are most reliable on that version.
- **UV package manager** (PowerShell):
  ```powershell
  powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"
  ```
- **Tailscale for Windows** — installed and joined to the same tailnet as `jarvis`.
  After install, `tailscale status` should list `jarvis` as a peer.

---

## 2. Claude Code

```powershell
npm install -g @anthropic-ai/claude-code
claude --version
```

---

## 3. VoiceMode MCP Plugin

Preferred (plugin marketplace):

```powershell
claude plugin marketplace add mbailey/voicemode
claude plugin install voicemode@voicemode
```

Fallback (direct MCP add):

```powershell
claude mcp add --scope user voicemode -- uvx --refresh voice-mode
```

> **Native Windows caveat:** VoiceMode officially lists Linux, macOS, and
> Windows-via-WSL only. Native Windows works because audio I/O uses PyAudio,
> which ships Windows wheels — but it's unofficial. If install fails with a
> `portaudio` compile error, drop to **WSL2 + PulseAudio passthrough** as a
> fallback. Use Python 3.11 for best wheel coverage.

---

## 4. VoiceMode Configuration

Open the config:

```powershell
voicemode config edit
```

Set (keys may differ by version — see "Config key names" note below):

```yaml
stt:
  base_url: http://jarvis:8000/v1
  model: Systran/faster-whisper-large-v3
  language: en
  beam_size: 1

tts:
  base_url: http://jarvis:8880/v1
  voice: af_heart
  model: kokoro
```

### mDNS fallback

If Windows can't resolve `jarvis` or `jarvis.local`, use the Tailscale name
(`jarvis` over MagicDNS — always works once both nodes are in the tailnet)
or the raw IP. Get values from jarvis:

| Source | Where |
|---|---|
| LAN IP | `ip -4 addr show wlo1` on jarvis (currently **192.168.1.72**) |
| Tailscale IP | `tailscale ip -4` on jarvis |

### Config key names

If VoiceMode rejects the YAML on first launch, run `voicemode config show` to
see the live schema. Common variants:

- `stt_base_url` vs `stt.base_url`
- `whisper_model` vs `stt.model`

Keep the **values** the same; adapt the **keys** to whatever VoiceMode
currently expects.

---

## 5. Permissions

Edit `%USERPROFILE%\.claude\settings.json`:

```json
{
  "permissions": {
    "allow": [
      "mcp__voicemode__converse",
      "mcp__voicemode__service"
    ]
  }
}
```

---

## 6. Verification

From PowerShell:

```powershell
# Reach the server
ping jarvis
# or with Tailscale IP if mDNS flakes
ping 100.x.x.x

# STT endpoint should respond
curl http://jarvis:8000/v1/models

# TTS endpoint — synthesize a WAV
curl -X POST http://jarvis:8880/v1/audio/speech `
  -H "Content-Type: application/json" `
  -d '{\"model\":\"kokoro\",\"voice\":\"af_heart\",\"input\":\"Workstation can reach Jarvis.\",\"response_format\":\"wav\"}' `
  --output $env:TEMP\test.wav

Start-Process $env:TEMP\test.wav
```

End-to-end voice test:

```powershell
cd <some-project-dir>
claude
# Inside Claude Code:
#   /voicemode:converse
#   Say "Hello Jarvis, can you hear me?"
```

**Use headphones**, not speakers — otherwise the mic will pick up Kokoro's
output and re-transcribe it (no software echo-cancellation in this PoC).

---

## 7. First-Use Notes

- The Speaches container on jarvis **downloads its Whisper model lazily** on
  first transcription request. First request after server boot will take
  longer than steady-state.
- The crontab on jarvis pings both services every 10 minutes to keep the
  models hot in VRAM.
- If the laptop reboots, services come back automatically
  (`restart: unless-stopped`) and the warmup cron will re-warm within 10 min.
