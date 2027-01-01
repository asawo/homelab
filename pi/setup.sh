#!/bin/bash
set -euo pipefail

# Run once on the Pi (64-bit Raspberry Pi OS Lite) as root:
#   ssh <user>@<pi-ip> 'sudo bash -s' < pi/setup.sh
# Installs Docker + Tailscale, creates /opt/pi and schedules the heartbeat.

if [ "$(dpkg --print-architecture)" != "arm64" ]; then
  echo "Expected 64-bit Raspberry Pi OS (arm64)" >&2
  exit 1
fi

apt-get update && apt-get install -y ca-certificates curl cron

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=arm64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" >/etc/apt/sources.list.d/docker.list

apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

curl -fsSL https://tailscale.com/install.sh | sh

# `just push-pi` connects as the login user, not root
owner="${SUDO_USER:-root}"
install -d -o "$owner" -g "$owner" /opt/pi /opt/pi/gatus
[ "$owner" = root ] || usermod -aG docker "$owner"

cat >/etc/cron.d/pi-heartbeat <<CRON
*/5 * * * * $owner /opt/pi/heartbeat.sh 2>&1 | logger -t pi-heartbeat
CRON

# Raspberry Pi OS disables the memory cgroup, which mem_limit and Beszel's
# container memory stats need.
cmdline=/boot/firmware/cmdline.txt
if [ -f "$cmdline" ] && ! grep -q 'cgroup_enable=memory' "$cmdline"; then
  cp "$cmdline" "$cmdline.bak"
  sed -i '1 s/$/ cgroup_enable=memory cgroup_memory=1/' "$cmdline"
  echo "Enabled the memory cgroup: reboot before starting the stack."
fi

echo "Done. Next:"
echo "  1. sudo tailscale up --accept-dns=false   (keeps the Pi's DNS independent of AdGuard)"
echo "  2. sudo reboot"
echo "  3. just push-pi && just restart-pi        (from the repo)"
