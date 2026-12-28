#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIN_MEM_GB=8
HOST="127.0.0.1"
PORT="13305"  # fallback; real value is read from `lemonade config` below
ENDPOINT="http://${HOST}:${PORT}/v1"
ALIAS_NAME="omarchy-coding"
STATE_DIR="$HOME/.local/state/omarchy-local-ai"
STATE_FILE="$STATE_DIR/state.env"
PROMPT_DST="$STATE_DIR/stage1-decision-prompt.md"

mkdir -p "$STATE_DIR" "$HOME/.config/environment.d" "$HOME/.hermes"

# Built-in rollback checkpoint (no third-party backup tools)
checkpoint() {
  local label="${1:-pre-edit}"
  local stamp
  stamp="$(date +%Y%m%d-%H%M%S)"
  local backup_dir="$STATE_DIR/backups/${stamp}-${label}"
  mkdir -p "$backup_dir"

  echo "=== Creating rollback checkpoint: ${label} (${stamp}) ==="

  for target in \
    "$HOME/.config/environment.d/ai.conf" \
    "$HOME/.config/systemd/user/omarchy-llm.service" \
    "$HOME/.continue/config.yaml" \
    "$HOME/.continue/config.json" \
    "$HOME/.hermes/MEMORY.md" \
    "$HOME/.hermes/config.yaml" \
    "$HOME/.pi/agent/settings.json" \
    "$HOME/.pi/agent/models.json" \
    "$STATE_FILE"; do
    if [[ -e "$target" ]]; then
      local rel="${target#$HOME/}"
      mkdir -p "$backup_dir/$(dirname "$rel")"
      cp -a "$target" "$backup_dir/$rel"
    fi
  done

  if command -v omarchy-snapshot >/dev/null 2>&1; then
    echo "-> omarchy-snapshot detected. Create a built-in OS snapshot for ${label}? [Y/n]"
    # Read from /dev/tty so the prompt still works when this script is
    # invoked through a pipe (e.g. curl | bash). Note: -r /dev/tty can be
    # true even when it can't be opened, so test an actual open.
    # Default is YES (bare Enter = yes): restore points are the safety net,
    # so the easy path should be the safe path. With no tty we cannot ask,
    # and omarchy-snapshot needs sudo (which cannot prompt without a tty),
    # so we skip rather than hang.
    local reply="" have_tty=0
    if (exec </dev/tty) 2>/dev/null; then
      have_tty=1
      read -r reply < /dev/tty 2>/dev/null || reply=""
    fi
    if (( have_tty )) && [[ ! "$reply" =~ ^[Nn] ]]; then
      omarchy-snapshot create \
        && echo "-> Built-in OS snapshot created (list with: omarchy-snapshot list)." \
        || echo "WARN: omarchy-snapshot create failed; local file backup is still saved."
    fi
  fi

  echo "$backup_dir" > "$STATE_DIR/last-checkpoint.txt"
  echo "Checkpoint saved to: $backup_dir"
}

checkpoint "stage0-start"

