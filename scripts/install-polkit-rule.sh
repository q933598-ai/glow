#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SOURCE_RULE="$ROOT/polkit-1/rules.d/49-glow.rules"
SOURCE_POLICY="$ROOT/polkit-1/actions/org.q933598.glow.policy"
DEST_RULE="/etc/polkit-1/rules.d/49-glow.rules"
DEST_POLICY="/usr/share/polkit-1/actions/org.q933598.glow.policy"
USER_NAME="${SUDO_USER:-$USER}"

for source in "$SOURCE_RULE" "$SOURCE_POLICY"; do
  if [[ ! -f "$source" ]]; then
    printf 'Glow Polkit file was not found: %s\n' "$source" >&2
    exit 1
  fi
done

if ! id -nG "$USER_NAME" | tr ' ' '\n' | grep -qx wheel; then
  printf 'The current account must be in the wheel group for passwordless Glow controls.\n' >&2
  printf 'No permission files were installed.\n' >&2
  exit 1
fi

sudo install -Dm644 "$SOURCE_POLICY" "$DEST_POLICY"
sudo install -Dm644 "$SOURCE_RULE" "$DEST_RULE"

# Reload action definitions as well as the watched JavaScript rules.
sudo systemctl restart polkit.service

printf 'Installed Glow Polkit policy: %s\n' "$DEST_POLICY"
printf 'Installed Glow Polkit rule:   %s\n' "$DEST_RULE"
printf 'Active local wheel users can now use the allowlisted Glow commands and control only glow.service without repeated password prompts.\n'
printf 'No general root shell, arbitrary systemd units, or unrelated pkexec programs are authorized.\n'
