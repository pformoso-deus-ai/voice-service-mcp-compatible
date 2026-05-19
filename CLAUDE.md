# Voice Server PoC — Implementation Brief
> **You are Claude Code, executing this brief on the laptop that will act as the voice inference server.** Read this file end-to-end before acting. After reading, produce an execution plan and stop for user approval. Do **not** execute anything until the user approves the plan.
---
## 1. Context & Objective
The user (Pablo) wants a local voice-conversation setup with Claude Code, JARVIS-style. The laptop you are running on will be the **inference server** (STT + TTS) running headless in a dock. A separate Windows workstation will be the **client** running Claude Code with the VoiceMode MCP plugin. Audio capture and playback happen on the workstation; transcription and synthesis happen on this laptop over LAN.
This brief covers Phase 1 (laptop server) end-to-end and Phase 2 (workstation) at a high level so the workstation owner can replicate the client side.
**Goal:** end-to-end voice loop working with sub-1.5s perceived latency, fully reproducible, restart-safe, with Tailscale access for use outside the home LAN.
---
## 2. Hardware & Software Targets
**Laptop (this machine — server):**
- NVIDIA RTX 4090 Laptop, 16 GB VRAM, 150 W TGP
- Ubuntu (verify version with `lsb_release -a`; assume 24.04 LTS unless older)
- Used in dock mode: lid closed, plugged in, external cooling
**Workstation (separate machine — client, documented at Phase 2):**
- NVIDIA RTX 5060 Ti 16 GB
- Windows 11 Pro 25H2
- Claude Code installed natively on Windows (not WSL2)
---
## 3. Architecture
```
┌──────────────────────────────────┐         ┌───────────────────────────────────┐
│  Workstation Windows + 5060 Ti   │         │  Laptop Ubuntu + 4090 (this host) │
│  ──────────────────────────────  │         │  ───────────────────────────────  │
│  • Mic capture (PortAudio)       │ ──HTTP→ │  :8000  Speaches  (Whisper STT)   │
│  • Claude Code (Windows native)  │         │  :8880  Kokoro-FastAPI (TTS)      │
│  • VoiceMode MCP plugin          │ ←HTTP── │  • Docker Compose, headless       │
│  • Audio playback (headphones)   │         │  • mDNS: jarvis.local             │
└──────────────────────────────────┘         │  • Tailscale: jarvis (tailnet)    │
                                             └───────────────────────────────────┘
                 LAN gigabit (wired) or Tailscale (anywhere)
```
Data flow per voice turn:
1. Mic → PortAudio → VoiceMode on workstation
2. WAV blob → HTTP POST `/v1/audio/transcriptions` on laptop → Speaches → Whisper large-v3 → text
3. Text → Claude Code → Anthropic API → Claude response (text)
4. Text → HTTP POST `/v1/audio/speech` on laptop → Kokoro-FastAPI → WAV stream
5. WAV stream → workstation speakers/headphones
---
## 4. Decisions (Already Closed — Do Not Re-Litigate)
| Decision | Value | Rationale |
|---|---|---|
| Hostname | `jarvis` | Used as mDNS name (`jarvis.local`) and Tailscale node |
| STT backend | Speaches (faster-whisper) Docker image, CUDA | OpenAI-compatible, mature, streaming |
| STT model | `Systran/faster-whisper-large-v3` | Max precision; user prefers over turbo variant |
| STT compute type | `float16` | 4090 has VRAM to spare; full precision |
| STT beam size | `1` | Reduces latency ~30% for conversational speech |
| STT forced language | `en` | English-only PoC; skip language detection |
| TTS backend | Kokoro-FastAPI (remsky), CUDA | OpenAI-compatible, lightweight |
| TTS voice | `af_heart` | Default; American English female |
| Transport | HTTP plain over LAN + Tailscale | No TLS/auth in PoC scope |
| Discovery | mDNS via Avahi | Plus IP fallback if Windows mDNS flakes |
| Remote access | Tailscale enabled day 1 | MagicDNS over WireGuard |
| Firewall | `ufw` allowing LAN RFC1918 + `tailscale0` only | Default deny |
| Workstation | Windows native (not WSL2) | User decision |
| Wake word | None in PoC | Backlog item |
| Auth between services | None | Trusted LAN assumption |
---
## 5. Pre-Flight Checks
Before executing any installation step, verify and report to the user:
```bash
# OS version
lsb_release -a
# Existing NVIDIA driver (if any)
nvidia-smi || echo "NVIDIA driver not yet installed"
# Existing Docker (if any)
docker --version || echo "Docker not yet installed"
# Existing Tailscale (if any)
tailscale version || echo "Tailscale not yet installed"
# Network: detect LAN subnet (will be used for UFW rules)
ip route | grep -E '^[0-9].*src' | head -3
# Current hostname (will be changed to 'jarvis')
hostnamectl --static
# Disk space (need ~10 GB free for models + images)
df -h ~ /
# GPU is not in use by other processes
nvidia-smi --query-compute-apps=pid,name --format=csv 2>/dev/null || true
```
Report findings as a table in the plan. If `nvidia-smi` already shows the GPU healthy, **skip the driver install step**. If Docker is already installed, skip Docker install. Idempotency over re-installation.
---
## 6. Phase 1 — Laptop Implementation
All commands assume `bash` and `sudo` available. The user has already cached sudo (`sudo -v`). Do **not** call `sudo reboot` without explicit confirmation per step.
### 6.1 NVIDIA Driver (only if not already present)
```bash
sudo apt update
sudo ubuntu-drivers autoinstall
# If autoinstall picks wrong version, fallback:
# sudo apt install -y nvidia-driver-550
```
Reboot required if driver was just installed. Confirm with user before rebooting; after reboot, the user will re-launch Claude Code and continue from section 6.2.
Verify: `nvidia-smi` should show the RTX 4090 Laptop GPU with driver version and ~16 GB VRAM.
### 6.2 Docker Engine (only if not already present)
```bash
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker $USER
# User must log out / log in (or `newgrp docker`) for group change to take effect.
```
Verify: `docker run --rm hello-world` succeeds (may require new shell).
### 6.3 NVIDIA Container Toolkit
```bash
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | \
  sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' | \
  sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
sudo apt update
sudo apt install -y nvidia-container-toolkit
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
```
Verify: `docker run --rm --gpus all nvidia/cuda:12.4.0-base-ubuntu22.04 nvidia-smi` shows the GPU from inside a container.
### 6.4 Project Directory & Compose File
```bash
sudo mkdir -p /opt/voice-server
sudo chown $USER:$USER /opt/voice-server
cd /opt/voice-server
```
Create `/opt/voice-server/docker-compose.yml`:
```yaml
services:
  speaches:
    image: ghcr.io/speaches-ai/speaches:latest-cuda
    container_name: speaches
    restart: unless-stopped
    ports:
      - "8000:8000"
    volumes:
      - hf-cache:/home/ubuntu/.cache/huggingface/hub
    environment:
      - WHISPER__MODEL=Systran/faster-whisper-large-v3
      - WHISPER__COMPUTE_TYPE=float16
      - WHISPER__INFERENCE_DEVICE=cuda
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: 1
              capabilities: [gpu]
    healthcheck:
      test: ["CMD-SHELL", "curl -fs http://localhost:8000/health || exit 1"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 60s
  kokoro:
    image: ghcr.io/remsky/kokoro-fastapi-gpu:latest
    container_name: kokoro
    restart: unless-stopped
    ports:
      - "8880:8880"
    volumes:
      - kokoro-models:/app/api/src/models
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: 1
              capabilities: [gpu]
    healthcheck:
      test: ["CMD-SHELL", "curl -fs http://localhost:8880/health || exit 1"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 60s
volumes:
  hf-cache:
  kokoro-models:
```
> **Note for Claude Code:** Before launching, verify the exact env-var names for Speaches by inspecting its current image's docs (https://github.com/speaches-ai/speaches). The format `WHISPER__MODEL` with double underscore is what v0.5+ uses. If a newer release uses different naming, adapt and report. Same caution for Kokoro-FastAPI env vars.
### 6.5 First Boot of Services
```bash
cd /opt/voice-server
docker compose pull
docker compose up -d
docker compose ps
docker compose logs -f --tail=50
```
First boot will download models from HuggingFace (~3 GB Whisper large-v3 + ~330 MB Kokoro). Expect 3–8 minutes depending on bandwidth. Wait for both services to report `(healthy)` in `docker compose ps`.
Smoke test from this laptop:
```bash
# STT endpoint should list models
curl -s http://localhost:8000/v1/models | jq .
# TTS endpoint should synthesize a WAV
curl -s -X POST http://localhost:8880/v1/audio/speech \
  -H "Content-Type: application/json" \
  -d '{"model":"kokoro","voice":"af_heart","input":"Jarvis online and operational.","response_format":"wav"}' \
  --output /tmp/jarvis-test.wav
ls -lh /tmp/jarvis-test.wav  # should be > 50 KB
# If the laptop has speakers, play it:
aplay /tmp/jarvis-test.wav 2>/dev/null || echo "No audio output on laptop (expected in dock mode)"
```
### 6.6 Hostname & mDNS
```bash
sudo hostnamectl set-hostname jarvis
# Update /etc/hosts so 'jarvis' resolves locally
sudo sed -i "s/127.0.1.1.*/127.0.1.1\tjarvis/" /etc/hosts
# Install Avahi for mDNS broadcast
sudo apt install -y avahi-daemon avahi-utils
sudo systemctl enable --now avahi-daemon
```
Verify: from another LAN device, `ping jarvis.local` should resolve.
> Windows clients may need the **Bonjour Print Services** package or iTunes installed to resolve `.local` names natively. Windows 11 has improved mDNS support but is inconsistent. Fallback documented in section 7.4.
### 6.7 Dock Mode Configuration
**Ignore lid close events:**
```bash
sudo sed -i 's/^#\?HandleLidSwitch=.*/HandleLidSwitch=ignore/' /etc/systemd/logind.conf
sudo sed -i 's/^#\?HandleLidSwitchExternalPower=.*/HandleLidSwitchExternalPower=ignore/' /etc/systemd/logind.conf
sudo sed -i 's/^#\?HandleLidSwitchDocked=.*/HandleLidSwitchDocked=ignore/' /etc/systemd/logind.conf
sudo systemctl restart systemd-logind
```
**NVIDIA persistence daemon:**
```bash
sudo systemctl enable --now nvidia-persistenced
```
**CPU governor → performance:**
```bash
sudo apt install -y linux-tools-common linux-tools-$(uname -r) || sudo apt install -y linux-tools-generic
sudo cpupower frequency-set -g performance
# Make persistent across reboots
sudo tee /etc/systemd/system/cpu-performance.service >/dev/null <<'EOF'
[Unit]
Description=Set CPU governor to performance
After=multi-user.target
[Service]
Type=oneshot
ExecStart=/usr/bin/cpupower frequency-set -g performance
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
EOF
sudo systemctl enable cpu-performance.service
```
**Disable suspend/hibernate on AC:**
```bash
sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
```
> **Reversal note:** `systemctl unmask` reverts. Document this in handover notes for the user.
### 6.8 Tailscale
```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up --hostname=jarvis
```
The `tailscale up` command will print an OAuth URL. **Pause execution here, show the URL to the user, and wait for them to complete the browser auth flow before continuing.** After auth, verify:
```bash
tailscale status
tailscale ip -4  # Should print the tailnet IP (100.x.x.x)
```
### 6.9 Firewall (UFW)
Detect LAN subnet first (use the result from section 5):
```bash
# Example detection — adapt to actual LAN subnet found in pre-flight
LAN_SUBNET=$(ip route | grep -E '^192\.168|^10\.|^172\.' | grep -v default | head -1 | awk '{print $1}')
echo "Detected LAN subnet: $LAN_SUBNET"
```
Configure:
```bash
sudo apt install -y ufw
sudo ufw default deny incoming
sudo ufw default allow outgoing
# SSH (assuming user wants to SSH into the laptop)
sudo ufw allow 22/tcp
# Voice services accessible from LAN only
sudo ufw allow from "$LAN_SUBNET" to any port 8000 proto tcp comment 'Speaches STT'
sudo ufw allow from "$LAN_SUBNET" to any port 8880 proto tcp comment 'Kokoro TTS'
# Tailscale interface — allow everything inbound on tailnet
sudo ufw allow in on tailscale0
sudo ufw --force enable
sudo ufw status verbose
```
### 6.10 Pre-Warming Cron
Keep models hot in VRAM by pinging every 10 minutes:
```bash
cat > /tmp/voice-warmup.sh <<'EOF'
#!/bin/bash
curl -fsS http://localhost:8000/v1/models > /dev/null 2>&1
curl -fsS -X POST http://localhost:8880/v1/audio/speech \
  -H "Content-Type: application/json" \
  -d '{"model":"kokoro","voice":"af_heart","input":"warm"}' \
  -o /dev/null 2>&1
EOF
sudo install -m 0755 /tmp/voice-warmup.sh /usr/local/bin/voice-warmup.sh
# Add to user crontab
(crontab -l 2>/dev/null; echo "*/10 * * * * /usr/local/bin/voice-warmup.sh") | crontab -
```
### 6.11 Laptop-Side Verification
Final checklist to confirm before declaring Phase 1 done:
```bash
# 1. GPU healthy
nvidia-smi
# Expected: RTX 4090 Laptop GPU, driver 550+, ~16 GB VRAM, low utilization
# 2. Both services healthy
docker compose -f /opt/voice-server/docker-compose.yml ps
# Expected: both 'speaches' and 'kokoro' show (healthy)
# 3. mDNS works locally
ping -c 2 jarvis.local
# 4. Tailscale connected
tailscale status | head -5
# 5. UFW active
sudo ufw status | head -5
# 6. Endpoints respond
curl -fsS http://localhost:8000/v1/models | jq '.data[0].id'
curl -fsS http://localhost:8880/v1/audio/voices 2>/dev/null | jq '.voices[0:3]' || \
  curl -fsS http://localhost:8880/v1/models | jq .
```
Print a final summary table to the user with: hostname, LAN IP, Tailscale IP, STT URL, TTS URL, services status.
---
## 7. Phase 2 — Workstation (Windows) Setup
This phase runs on the Windows machine, **not on this laptop**. Generate a separate handout document (`WORKSTATION-SETUP.md`) in `/opt/voice-server/` summarizing these steps for the workstation owner. Do **not** attempt to execute these on the laptop.
### 7.1 Prerequisites on Workstation
- Windows 11 Pro 25H2 (already in place)
- Node.js 18+ (install from nodejs.org if missing)
- Python 3.11 or 3.12 (install from python.org with "Add to PATH" enabled)
- UV package manager: `powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"`
- Tailscale for Windows installed and joined to the same tailnet as `jarvis`
### 7.2 Claude Code
```powershell
npm install -g @anthropic-ai/claude-code
claude --version  # confirm install
```
### 7.3 VoiceMode MCP Plugin
```powershell
# Option A: via plugin marketplace (preferred)
claude plugin marketplace add mbailey/voicemode
claude plugin install voicemode@voicemode
# Option B: direct MCP add
# claude mcp add --scope user voicemode -- uvx --refresh voice-mode
```
> **Native Windows caveat:** the VoiceMode README officially lists "Linux, macOS, Windows (WSL)". Native Windows is unofficial but works because audio I/O uses PyAudio which has Windows wheels. If installation fails (typically: portaudio compile errors), fallback is WSL2 with pulseaudio passthrough. Document this fallback in `WORKSTATION-SETUP.md`.
### 7.4 VoiceMode Configuration
Edit config (`voicemode config edit` opens the file in default editor):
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
> **mDNS fallback:** If `jarvis` (or `jarvis.local`) doesn't resolve from Windows, replace with the Tailscale IP (`100.x.x.x` — read from `tailscale status` on this laptop). Tailscale MagicDNS always works once both nodes are in the tailnet.
> **Config key names:** if VoiceMode rejects this YAML on first launch, run `voicemode config show` to see actual current schema and adjust key names. Common variants: `stt_base_url` vs `stt.base_url`, `whisper_model` vs `stt.model`. Adapt without breaking the values.
### 7.5 Permissions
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
### 7.6 Workstation Verification
From PowerShell on the workstation:
```powershell
# Reach the laptop
ping jarvis
# Or with Tailscale IP if mDNS fails
ping 100.x.x.x
# STT endpoint
curl http://jarvis:8000/v1/models
# TTS endpoint — save a WAV
curl -X POST http://jarvis:8880/v1/audio/speech `
  -H "Content-Type: application/json" `
  -d '{\"model\":\"kokoro\",\"voice\":\"af_heart\",\"input\":\"Workstation can reach Jarvis.\",\"response_format\":\"wav\"}' `
  --output $env:TEMP\test.wav