# Distinguish discrete VRAM vs. APU/unified GTT without misreading 128GB system RAM
detect_memory() {
  local dgpu_mb=0
  local gtt_mb=0
  local mode="unknown"

  if command -v nvidia-smi >/dev/null 2>&1; then
    local nv_mb
    nv_mb=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | sort -nr | head -n1 || true)
    if [[ -n "${nv_mb:-}" && "$nv_mb" -gt "$dgpu_mb" ]]; then
      dgpu_mb=$nv_mb
      mode="discrete-nvidia"
    fi
  fi

  # Per-card dedicated VRAM, trying the sysfs layouts of each driver:
  #  - amdgpu:            device/mem_info_vram_total
  #  - i915 (Arc dGPU):   device/mem_info_vram_total or device/lmem_total_bytes
  #  - xe (Arc B-series): device/tile*/physical_vram_size_bytes,
  #                       device/tile*/memory/physical_vram_size_bytes,
  #                       device/tile*/vram0/total_bytes
  local dev_f mb cand tile_f
  for dev_f in /sys/class/drm/card*/device; do
    [[ -d "$dev_f" ]] || continue
    mb=0
    for cand in \
      "$dev_f/mem_info_vram_total" \
      "$dev_f/lmem_total_bytes"; do
      if [[ -r "$cand" ]]; then
        mb=$(( $(cat "$cand") / 1024 / 1024 ))
        (( mb > 0 )) && break
      fi
    done
    if (( mb == 0 )); then
      for tile_f in "$dev_f"/tile*/physical_vram_size_bytes \
                    "$dev_f"/tile*/memory/physical_vram_size_bytes \
                    "$dev_f"/tile*/vram0/total_bytes; do
        if [[ -r "$tile_f" ]]; then
          mb=$(( $(cat "$tile_f") / 1024 / 1024 ))
          (( mb > 0 )) && break
        fi
      done
    fi
    # Only treat as discrete if plausibly dedicated (>= 8 GB); iGPUs report
    # tiny vis_vram apertures or nothing.
    if (( mb >= 8192 && mb > dgpu_mb )); then
      dgpu_mb=$mb
      mode="discrete" # vendor-agnostic; nvidia handled above
    fi
  done

  if (( dgpu_mb == 0 )); then
    for f in /sys/class/drm/card*/device/mem_info_gtt_total; do
      [[ -r "$f" ]] || continue
      local mb=$(( $(cat "$f") / 1024 / 1024 ))
      if (( mb > gtt_mb )); then
        gtt_mb=$mb
        mode="apu-unified"
      fi
    done
  fi

  local usable_gb=0
  if (( dgpu_mb > 0 )); then
    # Round to nearest GB: a "16 GiB" card reports ~16304 MiB usable after
    # kernel reservations; truncation would wrongly report 15 GB and fail
    # the minimum check.
    usable_gb=$(( (dgpu_mb + 512) / 1024 ))
  elif (( gtt_mb > 0 )); then
    local raw_gb=$(( (gtt_mb + 512) / 1024 ))
    if (( raw_gb > 48 )); then
      usable_gb=$(( raw_gb - 24 ))
    else
      usable_gb=$raw_gb
    fi
  fi

  echo "${mode}:${usable_gb}"
}

MEM_INFO=$(detect_memory)
GPU_MODE="${MEM_INFO%%:*}"
USABLE_GB="${MEM_INFO##*:}"

# Preserve Stage 1 progress across re-runs/upgrades: the 1-swap cap must
# survive an installer re-run, otherwise Stage 1 could swap a second time.
PRESERVED_SWAPS=0
if [[ -f "$STATE_FILE" ]]; then
  _old_swaps="$(grep -E '^STAGE1_SWAPS=' "$STATE_FILE" | cut -d= -f2 || true)"
  if [[ "$_old_swaps" =~ ^[0-9]+$ ]]; then
    PRESERVED_SWAPS="$_old_swaps"
    (( PRESERVED_SWAPS > 0 )) && echo "-> Preserving Stage 1 progress from previous install (STAGE1_SWAPS=${PRESERVED_SWAPS})."
  fi
fi

echo "Detected mode: $GPU_MODE | Usable AI memory: ${USABLE_GB} GB"
if (( USABLE_GB < MIN_MEM_GB )); then
  echo "ERROR: Usable AI memory (${USABLE_GB} GB) is below the ${MIN_MEM_GB} GB minimum." >&2
  echo "If this is an APU (e.g., Strix Halo), check BIOS UMA / kernel ttm.pages_limit or amdgpu.gttsize." >&2
  exit 1
fi

# The package `lemonade-server` provides the `lemonade` CLI and the `lemond`
# server binary (there is no `lemonade-server` binary).
if ! command -v lemonade >/dev/null 2>&1; then
  echo "ERROR: Lemonade CLI not found in PATH." >&2
  echo "       Install it with: sudo pacman -S --needed lemonade-server" >&2
  echo "       (or see https://github.com/lemonade-sdk/lemonade)" >&2
  exit 1
fi

