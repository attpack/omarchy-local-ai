# omarchy-local-ai — Workflow Scenarios

How the installer and bootstrap behave in each situation. The entry point is
always the same one-liner:

```bash
curl -fsSL https://attpack.github.io/omarchy-local-ai/install.sh | bash
```

`install.sh` is **state-aware**: it detects a fresh install vs. an upgrade,
preserves Stage 1 progress across re-runs, and never touches your backups in
`~/.local/state/omarchy-local-ai/`.

> **Design & direction:** [DESIGN.md](DESIGN.md) is the source of truth for where
> this project is heading (interview = model selection, the AI as researcher/judge,
> a staging model biased toward the highest reasoning). [TODO.md](TODO.md) tracks the
> next steps. If this doc and DESIGN.md ever disagree, DESIGN.md wins — reconcile first.

---

## What success looks like on a fresh system

After one run of the installer, a fresh Omarchy machine should have:

1. **Restore point #1** — a checkpoint before any changes (file backups always;
   `omarchy-snapshot` offered — it needs sudo, so it's an interactive ask).
2. **A GPU-compatible model** — scored from the live Lemonade catalog (family
   tool-calling reputation, MoE active params, quant quality, fit headroom:
   sweet spot 60–80% of budget, not 100%) rather than "largest that fits".
   It is a *staging default*: Stage 1 does the real fitness research and may
   replace it. Pulled and aliased (`omarchy-coding`).
   *Direction (DESIGN.md §4): tuned toward the **highest-reasoning** staging model —
   newest-first as the reasoning proxy (Lemonade exposes no quality scores), with a
   Pi-sized reserve since the interview runs in Pi (no Hermes cache cost charged).*
3. **A correctly sized cache** — `CTX_SIZE` in `state.env`, raised to cover the
   harness's fixed prompt budget (measured via `hermes prompt-size` when Hermes
   is present).
   *Direction: the **staging** model is sized for the Pi-conducted interview, so it
   is not penalized by the Hermes-scale cache cost (DESIGN.md §4.2).*
4. **A default harness** — Pi (preferred) or Hermes configured to use the local
   model by default (Pi: `models.json` + `settings.json`; Hermes: `config.yaml`).
5. **Restore point #2** — a checkpoint of the known-good configured state.

Then the installer hands off to the model decision (the AI asks a couple of
questions and decides keep-or-swap); `ai-apply` confirms any swap and generates
`deploy-final.sh`, which you apply only after you confirm and run it.

---

## Scenario 1: Fresh Omarchy, system up to date

The happy path. Note what the fresh machine is *missing* and how the
installer covers it:

