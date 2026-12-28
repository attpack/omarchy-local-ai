#!/usr/bin/env bash
# omarchy-local-ai installer
#
# Usage (one-liner, no login required):
#   curl -fsSL https://attpack.github.io/omarchy-local-ai/install.sh | bash
#
# Downloads the repo, runs the Stage 0 bootstrap, and installs the helper
# scripts (check-deploy, rollback-last) into ~/.local/bin.
set -euo pipefail

REPO_OWNER="attpack"
REPO_NAME="omarchy-local-ai"
BRANCH="main"
INSTALL_DIR="${HOME}/.local/share/omarchy-local-ai"
BIN_DIR="${HOME}/.local/bin"
TARBALL_URL="https://codeload.github.com/${REPO_OWNER}/${REPO_NAME}/tar.gz/refs/heads/${BRANCH}"

echo "=== omarchy-local-ai installer ==="

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "ERROR: This installer is for Linux (Omarchy)." >&2
  exit 1
fi

# --- Pre-flight: check for pending system updates -------------------------
# Fresh Omarchy builds often have pending updates. Kernel/firmware updates
# require a reboot, so we offer to run `omarchy update` and then stop for a
# reboot before continuing.
has_tty() { (exec </dev/tty) 2>/dev/null; }

ask_yes_no() {
  # $1 = prompt, $2 = default (y|n). Sets REPLY_YES=1/0. Only call when has_tty.
  # Note: prompt is printed with printf because `read -p` writes it to stderr,
  # which we must not redirect; and this function always returns 0 so that
  # `set -e` in the caller does not abort on a "no" answer.
  local prompt="$1" default="${2:-n}" reply=""
  REPLY_YES=0
  printf '%s' "$prompt" >&2
  read -r reply </dev/tty 2>/dev/null || reply=""
  [[ -z "$reply" ]] && reply="$default"
  if [[ "$reply" =~ ^[Yy]$ ]]; then
    REPLY_YES=1
  fi
  return 0
}

preflight_updates() {
  if [[ "${SKIP_UPDATE_CHECK:-0}" == "1" ]]; then
    echo "-> Update check skipped (SKIP_UPDATE_CHECK=1)."
    return 0
  fi
  if ! command -v pacman >/dev/null 2>&1; then
    echo "-> NOTE: pacman not found; skipping update check."
    return 0
  fi

  local updates=""
  if command -v checkupdates >/dev/null 2>&1; then
    updates="$(checkupdates 2>/dev/null || true)"
  else
    updates="$(pacman -Qu 2>/dev/null || true)"
  fi

  if [[ -z "$updates" ]]; then
    echo "-> System packages are up to date."
    return 0
  fi

  local count kernel_pkgs
  count=$(printf '%s\n' "$updates" | wc -l)
  kernel_pkgs=$(printf '%s\n' "$updates" | grep -icE '^(linux|linux-[a-z0-9-]+|linux-firmware|linux-headers) ' || true)

  echo "-> Pending updates: ${count}"
  printf '%s\n' "$updates" | sed 's/^/     /' | head -n 20
  (( count > 20 )) && echo "     ... ($(( count - 20 )) more)"

  local update_cmd=""
  if command -v omarchy >/dev/null 2>&1; then
    update_cmd="omarchy update"
  fi

  if (( kernel_pkgs > 0 )); then
    echo ""
    echo "Kernel/firmware updates are pending (${kernel_pkgs} packages)." 
    echo "A reboot is required after applying them before this install is safe."
    if has_tty && [[ -n "$update_cmd" ]]; then
      ask_yes_no "    Run '${update_cmd}' now? [Y/n] " y
      if (( REPLY_YES )); then
        # sudo/omarchy will prompt on the tty
        eval "$update_cmd" </dev/tty || {
          echo "ERROR: update failed; fix it and re-run the installer." >&2
          exit 1
        }
        echo ""
        echo "=== Update applied. Please reboot, then re-run this installer: ==="
        echo "    curl -fsSL https://attpack.github.io/omarchy-local-ai/install.sh | bash"
        exit 0
      fi
      echo "WARN: continuing WITHOUT the kernel update, against recommendation." >&2
    elif [[ -n "$update_cmd" ]]; then
      echo "ERROR: run '${update_cmd}', reboot, then re-run this installer." >&2
      echo "       To skip this check: curl -fsSL <url> | SKIP_UPDATE_CHECK=1 bash" >&2
      exit 1
    else
      echo "ERROR: run 'sudo pacman -Syu', reboot, then re-run this installer." >&2
      echo "       To skip this check: curl -fsSL <url> | SKIP_UPDATE_CHECK=1 bash" >&2
      exit 1
    fi
    return 0
  fi

  # Non-kernel updates only: offer, but don't block.
  echo ""
  echo "WARN: ${count} non-kernel updates are pending."
  if has_tty && [[ -n "$update_cmd" ]]; then
    ask_yes_no "    Run '${update_cmd}' now? [y/N] " n
    if (( REPLY_YES )); then
      eval "$update_cmd" </dev/tty || echo "WARN: update failed; continuing anyway." >&2
    else
      echo "    Continuing without updating (recommended: ${update_cmd})." >&2
    fi
  else
    echo "    Recommended before installing: ${update_cmd:-sudo pacman -Syu}" >&2
    echo "    (non-interactive: continuing; SKIP_UPDATE_CHECK=1 silences this)" >&2
  fi
}