# Use Lemonade's configured port (package default is 13305), not a hardcoded
# one — machines differ.
_detected_port="$(lemonade config 2>/dev/null | awk '$1 == "port" && $2 ~ /^[0-9]+$/ {print $2; exit}' || true)"
[[ -n "$_detected_port" ]] && PORT="$_detected_port"
ENDPOINT="http://${HOST}:${PORT}/v1"
echo "-> Lemonade endpoint: ${ENDPOINT}"

# The catalog query (and model pull) talk to the Lemonade server, which is
# not running on a fresh install. Start it if needed: prefer the systemd user
# unit shipped by the package (lemond.service — survives reboots), falling
# back to a background process.
if ! curl -sf "${ENDPOINT}/models" >/dev/null 2>&1; then
  server_ready=0
  if systemctl --user list-unit-files 2>/dev/null | grep -q '^lemond.service'; then
    echo "-> Lemonade server not running; enabling systemd user unit (lemond)..."
    if systemctl --user enable --now lemond >/dev/null 2>&1; then
      for _ in $(seq 1 30); do
        curl -sf "${ENDPOINT}/models" >/dev/null 2>&1 && { server_ready=1; break; }
        sleep 1
      done
    fi
  fi
  if (( ! server_ready )) && command -v lemond >/dev/null 2>&1; then
    echo "-> Falling back to background lemond process..."
    nohup lemond >"$STATE_DIR/lemonade-server.log" 2>&1 &
    disown 2>/dev/null || true
    for _ in $(seq 1 30); do
      curl -sf "${ENDPOINT}/models" >/dev/null 2>&1 && { server_ready=1; break; }
      sleep 1
    done
  fi
  if (( server_ready )); then
    echo "-> Lemonade server is up."
  else
    echo "WARN: server did not come up within 30s; see $STATE_DIR/lemonade-server.log" >&2
  fi
fi

if (( USABLE_GB >= 24 )); then
  TIER="tier-c-large"
elif (( USABLE_GB >= 16 )); then
  TIER="tier-b-mid"
else
  TIER="tier-a-8gb"
fi

