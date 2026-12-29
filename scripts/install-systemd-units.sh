#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SYSTEM_UNIT="$ROOT/systemd/glow.service"
USER_UNIT="$ROOT/systemd/glow-user@.service"
SYSTEM_DEST="/etc/systemd/system/glow.service"
USER_DEST="$HOME/.config/systemd/user/glow-user@.service"

if [[ ! -f "$SYSTEM_UNIT" || ! -f "$USER_UNIT" ]]; then
  printf 'Glow systemd unit files were not found in: %s/systemd\n' "$ROOT" >&2
  exit 1
fi

sudo install -Dm644 "$SYSTEM_UNIT" "$SYSTEM_DEST"
install -Dm644 "$USER_UNIT" "$USER_DEST"
sudo systemctl daemon-reload
systemctl --user daemon-reload

# Older Glow versions created the system profile directory as 0700. The
# panel needs to list profile names without reading the root-owned secrets.
if [[ -d /etc/glow/profiles ]]; then
  sudo chmod 0755 /etc/glow/profiles
  sudo find /etc/glow/profiles -maxdepth 1 -type f -name '*.vless' -exec chmod 0600 {} +
fi

printf 'Installed Glow system service: %s\n' "$SYSTEM_DEST"
printf 'Installed Glow user service: %s\n' "$USER_DEST"
printf 'Existing enablement is preserved. The system service defaults to profile "default".\n'
