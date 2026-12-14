# proxmox-templates

A Proxmox LXC template for an agent devbox: unprivileged Debian 13 with a `dev`
user. No SSH server: the box is reached only from the Proxmox host (`pct enter`).

## What's installed

- Node.js 22, Python 3 + `uv` (Python 3.12)
- OpenCode v2, Claude Code
- HyperFrames (with its own headless Chrome) + ffmpeg
- Chromium
- whisper.cpp (`whisper-cli`, `small` model, `$WHISPER_MODEL`)
- `vectorcraft-cli`, `solidcraft-cli`, registered as MCP servers for Claude Code and OpenCode

Plus only what those installers need (`curl`, `git`, `jq`, `unzip`, `build-essential`, `cmake`).

## Build the template

On the Proxmox host, as root (the repo must be public):

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main/create-lxc.sh)"
```

This creates CT 9000 (2 vCPU / 3 GB RAM / 24 GB disk), provisions it and converts it
to a template. Override with `CTID`, `CORES`, `MEM`, `DISK`, `STORAGE`, `BRIDGE`.

## Use it

```bash
pct clone 9000 101 --full --hostname dev-01 && pct start 101
pct enter 101         # then: su - dev ; claude auth login ; opencode auth login
```

## Update

Rebuild: `pct destroy 9000`, then run the build command again. Existing clones keep
what they had.
