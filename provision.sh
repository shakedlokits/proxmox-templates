#!/usr/bin/env bash
# provision.sh — run INSIDE the Debian 13 LXC as root.
#
# Builds a CLI-only agent devbox with an UNPRIVILEGED app user (`dev`).
# Root installs packages; the agents and their toolchains run as `dev`.
# T3 Code is NOT installed here — it lives on your existing T3 machine and
# drives these agents remotely.
#
# Installs:
#   - Node.js 22, Python 3.12 + uv        (dev-owned npm prefix ~/.local)
#   - OpenCode v2, Claude Code            (as dev)
#   - HyperFrames (+ ffmpeg + Chromium)   : HTML -> MP4
#   - whisper.cpp                         : whisper-cli/server/bench, small model
#   - VectorCraft CLI, SolidCraft CLI     (+ MCP registered for both agents)
#
# Nothing else: no convenience tools, no sudo rights for the app user.
#
# Usage:  bash provision.sh
#   APP_USER=dev                 override the app user
#   WHISPER_MODEL_NAME=base      smaller whisper model
#   VECTORCRAFT_CLI_BIN=/path    install a vectorcraft-cli you already have
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

APP_USER="${APP_USER:-dev}"
WHISPER_MODEL_NAME="${WHISPER_MODEL_NAME:-small}"

log()    { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
as_dev() { runuser -u "$APP_USER" -- bash -lc "$*"; }

# ------------------------------------------------------------------ 1. base
log "Base packages"
apt-get update
apt-get -y upgrade
# curl/ca-certificates/gnupg/git/jq/unzip/tar : needed by the installers below
# build-essential/cmake/pkg-config/libav*-dev : needed to build whisper.cpp
# ffmpeg  : HyperFrames + whisper.cpp
# python3 : requested
# chromium: requested browser (also HyperFrames' renderer)
apt-get install -y --no-install-recommends \
  curl ca-certificates gnupg git jq unzip tar \
  build-essential cmake pkg-config ffmpeg \
  python3 \
  libavcodec-dev libavformat-dev libavutil-dev \
  chromium

# ------------------------------------------------------------------ 2. app user
log "Unprivileged app user: ${APP_USER}"
id "$APP_USER" >/dev/null 2>&1 || useradd -m -s /bin/bash "$APP_USER"
loginctl enable-linger "$APP_USER"
install -d -o "$APP_USER" -g "$APP_USER" "/home/${APP_USER}/.local/bin"
grep -q 'HOME/.local/bin' "/home/${APP_USER}/.profile" 2>/dev/null \
  || echo 'export PATH="$HOME/.local/bin:$PATH"' >> "/home/${APP_USER}/.profile"
chown "${APP_USER}:${APP_USER}" "/home/${APP_USER}/.profile"

# ------------------------------------------------------------------ 3. node
log "Node.js 22"
if ! command -v node >/dev/null 2>&1 || [ "$(node -v | sed 's/v//;s/\..*//')" -lt 22 ]; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi
node -v

# ------------------------------------------------------------------ 4. dev toolchain
log "uv + Python 3.12 (as ${APP_USER})"
as_dev 'command -v uv >/dev/null 2>&1 || curl -LsSf https://astral.sh/uv/install.sh | sh'
as_dev 'uv python install 3.12' || true

log "npm globals (as ${APP_USER}, into ~/.local)"
as_dev 'npm config set prefix "$HOME/.local"'
as_dev 'npm install -g @opencode/cli'
as_dev 'npm install -g @anthropic-ai/claude-code'
as_dev 'npm install -g hyperframes'

# ------------------------------------------------------------------ 5. whisper.cpp
log "whisper.cpp (system-wide)"
if [ ! -x /usr/local/bin/whisper-cli ]; then
  rm -rf /opt/whisper.cpp
  git clone --depth 1 https://github.com/ggml-org/whisper.cpp /opt/whisper.cpp
  cmake -S /opt/whisper.cpp -B /opt/whisper.cpp/build \
        -DCMAKE_BUILD_TYPE=Release -DWHISPER_COMMON_FFMPEG=yes
  cmake --build /opt/whisper.cpp/build -j --config Release
fi
for b in whisper-cli whisper-server whisper-bench; do
  [ -x "/opt/whisper.cpp/build/bin/$b" ] && ln -sf "/opt/whisper.cpp/build/bin/$b" "/usr/local/bin/$b"
done
WMODEL_PATH="/opt/whisper.cpp/models/ggml-${WHISPER_MODEL_NAME}.bin"
[ -f "$WMODEL_PATH" ] || ( cd /opt/whisper.cpp && sh ./models/download-ggml-model.sh "$WHISPER_MODEL_NAME" )
chmod -R a+rX /opt/whisper.cpp
grep -q WHISPER_MODEL /etc/profile.d/whisper.sh 2>/dev/null || echo "export WHISPER_MODEL=\"$WMODEL_PATH\"" > /etc/profile.d/whisper.sh
grep -q WHISPER_MODEL "/home/${APP_USER}/.profile" 2>/dev/null || echo "export WHISPER_MODEL=\"$WMODEL_PATH\"" >> "/home/${APP_USER}/.profile"

# ------------------------------------------------------------------ 6. app CLIs
log "VectorCraft / SolidCraft CLIs"
mkdir -p /opt/apps
gh_asset() {
  curl -fsSL "https://api.github.com/repos/$1/releases/latest" \
    | jq -r --arg p "$2" '.assets[].browser_download_url | select(test($p))' | head -n1
}
setup_cli() {  # name url -> extract to /opt/apps/<name>, expose *-cli on PATH
  local name="$1" url="$2"
  [ -n "$url" ] || { echo "  ! no release asset for $name"; return 0; }
  local dir="/opt/apps/$name"; mkdir -p "$dir"
  echo "  -> $name : $url"
  curl -fsSL "$url" -o "/tmp/$name.archive"
  case "$url" in
    *.zip)          unzip -q -o "/tmp/$name.archive" -d "$dir" ;;
    *.tar.gz|*.tgz) tar -xzf "/tmp/$name.archive" -C "$dir" ;;
    *) echo "  ! unknown archive for $name"; return 0 ;;
  esac
  local inst; inst="$(find "$dir" -maxdepth 3 -type f -name install.sh | head -n1 || true)"
  [ -n "$inst" ] && ( cd "$(dirname "$inst")" && bash ./install.sh --prefix /usr/local ) || true
  find "$dir" -maxdepth 5 -type f -name "*-cli" -perm -u+x 2>/dev/null | while read -r b; do
    ln -sf "$b" "/usr/local/bin/$(basename "$b")"
  done
}

