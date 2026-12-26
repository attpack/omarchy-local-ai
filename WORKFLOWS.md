# omarchy-local-ai — Workflow Scenarios

How the installer and bootstrap behave in each situation. The entry point is
always the same one-liner:

```bash
curl -fsSL https://attpack.github.io/omarchy-local-ai/install.sh | bash
```

`install.sh` is **state-aware**: it detects a fresh install vs. an upgrade,
preserves Stage 1 progress across re-runs, and never touches your backups in
`~/.local/state/omarchy-local-ai/`.

---

## Scenario 1: Fresh Omarchy, system up to date

The happy path.

1. Pre-flight: "System packages are up to date."
2. Installs repo to `~/.local/share/omarchy-local-ai/`, helpers to `~/.local/bin/`.
3. Stage 0: checkpoint → GPU/APU detection → catalog model pick → `lemonade pull` + alias → `state.env` + `environment.d/ai.conf`.
4. Stage 0 prints the Stage 1 command for whichever harness is installed (Pi preferred, Hermes fallback).
5. You run Stage 1 (Hermes/Pi audits the machine, writes `deploy-final.sh`).
6. Lint with `check-deploy`, review, run `deploy-final.sh` yourself.

No prompts unless something needs a decision.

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
is installed:

1. Re-run the one-liner (Scenario 5) — state is preserved/refreshed.
2. Stage 0 ends with: *"Neither Pi nor Hermes Agent found in PATH. Install
   one of them (Pi is Omarchy's default harness), then run Stage 1."*
3. Install Pi (or Hermes), then run the Stage 1 prompt it prints:
   `pi "$(cat ~/.local/state/omarchy-local-ai/stage1-architect-prompt.md)"`

## Scenario 7: Model swap after Stage 1

Stage 1 may recommend at most **one** swap (capped by `MAX_SWAPS=1` in
`state.env`):

1. Stage 1 prints the exact `lemonade` pull/alias/restart commands and stops.
2. You approve, restart Lemonade, re-run the Stage 1 prompt once.
3. Stage 1 sees `STAGE1_SWAPS=1`, will not swap again, and proceeds to write
   `deploy-final.sh`.

## Scenario 8: Rollback

- **User configs only:** `rollback-last` restores the most recent checkpoint
  from `~/.local/state/omarchy-local-ai/backups/`.
- **Full OS:** `omarchy-snapshot list` → `omarchy-snapshot restore <id>`
  (snapshots are only created if you agree at the checkpoint prompt).
- **Bad generated script:** never run `deploy-final.sh` without
  `check-deploy` first; it flags sudo, rm -rf, piped remote scripts, force
  pushes, and non-loopback binds.

---

## Quick reference

| Concern | Location |
|---|---|
| Repo/source (refreshed on every run) | `~/.local/share/omarchy-local-ai/` |
| State, backups, `state.env`, `install-info` | `~/.local/state/omarchy-local-ai/` |
| Helper commands | `~/.local/bin/check-deploy`, `~/.local/bin/rollback-last` |
| Env for all apps | `~/.config/environment.d/ai.conf` |
| Skip update check | `SKIP_UPDATE_CHECK=1` |
| Override catalog model pick | `STARTER_MODEL=<name>` |