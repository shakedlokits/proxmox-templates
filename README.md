# proxmox-templates

One command that creates a ready-to-use agent devbox on Proxmox: an unprivileged
Debian 13 LXC where everything runs as root. No SSH server and no mail server: the box
is reached only from the Proxmox host (`pct enter`).

## What's installed

- Node.js 22, Python 3 + `uv` (Python 3.12, as `python3.12`)
- OpenCode v2, Claude Code (`IS_SANDBOX=1` so it can skip permissions as root)
- HyperFrames (with its own headless Chrome) + ffmpeg; telemetry and self-update off
- Chromium (runs with `--no-sandbox`, since everything runs as root)
- whisper.cpp (`whisper-cli` only, `small` model at `/opt/whisper.cpp/models/ggml-small.bin`)
- `vectorcraft-cli`, `solidcraft-cli`, registered as MCP servers for Claude Code and OpenCode

Plus only what those installers need (`curl`, `ca-certificates`, `gnupg`, `git`, `jq`, `unzip`,
`build-essential`, `cmake`).

## Install

On the Proxmox host, as root:

```bash
NAME=my-devbox bash -c "$(curl -fsSL https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main/create-lxc.sh)"
```

`NAME` is the container's name (default `devbox`). The next free ID is used. Optional:
`CTID`, `CORES` (2), `MEM` (4096), `DISK` (24), `STORAGE` (local-lvm), `BRIDGE` (vmbr0).

Then sign in once:

```bash
pct enter <id>
claude auth login
opencode auth login
```
