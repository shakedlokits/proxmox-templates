#!/usr/bin/env bash
# create-lxc.sh — run on the PROXMOX HOST as root.
#
# Creates an unprivileged Debian 13 LXC, runs provision.sh in it, then turns
# it into a Proxmox template you clone devboxes from.
#
#   SSH_PUBKEY="ssh-ed25519 AAAA... t3" \
#     bash -c "$(curl -fsSL https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main/create-lxc.sh)"
#
# SSH_PUBKEY: the public key of the machine that runs T3 Code; it may log in as `dev`.
# Optional:   CTID (9000) CORES (2) MEM (3072) DISK (24) STORAGE (local-lvm) BRIDGE (vmbr0)
set -euo pipefail

: "${SSH_PUBKEY:?set SSH_PUBKEY to the T3 machine public key}"
CTID="${CTID:-9000}"
CORES="${CORES:-2}"
MEM="${MEM:-3072}"
DISK="${DISK:-24}"
STORAGE="${STORAGE:-local-lvm}"
BRIDGE="${BRIDGE:-vmbr0}"
RAW="https://raw.githubusercontent.com/shakedlokits/proxmox-templates/main"

pct status "$CTID" >/dev/null 2>&1 && { echo "!! CT $CTID already exists" >&2; exit 1; }

PROVISION="$(mktemp)"; trap 'rm -f "$PROVISION"' EXIT
curl -fsSL "$RAW/provision.sh" -o "$PROVISION"

echo "==> Debian 13 template"
pveam update >/dev/null
TPL="$(pveam available --section system | awk '$2 ~ /^debian-13-standard/ {t=$2} END {print t}')"
[ -n "$TPL" ] || { echo "!! debian-13-standard not available" >&2; exit 1; }
grep -q "$TPL" <<<"$(pveam list local)" || pveam download local "$TPL"

echo "==> Creating CT $CTID ($CORES vCPU / $MEM MB / $DISK GB)"
pct create "$CTID" "local:vztmpl/$TPL" \
  --hostname devbox \
  --cores "$CORES" --memory "$MEM" --swap 512 \
  --rootfs "$STORAGE:$DISK" \
  --net0 "name=eth0,bridge=$BRIDGE,ip=dhcp" \
  --unprivileged 1 --features nesting=1 \
  --description "Agent devbox template — github.com/shakedlokits/proxmox-templates"
pct start "$CTID"

for _ in $(seq 1 30); do
  pct exec "$CTID" -- getent hosts deb.debian.org >/dev/null 2>&1 && break
  sleep 2
done

echo "==> Provisioning (takes a while: whisper.cpp compiles)"
pct push "$CTID" "$PROVISION" /root/provision.sh
pct exec "$CTID" -- env SSH_PUBKEY="$SSH_PUBKEY" bash /root/provision.sh

echo "==> Converting to template"
# Clones must not share SSH host keys / machine-id: Debian regenerates both on
# a clone's first boot when they are cleared here.
pct exec "$CTID" -- bash -c 'apt-get clean; rm -f /root/provision.sh /etc/ssh/ssh_host_*; echo uninitialized > /etc/machine-id'
pct stop "$CTID"
pct template "$CTID"

cat <<EOF

==> Template $CTID ready. New devbox:
  pct clone $CTID 101 --full --hostname dev-01 && pct start 101
Then log in once as dev:  ssh dev@<ip>  ->  claude auth login ; opencode auth login
EOF
