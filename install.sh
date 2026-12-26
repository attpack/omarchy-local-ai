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
# Fresh Omarchy builds often have pending updates; kernel/firmware updates
# require a reboot before continuing, so we stop and tell the user.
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

  if (( kernel_pkgs > 0 )); then
    echo ""
    echo "ERROR: Kernel/firmware updates are pending (${kernel_pkgs} packages)." >&2
    echo "       A reboot is REQUIRED after applying them before this install is safe." >&2
    echo "       Run:  omarchy update   (or: sudo pacman -Syu)" >&2
    echo "       Then: reboot, and re-run this installer." >&2
    echo "       To skip this check:  SKIP_UPDATE_CHECK=1 curl -fsSL <url> | bash" >&2
    exit 1
  fi

  echo ""
  echo "WARN: ${count} non-kernel updates are pending. Recommended before installing:" >&2
  echo "        omarchy update" >&2
  local reply="" have_tty=0
  # -r /dev/tty can be true even when it can't be opened; test an actual open.
  if (exec </dev/tty) 2>/dev/null; then
    have_tty=1
  fi
  if (( have_tty )); then
    read -r -p "    Continue anyway? [y/N] " reply </dev/tty 2>/dev/null || reply=""
    if [[ ! "$reply" =~ ^[Yy]$ ]]; then
      echo "Aborted. Run 'omarchy update' first, then re-run the installer."
      exit 1
    fi
  else
    echo "    (no interactive terminal: continuing; set SKIP_UPDATE_CHECK=1 to silence)" >&2
  fi
}

preflight_updates

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "-> Downloading ${REPO_NAME} (${BRANCH})..."
if ! curl -fsSL "$TARBALL_URL" -o "${TMP_DIR}/repo.tar.gz"; then
  echo "ERROR: Download failed. Check your network connection." >&2
  exit 1
fi

echo "-> Extracting to ${INSTALL_DIR}..."
mkdir -p "$INSTALL_DIR"
tar -xzf "${TMP_DIR}/repo.tar.gz" -C "$TMP_DIR"
SRC_DIR="${TMP_DIR}/${REPO_NAME}-${BRANCH}"

# Copy repo contents (preserving existing installs on re-run)
cp -a "${SRC_DIR}/." "$INSTALL_DIR/"
chmod +x "$INSTALL_DIR"/*.sh

echo "-> Installing helper scripts into ${BIN_DIR}..."
mkdir -p "$BIN_DIR"
for helper in check-deploy.sh rollback-last.sh; do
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
echo "Helper commands available: check-deploy, rollback-last"
case ":${PATH}:" in
  *":${BIN_DIR}:"*) ;;
  *)
    echo "NOTE: ${BIN_DIR} is not on your PATH yet."
    echo "      Add this to your shell profile (e.g. ~/.bashrc) and restart your shell:"
    echo "        export PATH=\"\${HOME}/.local/bin:\${PATH}\""
    ;;
esac
echo "Next steps are in: ${INSTALL_DIR}/README.md"