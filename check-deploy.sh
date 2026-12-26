#!/usr/bin/env bash
set -euo pipefail

TARGET="${1:-$HOME/.local/state/omarchy-local-ai/deploy-final.sh}"
if [[ ! -f "$TARGET" ]]; then
  echo "ERROR: File not found: $TARGET" >&2
  exit 1
fi

echo "=== Scanning $TARGET ==="
WARN=0

check_pattern() {
  local label="$1"
  local pattern="$2"
  local matches
  matches="$(grep -En "$pattern" "$TARGET" || true)"
  if [[ -n "$matches" ]]; then
    echo "WARN [$label]:"
    echo "$matches" | sed 's/^/  /'
    WARN=1
  fi
}

check_pattern "Non-loopback bind (0.0.0.0)" '0\.0\.0\.0'
check_pattern "Recursive delete (rm -rf)" 'rm[[:space:]]+-rf'
check_pattern "Sudo usage" '\bsudo\b'
check_pattern "Piped remote script" '(curl|wget).*\|\s*(ba)?sh'
check_pattern "Force push / destructive git" 'git[[:space:]]+(push.*--force|reset.*--hard)'
check_pattern "Package removal" 'pacman[[:space:]]+-R'
check_pattern "Direct hyprland.conf overwrite" '>\s*.*hyprland\.conf'
check_pattern "Non-built-in omabackup reference" '\bomabackup\b'

if (( WARN == 0 )); then
  echo "OK: No high-risk patterns detected."
else
  echo "Review the warnings above carefully before executing $TARGET."
  exit 2
fi
