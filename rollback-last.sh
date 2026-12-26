#!/usr/bin/env bash
set -euo pipefail

LAST_FILE="$HOME/.local/state/omarchy-local-ai/last-checkpoint.txt"
if [[ ! -f "$LAST_FILE" ]]; then
  echo "ERROR: No checkpoint recorded at $LAST_FILE" >&2
  exit 1
fi

BACKUP_DIR="$(cat "$LAST_FILE")"
if [[ ! -d "$BACKUP_DIR" ]]; then
  echo "ERROR: Backup directory missing: $BACKUP_DIR" >&2
  exit 1
fi

echo "Restoring AI user configs from: $BACKUP_DIR"
cp -a "$BACKUP_DIR"/. "$HOME"/
systemctl --user daemon-reload 2>/dev/null || true

echo "Done. User-level configs restored."
echo "If you also need a full OS rollback (root filesystem):"
echo "  omarchy-snapshot list"
echo "  omarchy-snapshot restore <number>"