# Pick the starter model dynamically from the live Lemonade catalog instead
# of hard-coding names. This first download is a STAGING default, not a final
# decision: Stage 1 is run by the local AI itself and does the real fitness
# research (hardware facts, live benchmarks, user intent) — it decides whether
# to replace the starter (capped at 1 swap). So the picker optimizes for a
# robust, fast, sensible starting point on unknown hardware.
#
# Policy: the model must fit *dedicated* memory with a reserve left for the
# KV cache, compute buffers, and the agent's own prompt budget. Reserve =
# ~25% of usable memory, minimum 4 GB. Among candidates that fit, score by:
#   - family tool-calling reputation (Qwen3.x / gpt-oss proven; legacy weak)
#   - MoE active params (A3B etc.): fast decode + graceful RAM offload
#   - coder specialization (small bonus: this is a coding AND OS tool)
#   - quant quality (Q8 > Q6 > Q5 > Q4_K_XL > Q4_K_M)
#   - fit headroom: the sweet spot is 60-80% of budget, NOT 100% — bigger
#     does not mean better for agentic use; decode speed and KV-cache room
#     matter more than raw parameter count. >85% fill is penalized.
#   Above 32 GB usable, flagship-first: no headroom penalty, reward capacity.
#   Quality floor: >= 3B params when parseable from the name (no toys).
#   Recipe must be exactly "llamacpp": llamacpp-hrx is excluded (AMD
#   experimental runtime, gfx1100/gfx1150/gfx1151 only, narrow model support).
# Only if nothing fits do we fall back to hybrid offload (VRAM + system RAM)
# and say so loudly. Stage 1 then runs the real fitness checks and may swap.
# Override with: STARTER_MODEL=<name> ./stage0-bootstrap.sh
select_starter_model() {
  local total_gb avail_gb reserve_gb fit_budget hybrid_budget mode
  total_gb=$(( $(awk '/MemTotal/ {print $2}' /proc/meminfo) / 1024 / 1024 ))
  avail_gb=$(( $(awk '/MemAvailable/ {print $2}' /proc/meminfo) / 1024 / 1024 ))

  reserve_gb=$(( USABLE_GB / 4 ))
  (( reserve_gb < 4 )) && reserve_gb=4
  fit_budget=$(( USABLE_GB - reserve_gb ))
  hybrid_budget=$(( USABLE_GB + avail_gb / 2 ))
  (( hybrid_budget > total_gb * 95 / 100 )) && hybrid_budget=$(( total_gb * 95 / 100 ))

  if (( USABLE_GB > 32 )); then mode="flagship"; else mode="consumer"; fi

  # $1 = budget (GB); $2 = mode. Prints "score|fill-dist|size|name" for the
  # best-scoring candidate, or nothing. All signals are parsed from the model
  # name — the only metadata Lemonade exposes (list has name/size/recipe).
  _catalog_pick() {
    lemonade list 2>/dev/null | awk -v budget="$1" -v mode="$2" '
      function famscore(n) {
        if (n ~ /^Qwen4/) return 30
        if (n ~ /^Qwen3\.[68]/) return 28
        if (n ~ /^Qwen3\.5/) return 26
        if (n ~ /^Qwen3-[Cc]oder/) return 24
        if (n ~ /^gpt-oss/) return 25
        if (n ~ /^Devstral/) return 22
        if (n ~ /^Qwen3/) return 22
        if (n ~ /^Qwen2\.5-[Cc]oder/) return 18
        if (n ~ /^GLM-4/) return 16
        if (n ~ /^Mistral-Small/) return 15
        if (n ~ /^Gemma-4/) return 14
        if (n ~ /^LFM2/) return 12
        if (n ~ /^Phi-4/) return 12
        if (n ~ /^DeepSeek/) return 10
        if (n ~ /^SmolLM/) return 8
        if (n ~ /^Llama-3/) return 6
        return 5
      }
      function quant(n) {
        if (n ~ /Q8/) return 4
        if (n ~ /Q6/) return 3
        if (n ~ /Q5_K/) return 2
        if (n ~ /Q4_K_XL|UD-Q4K/) return 1
        return 0
      }
      $4 == "llamacpp" && $3 ~ /^[0-9.]+$/ {
        name = $1; size = $3 + 0
        if (name ~ /-MTP|[Oo]mni|-VL|[Ii]mage|[Aa]udio|[Ss]peech|[Tt][Tt][Ss]|[Ee]mbed|[Rr][Nn][Nn][Tt]|[Ss]afety|[Rr]epool|prompt-[Rr]outer|sanity|[Gg]iga3|MiniCPM-[Vv]/) next
        if (size > budget) next
        total = -1; active = -1
        if (match(name, /[0-9]+(\.[0-9]+)?[Bb]/)) {
          tok = substr(name, RSTART, RLENGTH); gsub(/[Bb]/, "", tok); total = tok + 0
        }
        if (match(name, /A[0-9]+(\.[0-9]+)?B/)) {
          tok = substr(name, RSTART + 1, RLENGTH - 2); active = tok + 0
        }
        if (total >= 0 && total < 3) next
        s = famscore(name)
        if (name ~ /[Cc]oder/ || name ~ /[Dd]evstral/) s += 3
        if (active >= 0) { if (active <= 4) s += 8; else if (active <= 6) s += 4 }
        else if (total >= 0 && total <= 9) s += 3
        if (active < 0 && total > 20) s -= 4
        s += quant(name)
        frac = size / budget
        if (mode == "flagship") {
          cap = (total > 0 ? total / 5 : 0); if (cap > 12) cap = 12
          s += cap
        } else {
          if (frac > 0.85) s -= 8
          else if (frac >= 0.60) s += 12
          else if (frac >= 0.45) s += 8
          else if (frac >= 0.30) s += 6
          else s += 2
        }
        fd = frac - 0.70; if (fd < 0) fd = -fd
        printf "%.1f|%.2f|%.2f|%s\n", s, fd, size, name
      }' | sort -t"|" -k1,1nr -k2,2n -k3,3nr | head -1 || true
  }

  local catalog pick_name pick_size pick_pct
  catalog="$(_catalog_pick "$fit_budget" "$mode")"
  if [[ -n "$catalog" ]]; then
    pick_name="$(cut -d"|" -f4 <<<"$catalog")"
    pick_size="$(cut -d"|" -f3 <<<"$catalog")"
    pick_pct="$(awk -v s="$pick_size" -v b="$fit_budget" 'BEGIN { printf "%d", s / b * 100 }')"
    STARTER_MODEL="$pick_name"
    echo "Catalog pick: ${STARTER_MODEL} (${pick_size} GB = ${pick_pct}% of the ${fit_budget} GB budget, ${mode} mode)"
    echo "  Staging default — Stage 1 researches fitness and may replace it (1 swap)."
    return 0
  fi

  # Nothing fits dedicated memory: fall back to hybrid offload, loudly.
  catalog="$(_catalog_pick "$hybrid_budget" "$mode")"
  if [[ -z "$catalog" ]]; then
    if ! lemonade list >/dev/null 2>&1; then
      echo "ERROR: Could not query the Lemonade catalog." >&2
      echo "       Is the Lemonade server running? (systemctl --user start lemond)" >&2
    else
      echo "ERROR: No llamacpp model in the Lemonade catalog fits even the hybrid budget (${hybrid_budget} GB)." >&2
    fi
    echo "       Or override manually: STARTER_MODEL=<model-name> $0" >&2
    return 1
  fi
  pick_name="$(cut -d"|" -f4 <<<"$catalog")"
  pick_size="$(cut -d"|" -f3 <<<"$catalog")"
  STARTER_MODEL="$pick_name"
  echo "WARN: no model fits dedicated memory (${fit_budget} GB budget);" >&2
  echo "      falling back to ${STARTER_MODEL} (${pick_size} GB) which will offload" >&2
  echo "      into system RAM — slower, and cache headroom is tight." >&2
}

