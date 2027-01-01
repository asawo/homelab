#!/usr/bin/env bash
# Copies the dashboard client to a jailbroken Kindle mounted over USB.
# Usage: kindle/setup.sh <image-url> [mount-path]
# Tap "Dashboard Off" on the Kindle before connecting it.
set -euo pipefail

REPO=https://codeberg.org/cryptomilk/kndl-online-screensaver.git
COMMIT=3356a0d75d9a9094f91156f5e40173516db5cefb

url="${1:?Usage: kindle/setup.sh <image-url> [mount-path]}"
mount="${2:-/Volumes/Kindle}"
if [[ ! "$url" =~ ^http://([0-9.]+)(:[0-9]+)?/[A-Za-z0-9/_.-]+$ ]]; then
  echo "Expected an http:// URL with HA's IP address, got: $url" >&2
  exit 1
fi
host="${BASH_REMATCH[1]}"
if [ ! -d "$mount/documents" ]; then
  echo "No Kindle at $mount" >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git clone -q "$REPO" "$work/src"
git -C "$work/src" checkout -q "$COMMIT"

ext="$work/out/extensions/onlinescreensaver"
mkdir -p "$ext/log" "$work/out/documents"
cp -R "$work/src/kindle/." "$work/src/LICENSE" "$ext/"

log=/mnt/us/extensions/onlinescreensaver/log/onlinescreensaver.log
sed \
  -e "s|^IMAGE_URI=.*|IMAGE_URI=\"$url\"|" \
  -e "s|^TEST_DOMAIN=.*|TEST_DOMAIN=\"$host\"|" \
  -e 's|^SCHEDULE=.*|SCHEDULE="00:00-06:00=180 06:00-24:00=60"|' \
  -e 's|^DISABLE_WIFI=.*|DISABLE_WIFI=1|' \
  -e 's|^LOGGING=.*|LOGGING=1|' \
  -e "s|^LOGFILE=.*|LOGFILE=$log|" \
  "$work/src/kindle/bin/config.sh" >"$ext/bin/config.sh"

# KUAL doesn't work on current jailbreaks, so these scriptlets replace its menu
scriptlet() {
  printf '#!/bin/sh\n# Name: %s\nsh /mnt/us/extensions/onlinescreensaver/bin/%s.sh\n' \
    "$2" "$3" >"$work/out/documents/$1.sh"
}
scriptlet dashboard-on "Dashboard On" enable
scriptlet dashboard-off "Dashboard Off" disable

# tar without macOS metadata, which would leave ._ files in the Kindle library
COPYFILE_DISABLE=1 tar -C "$work/out" -cf - . | tar -C "$mount" -xmf - --no-same-owner --no-same-permissions
find "$mount/extensions/onlinescreensaver" -name '._*' -type f -delete
rm -f "$mount/extensions/._onlinescreensaver" "$mount/documents/._dashboard-on.sh" "$mount/documents/._dashboard-off.sh"

(cd "$work/out" && find . -type f) | while read -r f; do
  cmp "$work/out/$f" "$mount/$f"
done
sync
echo "Copied and verified. Eject the Kindle, tap Dashboard On, then put it to sleep."