preflight_updates

# Lemonade is required for Stage 0. Offer to install it on a fresh system
# (same ask-then-act pattern as the update check).
if ! command -v lemonade >/dev/null 2>&1; then
  echo ""
  echo "Lemonade (the local model server) is not installed."
  if has_tty; then
    ask_yes_no "    Install lemonade-server now (sudo pacman -S)? [Y/n] " y
    if (( REPLY_YES )); then
      sudo pacman -S --needed lemonade-server </dev/tty || {
        echo "ERROR: could not install lemonade-server." >&2
        exit 1
      }
    else
      echo "ERROR: Lemonade is required for Stage 0. Install it, then re-run:" >&2
      echo "       sudo pacman -S --needed lemonade-server" >&2
      exit 1
    fi
  else
    echo "ERROR: Lemonade is required for Stage 0. Install it, then re-run:" >&2
    echo "       sudo pacman -S --needed lemonade-server" >&2
    exit 1
  fi
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Resolve the commit SHA we are about to install (best effort; the branch
# tarball carries no version metadata of its own).
COMMIT_SHA="$(curl -fsSL "https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}/commits/${BRANCH}" 2>/dev/null \
  | grep -m1 '"sha"' | cut -d'"' -f4 || true)"
COMMIT_SHA="${COMMIT_SHA:-unknown}"

echo "-> Downloading ${REPO_NAME} (${BRANCH} @ ${COMMIT_SHA:0:7})..."
if ! curl -fsSL "$TARBALL_URL" -o "${TMP_DIR}/repo.tar.gz"; then
  echo "ERROR: Download failed. Check your network connection." >&2
  exit 1
fi

# Fresh vs upgrade: an existing install dir means this is an update run.
INSTALL_MODE="fresh"
PREV_COMMIT=""
if [[ -d "$INSTALL_DIR" ]]; then
  INSTALL_MODE="upgrade"
  PREV_COMMIT="$(grep -E '^COMMIT=' "${HOME}/.local/state/${REPO_NAME}/install-info" 2>/dev/null | cut -d= -f2 || true)"
fi
echo "-> Install mode: ${INSTALL_MODE}"
if [[ "$INSTALL_MODE" == "upgrade" && -n "$PREV_COMMIT" && "$PREV_COMMIT" != "$COMMIT_SHA" ]]; then
  echo "-> Upgrading ${PREV_COMMIT:0:7} -> ${COMMIT_SHA:0:7}"
elif [[ "$INSTALL_MODE" == "upgrade" ]]; then
  echo "-> Already at ${COMMIT_SHA:0:7}; files refreshed in place."
fi

echo "-> Extracting to ${INSTALL_DIR}..."
mkdir -p "$INSTALL_DIR"
tar -xzf "${TMP_DIR}/repo.tar.gz" -C "$TMP_DIR"
SRC_DIR="${TMP_DIR}/${REPO_NAME}-${BRANCH}"