# Preserve the active model across re-runs/upgrades: once a starter model is
# installed (and Stage 1 may have settled on it), an installer re-run must not
# silently swap it. Deliberate paths to a different model: STARTER_MODEL=
# override, or Stage 1's fitness review (capped at 1 swap).
PRESERVED_MODEL=""
if [[ -f "$STATE_FILE" ]]; then
  _old_model="$(grep -E '^ACTIVE_MODEL=' "$STATE_FILE" | cut -d= -f2 || true)"
  if [[ -n "$_old_model" ]] && lemonade list 2>/dev/null | awk -v m="$_old_model" '$1 == m { found = 1 } END { exit found ? 0 : 1 }'; then
    PRESERVED_MODEL="$_old_model"
  fi
fi

if [[ -n "${STARTER_MODEL:-}" ]]; then
  echo "Using STARTER_MODEL override: ${STARTER_MODEL}"
elif [[ -n "$PRESERVED_MODEL" ]]; then
  STARTER_MODEL="$PRESERVED_MODEL"
  echo "-> Preserving active model from previous install: ${STARTER_MODEL} (STARTER_MODEL=<name> to change)"
else
  select_starter_model || exit 1
fi

echo "Selected starter tier: $TIER | Model: $STARTER_MODEL"

if command -v lemonade >/dev/null 2>&1; then
  if ! lemonade pull "$STARTER_MODEL"; then
    echo "ERROR: 'lemonade pull ${STARTER_MODEL}' failed." >&2
    echo "       Verify the exact name with: lemonade list" >&2
    exit 1
  fi
  lemonade alias add "$ALIAS_NAME" "$STARTER_MODEL" 2>/dev/null || true
fi

# --- Cache sizing based on harness needs ------------------------------------
# Each tier gets a recommended context window. Hermes additionally carries a
# fixed prompt budget (system prompt + skills index + tool schemas) that must
# fit inside the context window, so measure it and use it as a floor.
case "$TIER" in
  tier-a-8gb)   CTX_SIZE=16384 ;;
  tier-b-mid)   CTX_SIZE=32768 ;;
  tier-c-large) CTX_SIZE=65536 ;;
