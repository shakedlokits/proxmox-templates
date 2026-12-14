#!/usr/bin/env bash
# provision.sh — run INSIDE the Debian 13 LXC as root (create-lxc.sh does this).
#
# Installs, for the unprivileged user `dev`:
#   Node.js 22, Python 3 + uv (Python 3.12), OpenCode v2, Claude Code,
#   HyperFrames (+ its headless Chrome), Chromium, whisper.cpp (small model),
#   VectorCraft CLI, SolidCraft CLI (MCP registered for Claude Code + OpenCode).
#
# Env: SSH_PUBKEY  public key allowed to log in as `dev` (your T3 machine's key)
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

APP_USER=dev
WHISPER_MODEL=small

log()    { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
as_dev() { runuser -u "$APP_USER" -- bash -lc "$*"; }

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

log "Node.js 22"
curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
apt-get install -y nodejs

# ------------------------------------------------------------------ user + ssh
log "User ${APP_USER}"
id "$APP_USER" >/dev/null 2>&1 || useradd -m -s /bin/bash "$APP_USER"
grep -q 'HOME/.local/bin' "/home/${APP_USER}/.profile" \
  || echo 'export PATH="$HOME/.local/bin:$PATH"' >> "/home/${APP_USER}/.profile"
if [ -n "${SSH_PUBKEY:-}" ]; then
  install -d -m 700 -o "$APP_USER" -g "$APP_USER" "/home/${APP_USER}/.ssh"
  echo "$SSH_PUBKEY" > "/home/${APP_USER}/.ssh/authorized_keys"
  chown "$APP_USER:$APP_USER" "/home/${APP_USER}/.ssh/authorized_keys"
  chmod 600 "/home/${APP_USER}/.ssh/authorized_keys"
fi

# ------------------------------------------------------------------ dev tools
log "uv + Python 3.12, agents, HyperFrames (as ${APP_USER})"
as_dev 'curl -LsSf https://astral.sh/uv/install.sh | sh'
as_dev 'uv python install 3.12'
as_dev 'npm config set prefix "$HOME/.local"'
as_dev 'npm install -g @opencode/cli @anthropic-ai/claude-code hyperframes'
# HyperFrames renders with its own pinned headless Chrome; fetch it now so the
# template has it. It turns Chrome's sandbox off by itself inside containers.
as_dev 'hyperframes browser ensure'

# ------------------------------------------------------------------ whisper.cpp
log "whisper.cpp"
git clone --depth 1 https://github.com/ggml-org/whisper.cpp /opt/whisper.cpp
cmake -S /opt/whisper.cpp -B /opt/whisper.cpp/build -DCMAKE_BUILD_TYPE=Release
cmake --build /opt/whisper.cpp/build -j"$(nproc)" --config Release
ln -sf /opt/whisper.cpp/build/bin/whisper-cli /usr/local/bin/whisper-cli
( cd /opt/whisper.cpp && sh ./models/download-ggml-model.sh "$WHISPER_MODEL" )
echo "export WHISPER_MODEL=/opt/whisper.cpp/models/ggml-${WHISPER_MODEL}.bin" > /etc/profile.d/whisper.sh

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

log "Register MCP servers (as ${APP_USER})"
for s in vectorcraft solidcraft; do
  as_dev "claude mcp remove -s user $s >/dev/null 2>&1; claude mcp add -s user $s -- /usr/local/bin/$s-cli mcp --headless"
done
install -d -o "$APP_USER" -g "$APP_USER" "/home/${APP_USER}/.config" "/home/${APP_USER}/.config/opencode"
cat > "/home/${APP_USER}/.config/opencode/opencode.json" <<'JSON'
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
chown "$APP_USER:$APP_USER" "/home/${APP_USER}/.config/opencode/opencode.json"

# ------------------------------------------------------------------ check
log "Check"
fail=0
for c in node python3 chromium ffmpeg whisper-cli vectorcraft-cli solidcraft-cli; do
  command -v "$c" >/dev/null || { echo "!! missing: $c"; fail=1; }
done
for c in uv opencode claude hyperframes; do
  as_dev "command -v $c" >/dev/null || { echo "!! missing for ${APP_USER}: $c"; fail=1; }
done
[ "$fail" = 0 ] || exit 1
echo "all tools present"
