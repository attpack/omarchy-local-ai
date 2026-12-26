#!/usr/bin/env bash
# rollback-last — restore AI user configs from a checkpoint.
#
# Usage:
#   rollback-last              restore the most recent checkpoint
#   rollback-last --list       list available checkpoints (newest first)
#   rollback-last <substring>  restore the newest checkpoint whose name
#                              contains <substring> (e.g. "stage0-start")
#
# Note: this restores files that existed at checkpoint time; it does not
# delete files created after the checkpoint. For a full undo (including
# files the install created), use the omarchy-snapshot restore points.
set -euo pipefail

BACKUPS_DIR="$HOME/.local/state/omarchy-local-ai/backups"
LAST_FILE="$HOME/.local/state/omarchy-local-ai/last-checkpoint.txt"

if [[ "${1:-}" == "--list" || "${1:-}" == "-l" ]]; then
  if [[ ! -d "$BACKUPS_DIR" ]]; then
    echo "No checkpoints found in $BACKUPS_DIR" >&2
    exit 1
  fi
  echo "Available checkpoints (newest first):"
  ls -1rd "$BACKUPS_DIR"/*/ 2>/dev/null | head -20 | while read -r d; do
    marker=""
    if [[ -f "$LAST_FILE" && "$(cat "$LAST_FILE")" == "${d%/}" ]]; then
      marker="  <- last (default for rollback-last)"
    fi
    printf '  %s%s\n' "$(basename "${d%/}")" "$marker"
  done
  exit 0
fi

if [[ ! -d "$BACKUPS_DIR" ]]; then
  echo "ERROR: No checkpoints directory: $BACKUPS_DIR" >&2
  exit 1
fi

SELECTOR="${1:-}"
BACKUP_DIR=""
if [[ -n "$SELECTOR" ]]; then
  BACKUP_DIR="$(ls -1rd "$BACKUPS_DIR"/*"${SELECTOR}"*/ 2>/dev/null | head -1)"
  BACKUP_DIR="${BACKUP_DIR%/}"
  if [[ -z "$BACKUP_DIR" || ! -d "$BACKUP_DIR" ]]; then
    echo "ERROR: No checkpoint matching '$SELECTOR' in $BACKUPS_DIR" >&2
    echo "       List them with: rollback-last --list" >&2
    exit 1
  fi
else
  if [[ ! -f "$LAST_FILE" ]]; then
    echo "ERROR: No checkpoint recorded at $LAST_FILE" >&2
    exit 1
  fi
  BACKUP_DIR="$(cat "$LAST_FILE")"
  if [[ ! -d "$BACKUP_DIR" ]]; then
    echo "ERROR: Backup directory missing: $BACKUP_DIR" >&2
    exit 1
  fi
fi

echo "Restoring AI user configs from: $BACKUP_DIR"
cp -a "$BACKUP_DIR"/. "$HOME"/
systemctl --user daemon-reload 2>/dev/null || true

echo "Done. User-level configs restored."
echo "If you also need a full OS rollback (root filesystem):"
echo "  omarchy-snapshot list"
echo "  omarchy-snapshot restore <number>"