esac

HARNESS="none"
HARNESS_MIN_CTX=0
if command -v hermes >/dev/null 2>&1; then
  hermes_chars="$(hermes prompt-size --json 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
total = sum(d.get(k, {}).get("chars", 0)
            for k in ("system_prompt", "skills_index", "memory", "user_profile"))
total += d.get("tools", {}).get("json_bytes", 0)
print(total)' 2>/dev/null || echo 0)"
  if [[ "$hermes_chars" =~ ^[0-9]+$ ]] && (( hermes_chars > 0 )); then
    # ~3 chars/token is conservative; add 8k working headroom, round to 4k.
    HARNESS_MIN_CTX=$(( ( hermes_chars / 3 + 8192 + 4095 ) / 4096 * 4096 ))
    if (( HARNESS_MIN_CTX > CTX_SIZE )); then
      echo "-> Hermes fixed prompt budget needs ~${HARNESS_MIN_CTX} ctx; raising recommendation."
      CTX_SIZE=$HARNESS_MIN_CTX
    fi
  fi
fi

# --- Set the default harness (Pi preferred, Hermes fallback) ----------------
configure_harness() {
  # Back up harness configs right before touching them.
  local bdir="$STATE_DIR/backups/$(date +%Y%m%d-%H%M%S)-harness-preconfig"
  mkdir -p "$bdir"
  local f rel
  for f in "$HOME/.pi/agent/settings.json" "$HOME/.pi/agent/models.json" "$HOME/.hermes/config.yaml"; do
    if [[ -e "$f" ]]; then
      rel="${f#$HOME/}"
      mkdir -p "$bdir/$(dirname "$rel")"
      cp -a "$f" "$bdir/$rel"
    fi
  done

  # Route 2: the harness is an explicit user choice, not auto-detect. If both
  # Pi and Hermes are available, ask; otherwise use what exists.
  local have_pi=0 have_hermes=0 choice=""
  command -v pi >/dev/null 2>&1 && have_pi=1
  command -v hermes >/dev/null 2>&1 && have_hermes=1
  if (( have_pi && have_hermes )); then
    local reply="" have_tty=0
    if (exec </dev/tty) 2>/dev/null; then
      have_tty=1
      printf 'Which harness do you want? Pi (Omarchy default) or Hermes? [Pi/Hermes, default Pi]: '
      read -r reply < /dev/tty 2>/dev/null || reply=""
    fi
    case "$(printf '%s' "$reply" | tr '[:upper:]' '[:lower:]')" in
      hermes|h) choice="hermes" ;;
      *)        choice="pi" ;;
    esac
  elif (( have_pi )); then
    choice="pi"
  elif (( have_hermes )); then
    choice="hermes"
  else
    choice="none"
  fi

  if [[ "$choice" == "pi" ]]; then
    HARNESS="pi"
    if python3 - "$ENDPOINT" "$ALIAS_NAME" "$CTX_SIZE" <<'PYEOF'
import json, os, sys
endpoint, alias, ctx = sys.argv[1], sys.argv[2], int(sys.argv[3])
agent = os.path.expanduser("~/.pi/agent")
os.makedirs(agent, exist_ok=True)

# models.json: register the Lemonade provider (merge; keep other models)
mp = os.path.join(agent, "models.json")
data = {}
if os.path.exists(mp):
    try:
        data = json.load(open(mp))
    except Exception:
        data = {}
prov = data.setdefault("providers", {}).setdefault("lemonade", {})
prov.setdefault("name", "Lemonade (local)")
prov["baseUrl"] = endpoint
prov.setdefault("api", "openai-completions")
prov.setdefault("apiKey", "lemonade")
models = prov.setdefault("models", [])
models[:] = [m for m in models if m.get("id") != alias]
models.append({"id": alias, "name": f"{alias} (local)", "contextWindow": ctx})
json.dump(data, open(mp, "w"), indent=2)

# settings.json: make the local model the Pi default
sp = os.path.join(agent, "settings.json")
s = {}
if os.path.exists(sp):
    try:
        s = json.load(open(sp))
    except Exception:
        s = {}