# Copy repo contents (preserving existing installs on re-run)
cp -a "${SRC_DIR}/." "$INSTALL_DIR/"
chmod +x "$INSTALL_DIR"/*.sh

# Stamp install info for version awareness (state dir, never clobbered by
# repo copies).
mkdir -p "${HOME}/.local/state/${REPO_NAME}"
cat > "${HOME}/.local/state/${REPO_NAME}/install-info" <<EOF
INSTALLED_AT=$(date -Iseconds)
INSTALL_MODE=${INSTALL_MODE}
REPO=${REPO_OWNER}/${REPO_NAME}
REF=${BRANCH}
COMMIT=${COMMIT_SHA}
EOF

echo "-> Installing helper scripts into ${BIN_DIR}..."
mkdir -p "$BIN_DIR"
for helper in check-deploy.sh rollback-last.sh clean-models.sh make-deploy.sh ai-decide.sh ai-apply.sh; do
  cp "$INSTALL_DIR/$helper" "${BIN_DIR}/$(basename "$helper" .sh)"
  chmod +x "${BIN_DIR}/$(basename "$helper" .sh)"
done

echo ""
echo "-> Running Stage 0 bootstrap..."
echo ""
cd "$INSTALL_DIR"
# stage0 reads its interactive prompt from /dev/tty directly, so it is safe
# to run here even when install.sh itself was piped from curl.
./stage0-bootstrap.sh

echo ""
echo "=== Install complete ==="
case ":${PATH}:" in
  *":${BIN_DIR}:"*) ;;
  *)
    echo "NOTE: ${BIN_DIR} is not on your PATH yet."
    echo "      Add this to your shell profile (e.g. ~/.bashrc) and restart your shell:"
    echo "        export PATH=\"\${HOME}/.local/bin:\${PATH}\""
    ;;
esac

# Model-decision handoff (Route 2: AI decides, scripts do). Per DESIGN.md the
# one-liner never stalls between stages: with an interactive tty and the Pi
# harness, launch the decision session directly — the AI asks a couple of
# questions and decides keep-or-swap. Then the apply script (never the AI)
# confirms any swap and generates the reviewable deploy-final.sh. Without a tty
# (or for Hermes / no harness), print the exact commands to run instead.
STATE_ENV="${HOME}/.local/state/${REPO_NAME}/state.env"
PROMPT_FILE="${HOME}/.local/state/${REPO_NAME}/stage1-decision-prompt.md"
HARNESS_VAL="$(sed -n 's/^HARNESS=//p' "$STATE_ENV" 2>/dev/null | head -1)"
DECIDE_DESC="the local AI asks a couple of questions about what you need this AI for, then decides whether the staged model fits or should be swapped — it only decides; scripts do the rest, and you confirm + review before anything is applied"

echo ""
if [[ "$HARNESS_VAL" == "pi" ]] && has_tty && [[ -f "$PROMPT_FILE" ]]; then
  echo "=== Model decision ==="
  echo "${DECIDE_DESC}."
  echo ""
  # Hand the decision session the tty (install.sh may itself be piped from
  # curl), and never let a non-zero exit abort the installer.
  pi "$(cat "$PROMPT_FILE")" </dev/tty || true
  echo ""
  echo "Decision session finished — applying."
  # Apply is a script step: it confirms any swap, then generates the reviewable
  # deploy-final.sh. The AI never runs it; the installer does.
  if [[ -x "${BIN_DIR}/ai-apply" ]]; then
    "${BIN_DIR}/ai-apply" </dev/tty || true
  fi
elif [[ "$HARNESS_VAL" == "pi" ]]; then
  echo "NEXT STEP — run the model decision yourself (auto-start needs an interactive tty)."
  echo "${DECIDE_DESC}."
  echo ""
  echo "  pi \"\$(cat ${PROMPT_FILE})\""
  echo "  ai-apply"
  echo ""
  echo "ai-apply confirms any swap, then generates deploy-final.sh for you to review."
elif [[ "$HARNESS_VAL" == "hermes" ]]; then
  echo "NEXT STEP — launch Hermes and pass it the model-decision prompt, then run ai-apply."
  echo "${DECIDE_DESC}."
  echo ""
  echo "  Prompt file: ${PROMPT_FILE}"
  echo "  Then:        ai-apply"
else
  echo "NEXT STEP — no harness was found. Install Pi (ships with Omarchy) or"
  echo "Hermes, re-run this installer, then run the model-decision prompt:"
  echo ""
  echo "  ${PROMPT_FILE}"
  echo "  Then:        ai-apply"
fi
echo ""
echo "Helpers: check-deploy, rollback-last, clean-models, make-deploy, ai-decide, ai-apply"
echo "Docs:    ${INSTALL_DIR}/README.md"