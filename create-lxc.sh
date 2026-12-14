#!/usr/bin/env bash
# create-lxc.sh — run on the PROXMOX HOST as root.
#
# Creates an unprivileged Debian 13 LXC sized for a 6-core / 16 GB host,
# then pushes provision.sh into it and runs it.
#
# Straight from GitHub (nothing to clone):
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main/create-lxc.sh)"
#   CTID=9001 MEM=4096 bash -c "$(curl -fsSL .../create-lxc.sh)"
#
# From a clone:
#   CTID=9000 ./create-lxc.sh
#
# provision.sh is taken from next to this script if present, otherwise
# downloaded from REPO@REF on GitHub.
#
# Env overrides: CTID, STORAGE, CORES, MEM, DISK, BRIDGE, REPO, REF
set -euo pipefail

CTID="${CTID:-9000}"
STORAGE="${STORAGE:-local-lvm}"
CORES="${CORES:-2}"
MEM="${MEM:-3072}"
DISK="${DISK:-24}"
BRIDGE="${BRIDGE:-vmbr0}"
REPO="${REPO:-shakedlokits/proxmox-templates}"
REF="${REF:-main}"

# Locate provision.sh: local copy first, else GitHub.
HERE=""
[ -n "${BASH_SOURCE[0]:-}" ] && HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROVISION="$(mktemp)"; trap 'rm -f "$PROVISION"' EXIT
if [ -n "$HERE" ] && [ -f "$HERE/provision.sh" ]; then
  cp "$HERE/provision.sh" "$PROVISION"
else
  echo "==> Fetching provision.sh from github.com/${REPO}@${REF}"
  curl -fsSL "https://raw.githubusercontent.com/${REPO}/${REF}/provision.sh" -o "$PROVISION"
fi

echo "==> Refreshing appliance list"
pveam update >/dev/null

TPL_NAME="$(pveam available --section system | awk '$2 ~ /^debian-13-standard/ {print $2; exit}')"
[ -n "${TPL_NAME}" ] || { echo "!! No debian-13-standard template available." >&2; exit 1; }
pveam list local 2>/dev/null | grep -q "${TPL_NAME}" || pveam download local "${TPL_NAME}"

pct status "${CTID}" >/dev/null 2>&1 && { echo "!! CT ${CTID} already exists." >&2; exit 1; }

echo "==> Creating CT ${CTID} (unprivileged, ${CORES} vCPU / ${MEM} MB / ${DISK} GB)"
pct create "${CTID}" "local:vztmpl/${TPL_NAME}" \
  --hostname devbox \
  --cores "${CORES}" --memory "${MEM}" --swap 512 \
  --rootfs "${STORAGE}:${DISK}" \
  --net0 "name=eth0,bridge=${BRIDGE},ip=dhcp" \
  --unprivileged 1 \
  --features nesting=1 \
  --onboot 0 \
  --description "Agent devbox: unprivileged; opencode/claude; node/python/uv; hyperframes; whisper.cpp; vectorcraft/solidcraft CLIs"

pct start "${CTID}"

echo "==> Waiting for network"
for _ in $(seq 1 30); do
  pct exec "${CTID}" -- getent hosts deb.debian.org >/dev/null 2>&1 && break
  sleep 2
done

echo "==> Provisioning CT ${CTID}"
pct push "${CTID}" "$PROVISION" /root/provision.sh
pct exec "${CTID}" -- bash /root/provision.sh

IP="$(pct exec "${CTID}" -- hostname -I 2>/dev/null | awk '{print $1}')"

cat <<EOF

==> CT ${CTID} provisioned, at ${IP:-<dhcp>}

Freeze into a template when happy:
  pct stop ${CTID} && pct template ${CTID}
  pct clone ${CTID} 101 --full --hostname dev-01 && pct start 101
EOF
