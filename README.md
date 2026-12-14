# proxmox-templates

A Proxmox LXC template for an agent devbox: unprivileged Debian 13 with a `dev`
user that your T3 Code machine reaches over SSH.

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
SSH_PUBKEY="ssh-ed25519 AAAA... t3code" \
  bash -c "$(curl -fsSL https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main/create-lxc.sh)"
```

`SSH_PUBKEY` is the T3 machine's public key (`cat ~/.ssh/id_ed25519.pub` there).
This creates CT 9000 (2 vCPU / 3 GB RAM / 24 GB disk), provisions it and converts it
to a template. Override with `CTID`, `CORES`, `MEM`, `DISK`, `STORAGE`, `BRIDGE`.

## Use it

```bash
pct clone 9000 101 --full --hostname dev-01 && pct start 101
ssh dev@<ip>          # once: claude auth login ; opencode auth login
```

Then add `dev@<ip>` as an SSH environment in T3 Code.

## Update

Rebuild: `pct destroy 9000`, then run the build command again. Existing clones keep
what they had.
