#!/usr/bin/env bash
# create-lxc.sh — run on the PROXMOX HOST as root.
#
# Creates a ready-to-use unprivileged Debian 13 LXC agent devbox:
#
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main/create-lxc.sh)"
#   NAME=my-devbox bash -c "$(curl -fsSL https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main/create-lxc.sh)"
#
# Optional: NAME (devbox) CTID (next free) CORES (2) MEM (4096) DISK (24) STORAGE (local-lvm) BRIDGE (vmbr0)
set -euo pipefail

NAME="${NAME:-devbox}"
CTID="${CTID:-$(pvesh get /cluster/nextid)}"
CORES="${CORES:-2}"
MEM="${MEM:-4096}"
DISK="${DISK:-24}"
STORAGE="${STORAGE:-local-lvm}"
BRIDGE="${BRIDGE:-vmbr0}"
RAW="https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main"

PROVISION="$(mktemp)"; trap 'rm -f "$PROVISION"' EXIT
curl -fsSL "$RAW/provision.sh" -o "$PROVISION"

echo "==> Debian 13 template"
pveam update >/dev/null
TPL="$(pveam available --section system | awk '$2 ~ /^debian-13-standard_.*_amd64\.tar/ {t=$2} END {print t}')"
[ -n "$TPL" ] || { echo "!! debian-13-standard not available" >&2; exit 1; }
grep -q "$TPL" <<<"$(pveam list local)" || pveam download local "$TPL"

echo "==> Creating CT $CTID '$NAME' ($CORES vCPU / $MEM MB / $DISK GB)"
pct create "$CTID" "local:vztmpl/$TPL" \
  --hostname "$NAME" \
  --cores "$CORES" --memory "$MEM" --swap 512 \
  --rootfs "$STORAGE:$DISK" \
  --net0 "name=eth0,bridge=$BRIDGE,ip=dhcp" \
  --unprivileged 1 --features nesting=1 \
  --description "Agent devbox — github.com/shakedlokits/proxmox-templates"
pct start "$CTID"

for _ in $(seq 1 30); do
  pct exec "$CTID" -- getent hosts deb.debian.org >/dev/null 2>&1 && break
  sleep 2
done

echo "==> Provisioning (takes a while: whisper.cpp compiles)"
pct push "$CTID" "$PROVISION" /root/provision.sh
pct exec "$CTID" -- bash /root/provision.sh
pct exec "$CTID" -- rm -f /root/provision.sh

cat <<EOF

==> CT $CTID '$NAME' is ready.
Sign in once:  pct enter $CTID  ->  claude auth login ; opencode auth login
EOF
