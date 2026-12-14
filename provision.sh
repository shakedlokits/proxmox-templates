#!/usr/bin/env bash
# provision.sh — run INSIDE the Debian 13 LXC as root (create-lxc.sh does this).
#
# Installs (everything runs as root; the container is unprivileged):
#   Node.js 22, Python 3 + uv (Python 3.12), OpenCode v2, Claude Code,
#   HyperFrames (+ its headless Chrome), Chromium, whisper.cpp (small model),
#   VectorCraft CLI, SolidCraft CLI (MCP registered for Claude Code + OpenCode).
#
# No SSH: openssh-server is removed, the box is reached only via `pct enter`.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

WHISPER_MODEL=small

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }

# ------------------------------------------------------------------ packages
log "Packages"
apt-get update
apt-get -y upgrade
# curl/ca-certificates/gnupg/git/jq/unzip : used by the installers below
# build-essential/cmake                   : build whisper.cpp
# ffmpeg                                  : HyperFrames
# python3, chromium                       : requested
apt-get install -y --no-install-recommends \
  curl ca-certificates gnupg git jq unzip \
  build-essential cmake ffmpeg python3 chromium
# Not reachable over SSH from outside.
apt-get purge -y openssh-server

log "Node.js 22"
curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
apt-get install -y nodejs

# ------------------------------------------------------------------ dev tools
log "uv + Python 3.12, agents, HyperFrames"
curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR=/usr/local/bin UV_NO_MODIFY_PATH=1 sh
uv python install 3.12
npm install -g @opencode/cli @anthropic-ai/claude-code hyperframes
# HyperFrames renders with its own pinned headless Chrome; fetch it now.
# It turns Chrome's sandbox off by itself inside containers.
hyperframes browser ensure

# ------------------------------------------------------------------ whisper.cpp
log "whisper.cpp"
git clone --depth 1 https://github.com/ggml-org/whisper.cpp /opt/whisper.cpp
cmake -S /opt/whisper.cpp -B /opt/whisper.cpp/build -DCMAKE_BUILD_TYPE=Release
cmake --build /opt/whisper.cpp/build -j"$(nproc)" --config Release
ln -sf /opt/whisper.cpp/build/bin/whisper-cli /usr/local/bin/whisper-cli
( cd /opt/whisper.cpp && sh ./models/download-ggml-model.sh "$WHISPER_MODEL" )

# ------------------------------------------------------------------ VectorCraft / SolidCraft
log "VectorCraft + SolidCraft CLIs"
install_cli() {  # <name> <github repo> <asset regex> <binary>
  local url
  url="$(curl -fsSL "https://api.github.com/repos/$2/releases/latest" \
        | jq -r --arg p "$3" '.assets[].browser_download_url | select(test($p))' | head -n1)"
  [ -n "$url" ] || { echo "!! no release asset for $1" >&2; exit 1; }
  rm -rf "/opt/${1:?}" && mkdir -p "/opt/$1"
  curl -fsSL "$url" | tar -xz -C "/opt/$1" --strip-components=1
  ln -sf "$(find "/opt/$1" -type f -name "$4" | head -n1)" "/usr/local/bin/$4"
}
install_cli vectorcraft storytold/vectorcraft     'vectorcraft-[0-9.]+-linux-x86_64\.tar\.gz$'    vectorcraft-cli
install_cli solidcraft  tangency-labs/solidcraft  'solidcraft-cli-[0-9.]+-linux-x86_64\.tar\.gz$' solidcraft-cli

log "Register MCP servers"
for s in vectorcraft solidcraft; do
  claude mcp remove -s user "$s" >/dev/null 2>&1 || true
  claude mcp add -s user "$s" -- "/usr/local/bin/$s-cli" mcp --headless
done
mkdir -p /root/.config/opencode
cat > /root/.config/opencode/opencode.json <<'JSON'
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "servers": {
      "vectorcraft": { "type": "local", "command": ["/usr/local/bin/vectorcraft-cli", "mcp", "--headless"] },
      "solidcraft":  { "type": "local", "command": ["/usr/local/bin/solidcraft-cli", "mcp", "--headless"] }
    }
  }
}
JSON

# ------------------------------------------------------------------ shell env
# .bashrc, because `pct enter` starts a non-login shell (profile.d is skipped).
# IS_SANDBOX=1: lets Claude Code run with permissions skipped as root.
cat >> /root/.bashrc <<EOF
export IS_SANDBOX=1
export WHISPER_MODEL=/opt/whisper.cpp/models/ggml-${WHISPER_MODEL}.bin
EOF

# ------------------------------------------------------------------ check
log "Check"
fail=0
for c in node python3 chromium ffmpeg uv opencode claude hyperframes whisper-cli vectorcraft-cli solidcraft-cli; do
  command -v "$c" >/dev/null || { echo "!! missing: $c"; fail=1; }
done
[ "$fail" = 0 ] || exit 1
echo "all tools present"
