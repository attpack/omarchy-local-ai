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