0. **Lemonade missing** (it is not part of base Omarchy): the installer
   detects this and asks *"Install lemonade-server now (sudo pacman -S)?
   [Y/n]"*. Declining stops the install with the exact command to run.
   (Pi, Omarchy's default harness, **is** already present.)
1. Pre-flight: "System packages are up to date."
2. Installs repo to `~/.local/share/omarchy-local-ai/`, helpers to `~/.local/bin/`.
3. Stage 0: checkpoint → GPU/APU detection → catalog model pick → `lemonade pull` + alias → `state.env` + `environment.d/ai.conf`.
4. **Lemonade server** — on a fresh install nothing is running it yet, so
   Stage 0 **starts it automatically**: it prefers the systemd user unit
   shipped by the package (`systemctl --user enable --now lemond`, which also
   makes it survive reboots) and falls back to a background `lemond`
   process (log: `~/.local/state/omarchy-local-ai/lemonade-server.log`).
   The port is whatever `lemonade config` says (package default **13305** —
   not a fixed 8000); the real endpoint is recorded as `ENDPOINT=` in
   `state.env`.
5. **Default harness is configured automatically** by Stage 0: for Pi it merges
   a Lemonade provider into `~/.pi/agent/models.json` (endpoint + alias model +
   `contextWindow` from `state.env`) and sets `defaultProvider`/`defaultModel`
   in `settings.json`. For Hermes it updates `~/.hermes/config.yaml`. Configs
   are backed up before editing, and Pi/Hermes configs are included in every
   checkpoint. (Manual override: the Pi snippet below.)
   ```json
   {
     "providers": {
       "lemonade": {
         "baseUrl": "http://127.0.0.1:13305/v1",
         "api": "openai-completions",
         "apiKey": "lemonade",
         "models": [ { "id": "omarchy-coding" } ]
       }
     }
   }
   ```
   (Use the model name Stage 0 selected — it is in `state.env` as
   `ACTIVE_MODEL`, aliased to `omarchy-coding`.)
6. **The model decision starts automatically** — the installer hands off to it (no
   stall between stages). It asks you a couple of short questions, then decides
   whether the staged model fits or should be swapped, and records the decision
   (`criteria.env` + `model-decision.env`). **It only decides** — it never writes
   `deploy-final.sh` or runs anything itself. *Not in an interactive terminal?
   Run it yourself: `pi "$(cat ~/.local/state/omarchy-local-ai/stage1-decision-prompt.md)"`
   then `ai-apply`.*
7. `ai-apply` confirms any swap with you, pulls + loads the model, repoints the
   alias, and generates `deploy-final.sh`. Then lint with `check-deploy`, review,
   run it yourself.
   `deploy-final.sh` creates the `omarchy-llm.service` systemd user unit so
   the server survives reboots from then on.

No other prompts unless something needs a decision. Note: `environment.d/ai.conf`
only applies to apps after your next login/reboot; it is for *other* tools —
Pi uses `models.json`.

## Scenario 2: Fresh Omarchy with pending kernel updates (interactive)

The typical just-after-factory-reset case.

1. Pre-flight lists pending updates, detects kernel/firmware packages.
2. Asks: **"Run 'omarchy update' now? [Y/n]"**
   - **y** → runs the update (sudo prompts on your terminal), then **stops**:
     *"Please reboot, then re-run this installer."* Exit 0.
   - **n** → continues **against recommendation** with a warning.
3. After the reboot, re-run the one-liner: pre-flight is now clean and the
   install proceeds (Scenario 1). Re-running is always safe.

## Scenario 3: Non-kernel updates pending (interactive)

1. Pre-flight lists them, asks: **"Run 'omarchy update' now? [y/N]"**
   - **y** → runs the update, then **continues** with the install (no reboot needed).
   - **n** → continues with a warning (recommended: update first).

## Scenario 4: Non-interactive / scripted (no terminal)

`curl | bash` from CI or a script has no tty, so it cannot ask:

- Kernel updates pending → **aborts** (exit 1) with instructions. This is a
  safety gate, not a bug.
- Non-kernel updates → warns and continues.
- `SKIP_UPDATE_CHECK=1` silences the whole check.

## Scenario 5: Re-run / upgrade (repo updated, AI already installed)

Re-running the one-liner after we've pushed changes to the repo:

1. Pre-flight runs as usual.
2. install.sh detects the existing install → **"Install mode: upgrade"**, and
   reports the version change (e.g. `Upgrading e001e5d -> a1b2c3d`, or
   "Already at <sha>; files refreshed in place"). The installed commit SHA is
   recorded in `~/.local/state/omarchy-local-ai/install-info` (`COMMIT=`).
3. Repo scripts are refreshed in `~/.local/share/omarchy-local-ai/`; helpers
   in `~/.local/bin/` are refreshed.
4. `~/.local/state/omarchy-local-ai/install-info` is stamped with the new
   timestamp, mode, and commit SHA (version awareness).
5. Stage 0 re-runs safely:
   - New rollback checkpoint is created (always safe to roll back).
   - **`STAGE1_SWAPS` is preserved** — the 1-swap cap survives upgrades, so
     Stage 1 can never swap twice because of a re-run.
   - Model pull/alias is idempotent (already-downloaded models are reused).
   - `state.env` / `ai.conf` are rewritten with current values.
6. If a local AI server is already running, Stage 0 detects the endpoint and
   says OK; nothing is restarted or disturbed.

## Scenario 6: Existing AI, no harness yet

Machine already has Stage 0 done (state dir exists) but neither Pi nor Hermes
is installed. (Uncommon on Omarchy — Pi ships with it — but possible on a
minimal install or a different distro.)

1. Re-run the one-liner (Scenario 5) — state is preserved/refreshed.
2. Stage 0 ends with: *"Neither Pi nor Hermes Agent found in PATH. Install
   one of them (Pi is Omarchy's default harness), then run the model decision."*
3. Install Pi (or Hermes), register the Lemonade endpoint for it (Scenario 1,
   step 5 for Pi), then run the model-decision prompt it prints:
   `pi "$(cat ~/.local/state/omarchy-local-ai/stage1-decision-prompt.md)"` then `ai-apply`

## Scenario 7: Model swap (the decision)

The model decision may choose to swap the staged model for a better fit. The
swap is the AI's one decision; `ai-apply` does the work and you confirm it:

1. The AI decides to swap and records it (`ai-decide --swap <model> ...`), then
   stops — it never pulls anything itself.
2. `ai-apply` asks you to confirm the pull, then pulls + loads the model and
   repoints the `omarchy-coding` alias.
3. `state.env` records the new `ACTIVE_MODEL`, so re-runs preserve your model.

## Scenario 8: Rollback

- **User configs only:** `rollback-last` restores the most recent checkpoint
  from `~/.local/state/omarchy-local-ai/backups/`. With two checkpoints per
  Stage 0 run, the *most recent* is usually `stage0-complete` (the known-good
  configured state). To restore the **pre-install** file state instead, target
  it explicitly: `rollback-last stage0-start`. See all options with
  `rollback-last --list`.
  Note: rollback restores files that existed at checkpoint time; it does not
  delete files created afterwards.
- **Full OS / true undo:** `omarchy-snapshot list` → `omarchy-snapshot restore <id>`
  (snapshots are created at both Stage 0 checkpoints if you agree — they are
  the real "undo the whole install" restore points, since they capture the
  root filesystem including files the installer created).
- **Bad generated script:** never run `deploy-final.sh` without
  `check-deploy` first; it flags sudo, rm -rf, piped remote scripts, force
  pushes, and non-loopback binds.

---

## Scenario 9: Cleaning up unused models

After swapping models (or across upgrades), old downloads can pile up in the
HuggingFace cache. `clean-models` removes downloaded models that are **not**
the active model and **not** the target of any Lemonade alias:

```bash
clean-models --dry-run   # list candidates, delete nothing
clean-models             # list, confirm, delete
clean-models --yes       # non-interactive
```

Lemonade's CLI has no delete command; this removes the matching
`~/.cache/huggingface/hub/models--*--<name>` directories, which is the safe
equivalent. In-use models are never touched.

---

## Quick reference

| Concern | Location |
|---|---|
| Repo/source (refreshed on every run) | `~/.local/share/omarchy-local-ai/` |
| State, backups, `state.env`, `install-info` | `~/.local/state/omarchy-local-ai/` |
| Helper commands | `~/.local/bin/check-deploy`, `~/.local/bin/rollback-last`, `~/.local/bin/clean-models` |
| Env for all apps | `~/.config/environment.d/ai.conf` |
| Skip update check | `SKIP_UPDATE_CHECK=1` |
| Override catalog model pick | `STARTER_MODEL=<name>` |