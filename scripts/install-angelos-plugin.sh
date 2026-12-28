#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SOURCE="$ROOT/angelos-plugin"
DEST="$HOME/.config/angelos/plugins/glow"

if [[ ! -f "$SOURCE/manifest.json" ]]; then
  printf 'Glow plugin files were not found in: %s\n' "$SOURCE" >&2
  exit 1
fi

mkdir -p "$DEST"
cp -a "$SOURCE/." "$DEST/"

if command -v python3 >/dev/null 2>&1; then
  python3 -m json.tool "$DEST/manifest.json" >/dev/null
else
  printf 'python3 is required to validate manifest.json\n' >&2
  exit 1
fi

printf 'Installed Glow plugin to %s\n' "$DEST"

if command -v qs >/dev/null 2>&1; then
  if qs -c angelos ipc call angelos reload; then
    printf 'AngelOS shell reloaded; plugin registry will be rescanned.\n'
  else
    printf 'Files are installed, but the running AngelOS shell could not be reached.\n'
    printf 'Reload Quickshell or log out and back in to rescan plugins.\n'
  fi
else
  printf 'The qs command was not found. Reload Quickshell or log out and back in to rescan plugins.\n'
fi
