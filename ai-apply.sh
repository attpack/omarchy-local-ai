#!/usr/bin/env bash
# =============================================================================
#  ai-apply.sh — apply the AI's model decision + generate the deploy script.
#
#  Route 2: "AI decides, scripts do." This reads the recorded decision
#  (model-decision.env). If a swap was chosen it confirms first (a swap pulls
#  gigabytes), pulls the model, repoints the alias, and loads it. Then it
#  generates the reviewable deploy-final.sh via make-deploy. It never edits the
#  OS directly — the OS configuration lives in deploy-final.sh, which the user
#  reviews and runs.
#
#  Usage:  ai-apply
# =============================================================================
set -euo pipefail

STATE_DIR="$HOME/.local/state/omarchy-local-ai"
STATE_FILE="$STATE_DIR/state.env"
DECISION_FILE="$STATE_DIR/model-decision.env"

[[ -f "$STATE_FILE" ]] || { echo "ERROR: $STATE_FILE not found — run Stage 0 first" >&2; exit 1; }
[[ -f "$DECISION_FILE" ]] || {
  echo "ERROR: no decision recorded ($DECISION_FILE not found)." >&2
  echo "       Run the model-decision step first (the AI calls ai-decide)." >&2
  exit 1
}

# Load machine state + the decision.
set -a
. "$STATE_FILE"
. "$DECISION_FILE"
set +a

: "${DECISION:?model-decision.env missing DECISION}"
: "${ACTIVE_MODEL:?state.env missing ACTIVE_MODEL}"

CURRENT_MODEL="$ACTIVE_MODEL"

# --- Perform the swap if one was decided ------------------------------------
if [[ "$DECISION" == "swap" ]]; then
  [[ -n "${SWAP_TARGET:-}" ]] || { echo "ERROR: DECISION=swap but SWAP_TARGET is empty" >&2; exit 1; }
  if [[ "$SWAP_TARGET" == "$CURRENT_MODEL" ]]; then
    echo "-> Swap target equals the current model ($CURRENT_MODEL); nothing to swap."
  else
    echo ""
    echo "Model decision: SWAP"
    echo "    current: $CURRENT_MODEL"
    echo "    target:  $SWAP_TARGET"
    echo ""
    # A swap downloads gigabytes — confirm on the tty. Default YES (bare Enter).
    # With no tty we cannot confirm, so for safety we do NOT swap.
    reply=""
    have_tty=0
    if (exec </dev/tty) 2>/dev/null; then
      have_tty=1
      printf 'Pull %s now? [Y/n] ' "$SWAP_TARGET"
      read -r reply < /dev/tty 2>/dev/null || reply=""
    fi
    if (( ! have_tty )); then
      echo "-> No terminal to confirm the swap; keeping $CURRENT_MODEL for safety."
      echo "   Re-run 'ai-apply' from a terminal to pull $SWAP_TARGET."
    elif [[ "$reply" =~ ^[Nn] ]]; then
      echo "-> Swap declined; keeping $CURRENT_MODEL."
    else
      echo "-> Pulling $SWAP_TARGET (downloads gigabytes; may take a while)..."
      lemonade pull "$SWAP_TARGET" || { echo "ERROR: 'lemonade pull $SWAP_TARGET' failed" >&2; exit 1; }
      lemonade alias add "$ALIAS_NAME" "$SWAP_TARGET" 2>/dev/null || true
      lemonade load "$SWAP_TARGET" 2>/dev/null \
        || echo "NOTE: could not auto-load; start it with: lemonade load $SWAP_TARGET"
      # Record the new active model so make-deploy bakes in the right one.
      sed -i "s|^ACTIVE_MODEL=.*|ACTIVE_MODEL=$SWAP_TARGET|" "$STATE_FILE"
      echo "-> Swapped $CURRENT_MODEL -> $SWAP_TARGET (alias '$ALIAS_NAME' repointed + loaded)."
    fi
  fi
fi

# --- Generate the reviewable deploy script ----------------------------------
echo ""
if command -v make-deploy >/dev/null 2>&1; then
  make-deploy
elif [[ -x "$HOME/.local/bin/make-deploy" ]]; then
  "$HOME/.local/bin/make-deploy"
else
  echo "ERROR: make-deploy not found (expected in ~/.local/bin)" >&2
  exit 1
fi

echo ""
echo "=== Apply complete ==="
echo "deploy-final.sh is ready. It holds the OS configuration (login service,"
echo "shell helpers, IDE wiring). Review it, then run:"
echo ""
echo "    check-deploy && bash $STATE_DIR/deploy-final.sh"