# Play it (Windows Media Player or any audio app)
Start-Process $env:TEMP\test.wav
```
Then end-to-end voice test:
```powershell
cd <some-project-dir>
claude
# In Claude Code:
# /voicemode:converse
# Say "Hello Jarvis, can you hear me?"
```
---
## 8. Smoke Tests (End-to-End)
Document a one-command smoke test on the laptop that confirms the full voice path is alive (excluding the actual mic, which is on the workstation):
```bash
cat > /usr/local/bin/voice-smoke.sh <<'EOF'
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
curl -fsS http://localhost:8000/v1/models | jq -r '.data[0].id'
echo
echo "[4/4] TTS endpoint (synthesizing test.wav)..."
curl -fsS -X POST http://localhost:8880/v1/audio/speech \
  -H "Content-Type: application/json" \
  -d '{"model":"kokoro","voice":"af_heart","input":"All systems operational.","response_format":"wav"}' \
  -o /tmp/voice-smoke.wav
ls -lh /tmp/voice-smoke.wav
echo
echo "=== All checks passed ==="
EOF
sudo install -m 0755 /tmp/voice-smoke.sh /usr/local/bin/voice-smoke.sh || \
  sudo mv /tmp/voice-smoke.sh /usr/local/bin/voice-smoke.sh && sudo chmod +x /usr/local/bin/voice-smoke.sh