if [ -n "${VECTORCRAFT_CLI_BIN:-}" ]; then
  install -m 0755 "$VECTORCRAFT_CLI_BIN" /usr/local/bin/vectorcraft-cli
else
  setup_cli vectorcraft "${VECTORCRAFT_CLI_URL:-$(gh_asset storytold/vectorcraft 'vectorcraft-[0-9].*linux-x86_64\.tar\.gz$')}"
fi
setup_cli solidcraft "$(gh_asset tangency-labs/solidcraft 'solidcraft-cli-[0-9].*linux-x86_64\.tar\.gz$')"

for b in vectorcraft-cli solidcraft-cli whisper-cli; do
  if command -v "$b" >/dev/null 2>&1; then echo "  ok  $(command -v "$b")"; else echo "  !! $b missing"; fi
done

# ------------------------------------------------------------------ 7. MCP
log "Registering MCP servers (as ${APP_USER})"
as_dev 'claude mcp add vectorcraft -- vectorcraft-cli mcp' >/dev/null 2>&1 || true
as_dev 'claude mcp add solidcraft  -- solidcraft-cli mcp'  >/dev/null 2>&1 || true

OCFG="/home/${APP_USER}/.config/opencode/opencode.json"
if [ ! -f "$OCFG" ]; then
  mkdir -p "$(dirname "$OCFG")"
  cat > "$OCFG" <<JSON
{
  "\$schema": "https://opencode.ai/config.json",
  "mcp": {
    "vectorcraft": { "type": "local", "command": ["/usr/local/bin/vectorcraft-cli", "mcp"], "enabled": true },
    "solidcraft":  { "type": "local", "command": ["/usr/local/bin/solidcraft-cli", "mcp"], "enabled": true }
  }
}
JSON
  chown -R "${APP_USER}:${APP_USER}" "/home/${APP_USER}/.config"
fi

# ------------------------------------------------------------------ summary
cat <<EOF

────────────────────────────────────────────────────────────
 devbox ready.  App user: ${APP_USER}   (unprivileged; root only installed pkgs)
 tools (as ${APP_USER}):  opencode, claude, uv, hyperframes,
                          whisper-cli, vectorcraft-cli, solidcraft-cli
 browser: /usr/bin/chromium
 whisper model: ${WMODEL_PATH}

 First login (do once, as ${APP_USER}):
   su - ${APP_USER} -c 'claude auth login'
   su - ${APP_USER} -c 'opencode auth login'

 MCP: vectorcraft + solidcraft registered for claude and opencode
 T3 Code lives on your control-plane machine; point it at this box over SSH.
────────────────────────────────────────────────────────────
EOF
