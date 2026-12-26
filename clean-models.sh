#!/usr/bin/env bash
# clean-models — remove downloaded Lemonade models that are no longer in use.
#
# "In use" means: the ACTIVE_MODEL recorded in state.env, plus the target of
# every registered Lemonade alias. Everything else downloaded is a candidate.
#
# Models live in the HuggingFace cache (~/.cache/huggingface/hub), so this
# removes the matching models--<org>--<name> directories. Lemonade's CLI has
# no delete command; this is the safe equivalent.
#
# Usage:
#   clean-models             # list candidates, confirm, delete
#   clean-models --dry-run   # list only, delete nothing
#   clean-models --yes       # delete candidates without asking
set -euo pipefail

HF_HUB="${HF_HOME:-$HOME/.cache/huggingface}/hub"
STATE_FILE="$HOME/.local/state/omarchy-local-ai/state.env"

DRY_RUN=0
ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    --dry-run|-n) DRY_RUN=1 ;;
    --yes|-y)     ASSUME_YES=1 ;;
    -h|--help)    sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "Usage: clean-models [--dry-run] [--yes]" >&2; exit 1 ;;
  esac
done

command -v lemonade >/dev/null 2>&1 || {
  echo "ERROR: lemonade CLI not found in PATH." >&2
  exit 1
}

# --- Build the in-use set ---------------------------------------------------
inuse=" "
if [[ -f "$STATE_FILE" ]]; then
  active_model="$(grep -E '^ACTIVE_MODEL=' "$STATE_FILE" | cut -d= -f2 || true)"
  [[ -n "$active_model" ]] && inuse+="${active_model} "
fi

alias_names=" "
alias_targets=" "
while read -r aname atarget; do
  [[ -z "$aname" ]] && continue
  alias_names+="${aname} "
  alias_targets+="${atarget} "
  inuse+="${atarget} "
done < <(lemonade alias list 2>/dev/null | sed -nE 's/^ +([A-Za-z0-9._-]+) -> ([^ ]+).*/\1 \2/p')

# --- Find unused downloaded models ------------------------------------------
candidates=()
while read -r name downloaded size _rest; do
  [[ "$downloaded" != "Yes" ]] && continue
  case "$alias_names" in *" ${name} "*) continue ;; esac
  case "$inuse" in *" ${name} "*) continue ;; esac
  candidates+=("${name}|${size}")
done < <(lemonade list --downloaded 2>/dev/null | tail -n +3)

if (( ${#candidates[@]} == 0 )); then
  echo "All downloaded models are in use (active model + alias targets). Nothing to clean."
  exit 0
fi

echo "Downloaded but not in use:"
total=0
for entry in "${candidates[@]}"; do
  name="${entry%%|*}"; size="${entry##*|}"
  echo "  - ${name} (${size} GB)"
  total=$(awk -v a="$total" -v b="$size" 'BEGIN {printf "%.1f", a + b}')
done
echo "  Total: ~${total} GB"

if (( DRY_RUN )); then
  echo "(dry run: nothing deleted)"
  exit 0
fi

if (( ! ASSUME_YES )); then
  if ! (exec </dev/tty) 2>/dev/null; then
    echo "No terminal and no --yes: nothing deleted. Re-run with --yes to delete." >&2
    exit 1
  fi
  reply=""
  read -r -p "Delete these ${#candidates[@]} model(s)? [y/N] " reply </dev/tty 2>/dev/null || reply=""
  if [[ ! "$reply" =~ ^[Yy]$ ]]; then
    echo "Cancelled."
    exit 0
  fi
fi

# --- Delete matching HuggingFace cache directories --------------------------
if [[ ! -d "$HF_HUB" ]]; then
  echo "WARN: HuggingFace cache not found at $HF_HUB; nothing to delete." >&2
  exit 0
fi

deleted=0
for entry in "${candidates[@]}"; do
  name="${entry%%|*}"
  # Match models--<org>--<name> exactly (name may contain dots/dashes).
  shopt -s nullglob
  dirs=( "$HF_HUB"/models--*--"$name" )
  shopt -u nullglob
  if (( ${#dirs[@]} == 0 )); then
    echo "SKIP: no cache directory found for ${name} (may be stored elsewhere)."
    continue
  fi
  for dir in "${dirs[@]}"; do
    dir_size=$(du -sh "$dir" 2>/dev/null | cut -f1)
    echo "Deleting ${dir#$HF_HUB/} (${dir_size})..."
    rm -rf "$dir"
    deleted=$(( deleted + 1 ))
  done
done

echo "Done. Removed ${deleted} cache director$( (( deleted == 1 )) && echo y || echo ies)."
echo "Freed space will show in: df -h ~"