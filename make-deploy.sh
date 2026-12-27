#!/usr/bin/env bash
# =============================================================================
#  make-deploy.sh — generate deploy-final.sh from the Stage 1 interview state.
#
#  Why this exists: authoring a multi-hundred-line deploy script inline burns a
#  lot of output tokens and can exhaust the model's context mid-write. So Stage
#  1 does NOT write deploy-final.sh by hand. It runs this generator, which bakes
#  the chosen model / context / endpoint / harness into deploy-final.sh.template
#  and writes a complete, reviewable script. The user then reviews it and runs
#  it (after check-deploy). One command instead of a huge write.
#
#  Usage:  make-deploy            (reads ~/.local/state/omarchy-local-ai/*.env)
# =============================================================================
set -euo pipefail

STATE_DIR="$HOME/.local/state/omarchy-local-ai"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Template lives next to this script, or in the install dir.
TEMPLATE="$HERE/deploy-final.sh.template"
if [[ ! -f "$TEMPLATE" ]]; then
  TEMPLATE="$HOME/.local/share/omarchy-local-ai/deploy-final.sh.template"
fi
[[ -f "$TEMPLATE" ]] || { echo "ERROR: deploy-final.sh.template not found" >&2; exit 1; }

STATE_FILE="$STATE_DIR/state.env"
[[ -f "$STATE_FILE" ]] || { echo "ERROR: $STATE_FILE not found — run Stage 0 first" >&2; exit 1; }

# Load machine state. criteria.env is optional and sourced first so state.env
# always wins for the values the template uses.
set -a
if [[ -f "$STATE_DIR/criteria.env" ]]; then . "$STATE_DIR/criteria.env" || true; fi
. "$STATE_FILE"
set +a

: "${ACTIVE_MODEL:?state.env missing ACTIVE_MODEL}"
: "${ALIAS_NAME:?state.env missing ALIAS_NAME}"
: "${ENDPOINT:?state.env missing ENDPOINT}"
: "${CTX_SIZE:?state.env missing CTX_SIZE}"
: "${HARNESS:?state.env missing HARNESS}"
TIER="${TIER:-unknown}"
USABLE_GB="${USABLE_GB:-unknown}"
GPU_MODE="${GPU_MODE:-unknown}"

OUT="$STATE_DIR/deploy-final.sh"

sed \
  -e "s|{{MODEL}}|${ACTIVE_MODEL}|g" \
  -e "s|{{ALIAS}}|${ALIAS_NAME}|g" \
  -e "s|{{CTX_SIZE}}|${CTX_SIZE}|g" \
  -e "s|{{ENDPOINT}}|${ENDPOINT}|g" \
  -e "s|{{HARNESS}}|${HARNESS}|g" \
  -e "s|{{TIER}}|${TIER}|g" \
  -e "s|{{USABLE_GB}}|${USABLE_GB}|g" \
  -e "s|{{GPU_MODE}}|${GPU_MODE}|g" \
  -e "s|{{DATE}}|$(date +%Y-%m-%d)|g" \
  "$TEMPLATE" > "$OUT"
chmod +x "$OUT"

# Sanity: the generated script must be valid bash.
if ! bash -n "$OUT"; then
  echo "ERROR: generated $OUT failed syntax check" >&2
  exit 1
fi

echo "Wrote $OUT"
echo "  model:    ${ACTIVE_MODEL} (alias ${ALIAS_NAME})"
echo "  context:  ${CTX_SIZE}"
echo "  endpoint: ${ENDPOINT}"
echo "  harness:  ${HARNESS}   tier: ${TIER}   gpu: ${GPU_MODE} (${USABLE_GB} GB)"
echo
echo "Next: review the file, then run:  check-deploy  &&  bash $OUT"