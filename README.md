# proxmox-templates

Reproducible **agent devbox** templates for Proxmox VE.

One unprivileged Debian 13 LXC that, once provisioned, already has the CLI
tooling your agents need, and nothing else.

T3 Code is **not** installed here; it stays on your control-plane machine and
drives these agents remotely (over SSH / a linked environment).

## What's inside

| Group | Installed |
|---|---|
| Base | Debian 13 minimal, `python3`, `chromium`, `ffmpeg`, plus only what the installers/whisper build need (`curl`, `git`, `jq`, `unzip`, `build-essential`, `cmake`, `pkg-config`, `libav*-dev`) |
| Runtime | Node.js 22, Python 3.12 + `uv` |
| Agents | OpenCode v2, Claude Code |
| Media | HyperFrames (+ ffmpeg + Chromium), whisper.cpp (`whisper-cli/server/bench`, `small` model) |
| Creative CLIs | `vectorcraft-cli`, `solidcraft-cli` (MCP registered for both agents) |

Deliberately **not** included: anything not listed above. No sudo rights for the
`dev` user, no convenience tools, no Xvfb/display, no Docker, no T3 Code.

## Design decisions

- **Debian 13 (trixie) minimal.** Light enough for this host; glibc keeps the
  prebuilt Rust CLIs and Chromium happy. Alpine saves ~60 MB but breaks them.
- **Unprivileged LXC.** Never privileged. `nesting=1` is the Proxmox default for
  unprivileged containers (systemd in Debian 13 needs it).
- **Unprivileged `dev` user.** Root installs packages; agents, npm globals,
  `uv`, and MCP configs all live under `dev` (`~/.local`). Systemd user session
  is lingered so services survive logout.
- **CLI-first.** Everything is agent-drivable headlessly; VectorCraft /
  SolidCraft / whisper are driven by CLI + MCP.

## Usage

On the Proxmox host, as root, straight from GitHub (no clone needed):

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main/create-lxc.sh)"
# with overrides:
CTID=9001 MEM=4096 bash -c "$(curl -fsSL https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main/create-lxc.sh)"
```

This creates the CT, downloads `provision.sh` from the same repo, pushes it in
and runs it. Pin a version with `REF=<tag-or-commit>`.

Or from a clone (uses the local `provision.sh`):

```bash
git clone https://github.com/shakedlokits/proxmox-templates && cd proxmox-templates
CTID=9000 ./create-lxc.sh
```

Freeze into a template and clone:

```bash
pct stop 9000
pct template 9000
pct clone 9000 101 --full --hostname dev-01
pct start 101
```

Sizing defaults (6-core / 16 GB host): **2 vCPU / 3 GB / 24 GB**. Fits ~3 clones
comfortably; `MEM=4096` if a clone will run whisper + HyperFrames renders at
once.

## First login (once per clone, as `dev`)

```bash
su - dev -c 'claude auth login'
su - dev -c 'opencode auth login'
```

Then point your existing T3 machine at this box (SSH environment / linked
environment) and it will use the agents above.

## Updates

The template is a snapshot; clones do not inherit template updates.

- **In-box:** `apt upgrade` + re-run the payload, or refresh tools:
  `npm -g update`, re-pull the VectorCraft/SolidCraft CLI releases,
  `git -C /opt/whisper.cpp pull && cmake --build build`.
- **Template:** periodically clone → update → clean → `pct template` a new
  revision, and delete the old one once you're happy.

## Variables

`create-lxc.sh`: `CTID`, `STORAGE`, `CORES`, `MEM`, `DISK`, `BRIDGE`, `REPO`, `REF`.
`provision.sh`: `APP_USER`, `WHISPER_MODEL_NAME`, `VECTORCRAFT_CLI_BIN`.
