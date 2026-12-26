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
1. `chmod +x stage0-bootstrap.sh check-deploy.sh rollback-last.sh` (only needed for a manual clone; `install.sh` handles this)
2. `./stage0-bootstrap.sh` — creates a Stage 0 checkpoint, detects discrete VRAM vs. APU GTT vs. Intel Arc (8 GB minimum; smaller tiers use hybrid offload into system RAM), queries the live Lemonade catalog for the best-fitting starter model, pulls/aliases it, and writes `state.env` + `environment.d/ai.conf`. Safe to re-run: Stage 1 progress is preserved.
3. Start Lemonade on loopback (`lemonade-server serve --host 127.0.0.1 --port 8000`) if not already running.
4. Launch Stage 1 with your harness — Pi (Omarchy's default) or Hermes. Stage 0 prints the exact command, e.g.:
   `pi "$(cat ~/.local/state/omarchy-local-ai/stage1-architect-prompt.md)"`
5. If Stage 1 recommends a swap (capped at 1 swap, preserved across re-runs), approve it, restart Lemonade, and re-run the prompt once.
6. Lint the generated script: `check-deploy`
7. Review `~/.local/state/omarchy-local-ai/deploy-final.sh`, then run it.
8. Revert user configs anytime with `rollback-last` (or `omarchy-snapshot restore <id>` for root).

## Directory Layout
- Repo/source: `~/.local/share/omarchy-local-ai/` (installed by `install.sh`)
- State, backups, `state.env`: `~/.local/state/omarchy-local-ai/` (created by `stage0-bootstrap.sh`)

State is kept separate from source so reinstalls/upgrades never touch your backups.
