#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SOURCE="$ROOT/polkit-1/rules.d/49-glow.rules"
DEST="/etc/polkit-1/rules.d/49-glow.rules"

if [[ ! -f "$SOURCE" ]]; then
  printf 'Glow Polkit rule was not found: %s\n' "$SOURCE" >&2
  exit 1
fi

if ! id -nG "${SUDO_USER:-$USER}" | tr ' ' '\n' | grep -qx wheel; then
  printf 'The current account must be in the wheel group for passwordless Glow service control.\n' >&2
  printf 'No permission rule was installed.\n' >&2
  exit 1
fi

sudo install -Dm644 "$SOURCE" "$DEST"
printf 'Installed limited Polkit rule: %s\n' "$DEST"
printf 'Only start/stop/restart of glow.service is allowed without a password for active local wheel users.\n'
printf 'Polkit monitors this directory and loads the rule automatically.\n'