s["defaultProvider"] = "lemonade"
s["defaultModel"] = alias
json.dump(s, open(sp, "w"), indent=2)
print(f"  Pi: defaultProvider=lemonade, defaultModel={alias}, contextWindow={ctx}")
PYEOF
    then
      echo "-> Pi configured as default harness for the local model."
    else
      echo "WARN: could not configure Pi automatically; see WORKFLOWS.md." >&2
    fi
  elif [[ "$choice" == "hermes" ]]; then
    HARNESS="hermes"
    local cfg="$HOME/.hermes/config.yaml"
    if [[ -f "$cfg" ]]; then
      sed -i "/^model:/,/^[^[:space:]]/ s/^\([[:space:]]*default:\).*/\1 ${ALIAS_NAME}/" "$cfg"
      sed -i "/^model:/,/^[^[:space:]]/ s/^\([[:space:]]*provider:\).*/\1 lemonade/" "$cfg"
      sed -i "s/^\([[:space:]]*context_length:\).*/\1 ${CTX_SIZE}/" "$cfg"
      echo "-> Hermes config.yaml updated (backup: $bdir). Verify with: hermes status"
    else
      echo "NOTE: Hermes installed but no config.yaml found."
      echo "      Run 'hermes model' and select provider=lemonade, model=${ALIAS_NAME}."
    fi
  else
    echo "NOTE: Neither Pi nor Hermes found. Install one (Pi ships with Omarchy)," >&2
    echo "      then re-run this installer to set it as the default harness."
  fi
}

configure_harness

cat > "$STATE_FILE" <<EOF
STAGE1_SWAPS=$PRESERVED_SWAPS
MAX_SWAPS=1
GPU_MODE=$GPU_MODE
USABLE_GB=$USABLE_GB
TIER=$TIER
ACTIVE_MODEL=$STARTER_MODEL
CTX_SIZE=$CTX_SIZE
HARNESS=$HARNESS
HARNESS_MIN_CTX=$HARNESS_MIN_CTX
ENDPOINT=$ENDPOINT
ALIAS_NAME=$ALIAS_NAME
EOF

cat > "$HOME/.config/environment.d/ai.conf" <<EOF
OPENAI_BASE_URL=$ENDPOINT
LOCAL_LLM_ENDPOINT=$ENDPOINT
LOCAL_LLM_MODEL=$ALIAS_NAME
HERMES_LOCAL_MODEL=$ALIAS_NAME
EOF

if [[ -f "$SCRIPT_DIR/stage1-decision-prompt.md" ]]; then
  cp -a "$SCRIPT_DIR/stage1-decision-prompt.md" "$PROMPT_DST"
fi

# Second restore point: the system is now in a known-good configured state
# (model pulled, cache sized, harness default set). Roll back to here anytime.
checkpoint "stage0-complete"

# Route 2: the AI's only job is the model decision. The prompt is plain
# Markdown any coding agent can run; after it decides, `ai-apply` does the
# rest (confirms any swap, generates deploy-final.sh for review).
if [[ "$HARNESS" == "pi" ]]; then
  echo "Next: launch Pi and run the model-decision prompt:"
  echo "  pi \"\$(cat $PROMPT_DST)\""
  echo "Then: ai-apply"
elif [[ "$HARNESS" == "hermes" ]]; then
  echo "Next: launch Hermes and pass: $PROMPT_DST"
  echo "Then: ai-apply"
else
  echo "NOTE: No harness configured yet. Install Pi (ships with Omarchy) or" >&2
  echo "Hermes, then re-run this installer, and run the model-decision prompt:"
  echo "  $PROMPT_DST"
  echo "Then: ai-apply"
fi

if curl -sf "${ENDPOINT}/models" >/dev/null 2>&1; then
  echo "OK: Local endpoint responding at ${ENDPOINT}/models"
else
  echo "NOTE: Start the server first (e.g., systemctl --user start lemond, or: lemond)"
fi

echo "Stage 0 complete."
