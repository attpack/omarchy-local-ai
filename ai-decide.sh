#!/usr/bin/env bash
# =============================================================================
#  ai-decide.sh — record the AI's model decision.
#
#  Route 2: "AI decides, scripts do." The AI's only job is the judgment call —
#  keep the staged model, or swap to a better fit. It records that decision by
#  calling this helper; it never writes the state files by hand. This script
#  writes criteria.env (the use-case record) and model-decision.env (the
#  keep/swap decision) for ai-apply to consume.
#
#  Usage:
#    ai-decide --keep
#    ai-decide --swap <model> [--use-case <preset>] [--preference <p>]
#              [--vision] [--long-context]
# =============================================================================
set -euo pipefail

STATE_DIR="$HOME/.local/state/omarchy-local-ai"
mkdir -p "$STATE_DIR"

DECISION=""
SWAP_TARGET=""
USE_CASE="general"
PREFERENCE="balanced"
VISION=0
LONG_CONTEXT=0

usage() {
  cat >&2 <<'EOF'
Usage:
  ai-decide --keep
  ai-decide --swap <model> [--use-case <coding|writing|general|desktop>]
            [--preference <speed|balanced|quality>] [--vision] [--long-context]
EOF
  exit 1
}

while (( $# )); do
  case "$1" in
    --keep)         DECISION="keep" ;;
    --swap)         DECISION="swap"
                    [[ -n "${2:-}" ]] || { echo "ERROR: --swap needs a model name" >&2; exit 1; }
                    SWAP_TARGET="$2"; shift ;;
    --use-case)     USE_CASE="${2:-general}"; shift ;;
    --preference)   PREFERENCE="${2:-balanced}"; shift ;;
    --vision)       VISION=1 ;;
    --long-context) LONG_CONTEXT=1 ;;
    -h|--help)      usage ;;
    *)              echo "ERROR: unknown argument: $1" >&2; usage ;;
  esac
  shift
done

[[ -n "$DECISION" ]] || { echo "ERROR: specify --keep or --swap <model>" >&2; usage; }
[[ "$DECISION" != "swap" || -n "$SWAP_TARGET" ]] || { echo "ERROR: --swap needs a target model" >&2; exit 1; }

case "$PREFERENCE" in
  speed|balanced|quality) ;;
  *) echo "WARN: unknown preference '$PREFERENCE'; using 'balanced'" >&2; PREFERENCE="balanced" ;;
esac

# criteria.env — the use-case record. Sourced (never grep-parsed) by
# make-deploy / ai-apply. Single source of truth for "what the user wants".
cat > "$STATE_DIR/criteria.env" <<EOF
# Recorded by ai-decide at $(date -Iseconds)
PRESET=$USE_CASE
PREFERENCE=$PREFERENCE
CAP_VISION=$VISION
CAP_LONG_CONTEXT=$LONG_CONTEXT
CAP_TOOLCALL=1
EOF

# model-decision.env — the decision ai-apply consumes.
cat > "$STATE_DIR/model-decision.env" <<EOF
# Recorded by ai-decide at $(date -Iseconds)
DECISION=$DECISION
SWAP_TARGET=$SWAP_TARGET
USE_CASE=$USE_CASE
PREFERENCE=$PREFERENCE
EOF

echo "Recorded decision: ${DECISION}${SWAP_TARGET:+ -> $SWAP_TARGET}"
echo "  use-case: $USE_CASE   preference: $PREFERENCE   vision: $VISION   long-context: $LONG_CONTEXT"
echo "Wrote criteria.env + model-decision.env to $STATE_DIR"
echo "Next: ai-apply  (confirms any swap, then generates deploy-final.sh for review)"