# omarchy-local-ai

Two-stage local AI coding and OS-maintenance bootstrap for Omarchy Linux using only built-in rollback tools (`omarchy-snapshot` + local file backups).

## Quick Install

On a fresh Omarchy system (no login required):

```bash
curl -fsSL https://attpack.github.io/omarchy-local-ai/install.sh | bash
```

The installer first checks for pending system updates. If kernel/firmware
updates are pending it stops and asks you to run `omarchy update`, reboot,
then re-run (a reboot is required after kernel updates). To skip the check:
`SKIP_UPDATE_CHECK=1 curl -fsSL ... | bash`.

Download page with instructions: https://attpack.github.io/omarchy-local-ai/

## Run Order
1. `chmod +x stage0-bootstrap.sh check-deploy.sh rollback-last.sh`
2. `./stage0-bootstrap.sh` — creates a Stage 0 checkpoint, detects discrete VRAM vs. APU GTT (8 GB minimum; 8–15 GB tiers use hybrid offload into system RAM), pulls/aliases a starter model via Lemonade, and writes `state.env` + `environment.d/ai.conf`.
3. Start Lemonade on loopback (`lemonade-server serve --host 127.0.0.1 --port 8000`) if not already running.
4. Launch Hermes and pass `~/.local/state/omarchy-local-ai/stage1-architect-prompt.md`.
5. If Stage 1 recommends a swap (capped at 1 swap), approve it, restart Lemonade, and re-run the prompt once.
6. Lint the generated script: `./check-deploy.sh`
7. Review `~/.local/state/omarchy-local-ai/deploy-final.sh`, then run it.
8. Revert user configs anytime with `./rollback-last.sh` (or `omarchy-snapshot restore <id>` for root).

## Directory Layout
- Repo/source: `~/.local/share/omarchy-local-ai/` (installed by `install.sh`)
- State, backups, `state.env`: `~/.local/state/omarchy-local-ai/` (created by `stage0-bootstrap.sh`)

State is kept separate from source so reinstalls/upgrades never touch your backups.