voice-smoke.sh
```
---
## 9. Troubleshooting Playbook
Document these in `/opt/voice-server/TROUBLESHOOTING.md` for the user.
| Symptom | Diagnosis | Fix |
|---|---|---|
| `nvidia-smi` says "command not found" or "no devices" after driver install | Kernel modules not rebuilt against current kernel | `sudo apt install --reinstall nvidia-driver-XXX` then reboot |
| `docker run --gpus all` fails with "could not select device driver" | nvidia-container-toolkit not registered with Docker | Re-run `sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker` |
| Speaches container OOMs on startup | VRAM contention with display server | Verify no GUI processes hold VRAM: `nvidia-smi`. In dock mode this shouldn't happen. |
| Speaches stays "unhealthy" after 5 min | Model still downloading or HF Hub rate-limited | `docker compose logs speaches` — look for download progress; wait or retry |
| Kokoro container restarts loop | Image tag mismatch or model download failure | `docker compose logs kokoro`; pin to a known-good tag if `latest` is broken |
| `jarvis.local` doesn't resolve from Windows | Windows lacks mDNS for `.local` | Install Bonjour Print Services, or use Tailscale MagicDNS (`jarvis` resolves over tailnet), or use raw IP |
| Lid close still suspends despite logind config | `systemd-logind` not restarted, or GNOME power settings override | `sudo systemctl restart systemd-logind`. If GNOME present, also `gsettings set org.gnome.settings-daemon.plugins.power lid-close-ac-action 'nothing'` |
| VoiceMode on Windows fails with portaudio error | PyAudio binary wheel not available for current Python | Use Python 3.11 (best wheel coverage) or fallback to WSL2 |
| Voice loop has 3+ second lag | Whisper running on CPU instead of GPU | Check `docker compose logs speaches` for "Using CPU"; verify `WHISPER__INFERENCE_DEVICE=cuda` env var and that nvidia-container-toolkit works |
| Echo / Kokoro hears itself | Workstation using speakers not headphones | Headphones required. No software fix in this PoC. |
---
## 10. Out of Scope (Explicit)
Do **not** implement, suggest, or scope-creep into:
- TLS/HTTPS between client and server
- API tokens or auth between services
- Multi-user / concurrent session handling
- Prometheus / Grafana / observability stack
- HA / failover / clustering
- Custom voice cloning
- Multi-language support (Spanish, etc.)
- Wake-word activation
- Local LLM replacement of Claude (PoC keeps Anthropic API for the brain)
---
## 11. Post-PoC Backlog (For Reference, Not To Execute)
After the PoC validates, these are the natural next steps the user may pursue:
- Wake word via `openWakeWord` (custom "Hey Jarvis")
- Spanish TTS via Piper (ES-ES voices, replacing Kokoro for ES)
- HTTPS + bearer token auth on Speaches/Kokoro for non-LAN access
- Prometheus exporter on container metrics + Grafana dashboard
- Custom voice fine-tuning on Kokoro
- Latency optimization: distil-whisper, INT8 quantization
- Migration of LLM to local (Llama 3.x via Ollama or vLLM)
- Push-to-talk hotkey on workstation
---
## 12. Execution Protocol for Claude Code
1. Read this entire brief.
2. Run section 5 (pre-flight checks) and report findings as a table.
3. Produce a step-by-step execution plan covering sections 6.1–6.11 only (laptop). Note which steps are skipped because the prerequisite is already met.
4. **Stop and wait for user approval of the plan.**
5. Execute step by step. After each major section (6.1, 6.2, ..., 6.11), report status before continuing.
6. Pause at section 6.8 for the user to complete Tailscale browser auth.
7. After section 6.11, run `voice-smoke.sh` and report results.
8. Generate `/opt/voice-server/WORKSTATION-SETUP.md` summarizing Phase 2 for the workstation owner.
9. Generate `/opt/voice-server/TROUBLESHOOTING.md` from section 9.
10. Print final summary: hostname, LAN IP, Tailscale IP, endpoint URLs, status.
If any step fails, halt and report — do not silently retry destructive operations.
---
**End of brief.**
