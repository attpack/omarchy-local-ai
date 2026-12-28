# omarchy-local-ai

Two-stage local AI coding and OS-maintenance bootstrap for Omarchy Linux using only built-in rollback tools (`omarchy-snapshot` + local file backups).

> **Design & direction:** [DESIGN.md](DESIGN.md) is the source of truth for where this
> project is heading — *interview = model selection*, the AI as researcher/judge (not a
> rigid script), and a staging model biased toward the **highest reasoning**. [TODO.md](TODO.md)
> tracks the next implementation steps. Read DESIGN.md before changing Stage 0, Stage 1,
> or the model picker.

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
`curl -fsSL ... | SKIP_UPDATE_CHECK=1 bash`.

Re-running the installer is always safe: it detects upgrades, preserves Stage 1
progress (including the 1-swap cap), and never touches your backups.

Download page with instructions: https://attpack.github.io/omarchy-local-ai/
Scenario-by-scenario behaviour (fresh install, upgrades, no harness, rollback):
see [WORKFLOWS.md](WORKFLOWS.md).

## After installing — what to do next

The one-liner above installs the repo, **runs Stage 0 for you** (GPU detection,
model pick + download, harness configuration, two restore points), and then
**automatically starts the model decision** — it never stalls between stages.
In short:

1. **The model decision starts on its own** — the local AI asks you a couple of
   short questions (what you'll use this AI for, speed vs. quality, any vision /
   long-context need), then decides whether the staged model fits or should be
   swapped. **The AI only decides** — it records the decision and stops; it never
   writes files or runs the setup itself.

   Not in an interactive terminal, so it couldn't auto-start? Run it yourself:

   ```bash
   pi "$(cat ~/.local/state/omarchy-local-ai/stage1-decision-prompt.md)"
   ai-apply
   ```

   Using Hermes instead of Pi? Launch Hermes and pass that file, then run
   `ai-apply`.

2. **Apply does the work** — `ai-apply` confirms the swap with you (if one was
   decided), pulls + loads the model, repoints the `omarchy-coding` alias, and
   generates a reviewable `deploy-final.sh`. It never edits your OS directly.

3. Then: `check-deploy` to lint, read
   `~/.local/state/omarchy-local-ai/deploy-final.sh`, and run it yourself.

That's the whole path. `rollback-last` and `clean-models` are
recovery/maintenance helpers — you don't need them on a successful install.

## Full run order (reference / manual clone)

If you installed with the curl one-liner above, steps 1–2 are already done —
this list is the complete picture (and the path for a manual git clone).
1. `chmod +x stage0-bootstrap.sh check-deploy.sh rollback-last.sh clean-models.sh` (only needed for a manual clone; `install.sh` handles this)
2. `./stage0-bootstrap.sh` — the whole basic setup in one pass:
   1. **Restore point #1** (file backups always; `omarchy-snapshot` offered — needs sudo)
   2. Detects GPU (NVIDIA/AMD/Intel, discrete VRAM / APU GTT / mixed; 8 GB minimum)
   3. Starts the Lemonade server if needed (systemd user unit `lemond`; port from `lemonade config`, default 13305)
   4. Queries the live catalog and scores candidates — tool-calling family reputation, MoE active params, quant quality, and fit headroom (sweet spot 60–80% of budget, not 100%; flagship-first above 32 GB) — then pulls + aliases the best staging default (`omarchy-coding`). *Direction (DESIGN.md §4): the staging pick is being tuned toward the **highest-reasoning** model — newest-first as the reasoning proxy, with a Pi-sized reserve (the interview runs in Pi, so the Hermes cache cost is not charged to the staging model).*
   5. Sizes the context cache (`CTX_SIZE` in `state.env`), raised to cover the harness's fixed prompt budget when Hermes is present. *Direction: the **staging** model is sized for the Pi-conducted interview, so it is not penalized by the Hermes-scale cache cost (DESIGN.md §4.2).*
   6. **Sets the harness** — you choose Pi or Hermes; it's configured to use the local model (configs backed up first)
   7. Writes `state.env` + `environment.d/ai.conf`, copies the model-decision prompt
   8. **Restore point #2** — checkpoint of the known-good configured state

   Safe to re-run: Stage 1 progress is preserved.
3. Model decision — `install.sh` starts it automatically after Stage 0 (interactive
   tty). Manual clone or no tty? Run it yourself:
   `pi "$(cat ~/.local/state/omarchy-local-ai/stage1-decision-prompt.md)"` then `ai-apply`
4. `ai-apply` confirms the swap with you (if one was decided), pulls + loads the model, and generates `deploy-final.sh`.
5. Lint the generated script: `check-deploy`
6. Review `~/.local/state/omarchy-local-ai/deploy-final.sh`, then run it.
7. Revert user configs anytime with `rollback-last` (or `omarchy-snapshot restore <id>` for root).
8. Clean up unused model downloads anytime with `clean-models` (`--dry-run` to preview).

## Directory Layout
- Repo/source: `~/.local/share/omarchy-local-ai/` (installed by `install.sh`)
- State, backups, `state.env`: `~/.local/state/omarchy-local-ai/` (created by `stage0-bootstrap.sh`)

State is kept separate from source so reinstalls/upgrades never touch your backups.
