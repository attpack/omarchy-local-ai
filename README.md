# omarchy-local-ai

Two-stage local AI coding and OS-maintenance bootstrap for Omarchy Linux using only built-in rollback tools (`omarchy-snapshot` + local file backups).

## Quick Install

On a fresh Omarchy system (no login required):

```bash
curl -fsSL https://attpack.github.io/omarchy-local-ai/install.sh | bash
```

The installer first checks for pending system updates. If kernel/firmware
updates are pending it offers to run `omarchy update` for you; after applying
them it stops and asks you to reboot, then re-run (a reboot is required after
kernel updates). Declining, or having no terminal, continues against the
recommendation with a warning. To skip the check entirely:
`SKIP_UPDATE_CHECK=1 curl -fsSL ... | bash`.

Re-running the installer is always safe: it detects upgrades, preserves Stage 1
progress (including the 1-swap cap), and never touches your backups.

Download page with instructions: https://attpack.github.io/omarchy-local-ai/
Scenario-by-scenario behaviour (fresh install, upgrades, no harness, rollback):
see [WORKFLOWS.md](WORKFLOWS.md).

## Run Order
1. `chmod +x stage0-bootstrap.sh check-deploy.sh rollback-last.sh clean-models.sh` (only needed for a manual clone; `install.sh` handles this)
2. `./stage0-bootstrap.sh` — creates a Stage 0 checkpoint, detects discrete VRAM vs. APU GTT vs. Intel Arc (8 GB minimum; smaller tiers use hybrid offload into system RAM), queries the live Lemonade catalog for the best-fitting starter model, pulls/aliases it, and writes `state.env` + `environment.d/ai.conf`. Safe to re-run: Stage 1 progress is preserved.
3. Lemonade: if missing, the installer offers to install it (`sudo pacman -S --needed lemonade-server`). Stage 0 then **starts the server automatically** if it is not already running — preferring the package's systemd user unit (`lemond`), so it survives reboots. The endpoint port comes from `lemonade config` (default 13305) and is recorded in `state.env`.
4. Point your harness at the local model. Pi (Omarchy's default) needs the endpoint registered in `~/.pi/agent/models.json` — see [WORKFLOWS.md](WORKFLOWS.md) Scenario 1 for the snippet. Hermes reads the local endpoint from `environment.d/ai.conf`.
5. Run Stage 1 — Stage 0 prints the exact command, e.g.:
   `pi "$(cat ~/.local/state/omarchy-local-ai/stage1-architect-prompt.md)"`
6. If Stage 1 recommends a swap (capped at 1 swap, preserved across re-runs), approve it, restart Lemonade, and re-run the prompt once.
7. Lint the generated script: `check-deploy`
8. Review `~/.local/state/omarchy-local-ai/deploy-final.sh`, then run it.
9. Revert user configs anytime with `rollback-last` (or `omarchy-snapshot restore <id>` for root).
10. Clean up unused model downloads anytime with `clean-models` (`--dry-run` to preview).

## Directory Layout
- Repo/source: `~/.local/share/omarchy-local-ai/` (installed by `install.sh`)
- State, backups, `state.env`: `~/.local/state/omarchy-local-ai/` (created by `stage0-bootstrap.sh`)

State is kept separate from source so reinstalls/upgrades never touch your backups.
