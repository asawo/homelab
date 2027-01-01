#!/bin/sh
# Installs the E-Ink Dashboard integration. Runs inside the Home Assistant
# container (see `just install-kindle-renderer`), then needs an HA restart.
set -eu

VERSION=0.10.0
SHA256=f50e13e8580b07a0b7a850112e35e4ff0565a4ec44f3f68f2d2506a8d8b320e9
DEST=/config/custom_components/eink_dashboard

if [ -e "$DEST" ]; then
  echo "$DEST already exists, remove it first to reinstall" >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -sfL -o "$work/eink_dashboard.zip" \
  "https://github.com/cryptomilk/hass-eink-dashboard/releases/download/v$VERSION/eink_dashboard.zip"
echo "$SHA256  $work/eink_dashboard.zip" | sha256sum -c -
mkdir -p "$work/eink_dashboard" "$(dirname "$DEST")"
unzip -q "$work/eink_dashboard.zip" -d "$work/eink_dashboard"
mv "$work/eink_dashboard" "$DEST"
echo "Installed E-Ink Dashboard $VERSION"
