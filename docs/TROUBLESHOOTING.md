# Troubleshooting — Voice Server PoC

| Symptom | Likely cause | Fix |
|---|---|---|
| `nvidia-smi` says "command not found" or "no devices" after driver install | Kernel modules not rebuilt against current kernel | `sudo apt install --reinstall nvidia-driver-XXX` and reboot |
| `docker run --gpus all` fails with "could not select device driver" | nvidia-container-toolkit not registered with Docker | `sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker` |
| Container starts but app errors "no CUDA-capable device is detected" | `deploy.resources.reservations` syntax in compose only works under Swarm — plain `docker compose up` ignores it | In compose, replace the `deploy:` block with `runtime: nvidia` plus `NVIDIA_VISIBLE_DEVICES=all` env var. Verify with `docker exec <container> nvidia-smi`. |
| Speaches container OOMs on startup | VRAM contention with display server | `nvidia-smi` — in dock mode this should be ~0 MiB on Xorg |
| Speaches stays "unhealthy" beyond 5 min | Model still downloading or HF Hub rate-limited | `docker logs speaches`; wait or retry |
| Kokoro container restarts in a loop | Image tag mismatch or model fetch failure | `docker logs kokoro`; pin to a known-good tag if `latest` is broken |
| `POST /v1/audio/transcriptions` returns 404 | Model not yet downloaded into Speaches | `curl -X POST http://localhost:8000/v1/models/Systran/faster-whisper-large-v3` to trigger download. Re-try the transcription. |
| `jarvis.local` doesn't resolve from Windows | Windows lacks mDNS for `.local` names | Install Bonjour Print Services, OR use Tailscale (`jarvis` over MagicDNS), OR use the raw LAN/Tailscale IP |
| `avahi-resolve` on jarvis returns a docker bridge IP | Avahi broadcasts on all interfaces | `/etc/avahi/avahi-daemon.conf` should have `allow-interfaces=wlo1` (or whichever is the LAN NIC); `sudo systemctl restart avahi-daemon` |
| Lid close still suspends despite logind config | `systemd-logind` not restarted, or GNOME power settings override | `sudo systemctl restart systemd-logind`. If GNOME present: `gsettings set org.gnome.settings-daemon.plugins.power lid-close-ac-action 'nothing'` |
| Apt update fails on third-party PPA after distro upgrade | Stale repo no longer has a Release for the new distro codename | Move the offending file in `/etc/apt/sources.list.d/` to a `.disabled` name |
| Sudo timestamp not shared across terminals | Per-TTY tickets (default on Ubuntu 24.04) | Drop-in `Defaults timestamp_type=global` in `/etc/sudoers.d/zz-global-timestamp` (remove when done) |
| VoiceMode on Windows fails with portaudio error | PyAudio binary wheel not available for current Python | Use Python 3.11, or fall back to WSL2 |
| Voice loop has 3+ second lag | Whisper running on CPU instead of GPU | `docker logs speaches \| grep -i cpu`; verify env var `WHISPER__INFERENCE_DEVICE=cuda` and that nvidia-container-toolkit is wired into Docker |
| Workstation can ping `jarvis` but not reach `:8000` / `:8880` | UFW blocking from a subnet that doesn't match the rule | Confirm workstation's IP is in the allowed subnet (`sudo ufw status verbose`); add a more permissive rule if the workstation is on a different LAN |
| Tailscale shows `Logged out` after machine reboot | Auth key expired or session invalidated | `sudo tailscale up --hostname=jarvis` and re-auth in the browser |
| Echo / Kokoro hears itself | Workstation playing through speakers, not headphones | Headphones required — no software AEC in PoC scope |

## Reverting

| Change | How to revert |
|---|---|
| Sudoers global timestamp | `sudo rm /etc/sudoers.d/zz-global-timestamp` |
| Masked sleep targets | `sudo systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target` |
| Lid switch ignore | Edit `/etc/systemd/logind.conf` back to `HandleLidSwitch=suspend`, restart logind |
| CPU performance governor | Edit `/etc/systemd/system/cpu-performance.service` or `sudo systemctl disable cpu-performance.service && sudo cpupower frequency-set -g powersave` |
| Hostname | `sudo hostnamectl set-hostname <oldname>` and edit `/etc/hosts` |
| Avahi interface lock | Comment out the `allow-interfaces=` line in `/etc/avahi/avahi-daemon.conf`, restart |
| UFW | `sudo ufw disable` (rules retained) or `sudo ufw reset` (rules wiped) |
| Voice services | `docker compose -f /opt/voice-server/docker-compose.yml down -v` (the `-v` also removes downloaded models) |
| Tailscale | `sudo tailscale down`; `sudo apt purge tailscale` for full removal |
