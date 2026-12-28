# omarchy-local-ai — Design & Direction

> **This document is the source of truth for the project's direction.**
> If an implementation decision ever conflicts with what is written here, we
> either fix the code or fix this doc *deliberately* — never let the two drift
> apart silently. Read this before changing Stage 0, Stage 1, or the model
> picker.

---

> **Direction update (2026-12-28): pivoted to Route 2 — "AI decides, scripts do."**
> See [app_goals.md](app_goals.md) for the current direction and rationale. The AI now
> makes exactly one judgment call — *which model fits this hardware and user* — and
> scripts own every mechanical step (files, config, service, endpoint, deploy script).
> Two field runthroughs showed the Route 1 "AI as full architect" flow below is not
> reliable on a small staging model under context compaction: it hand-wrote the deploy
> script, wrote it to the wrong path, offered to execute it, and skipped `criteria.env`.
> The sections below are kept as the rationale and history for *why* the model decision
> matters, and will be revised as Route 2 lands. **Where this doc and app_goals.md
> disagree, app_goals.md is the current direction.**

## 1. Vision

A **no-accounts, no-login** local AI bootstrap for Omarchy Linux, delivered as
a single `curl | bash` one-liner. It sets up a private, local language model
(Lemonade) and an agent harness (Pi, Omarchy's default), with built-in restore
points, and then — critically — **helps the user land on the right model for
*their* use case and *their* hardware.**

Everything runs on the user's own machine. No cloud, no telemetry, no sign-in.

---

## 2. The core idea: interview = model selection

A user who installs local AI generally does **not** know:

- **(a)** what they actually need the AI for, or
- **(b)** what their hardware can genuinely support.

So the model choice cannot be a static lookup table, a single default, or a
"largest that fits" heuristic. It has to be **discovered**, per machine, per
person. That discovery is an **interview**, and the local AI itself conducts
it.

The flow is two-stage:

- **Stage 0 (bootstrap).** Installs the repo, detects hardware, pulls a
  capable *staging* model, configures the harness (Pi preferred), creates two
  restore points. Fully automatic, safe to re-run.
- **Stage 1 (interview = model selection).** The local AI — running in **Pi** —
  interviews the user, researches the machine, judges which model is the right
  fit, **proposes** it with explicit reasoning, and **waits for the user to
  confirm**. It may swap the staging model exactly once.

The one-liner never stalls between stages: after Stage 0 it hands off directly
to the Stage 1 interview (seamless handoff, still interactive — it is never
unattended).

---

## 3. The AI is the researcher and the judge — not a script

This is the most important design rule, and it is easy to drift away from.

**We do not want a rigid script judging models.** We want *real research, real
checks, and in-the-moment judgement* — which is exactly why a staging AI is in
the loop at all. If a deterministic script picked the final model, the staging
AI would be pointless.

So the division of labour is:

- **The AI is the researcher and the judge.** It probes the real hardware
  (`lspci`, `vulkaninfo`, `/sys/class/drm`, `free -h`), queries the *live*
  Lemonade catalog, runs real fitness checks on candidates (tool-call
  adherence, diff accuracy, throughput on *this* machine), translates the
  user's vague answers into real requirements, and adapts when reality
  contradicts expectation ("you asked for something big, but you have 16 GB —
  here's what genuinely fits and runs well").
- **The picker is a tool the AI calls**, not the decision-maker. It supplies
  candidate models and fit numbers; the AI weighs them and decides.
- **The scaffolding grounds and bounds the judgement; it does not replace it.**
  Hard bounds the AI cannot violate: measured memory fit, the 1-swap cap,
  loopback-only, no `sudo`/`pacman`/`rm -rf` without explicit approval. Inside
  that space the AI has real freedom to judge.

### The drift guard is the user, not a script

Incidental questions ("can it see images?", "what about this tech stack?") must
not trick the AI into promoting capabilities the user never requested. We do
**not** solve this by removing AI agency. We solve it by:

1. **The AI's pick is a proposal with explicit reasoning** ("here's what I
   heard, here's what your hardware supports, here's why this model") that the
   **user confirms** before anything changes. The user is the check on
   "did the AI promote something I didn't ask for?"
2. **The AI is anchored in measured facts** (hardware probes, candidate checks,
   a recorded criteria file), so it reasons from "what's true on this machine +
   what you confirmed you need" — not from the mood of the conversation.

**AI judges, user confirms, hardware bounds.** That is the robustness model.

---

## 4. Staging model philosophy

The staging model's job is to **run the Stage 1 interview, research, and
judgement** (in Pi), and to be a sensible default until then. Its quality is
what makes the whole selection reliable, so:

### 4.1 Bias toward the highest reasoning

Reasoning quality is the single most important attribute of the staging model,
because the interview → research → judge → propose work is reasoning-heavy.

**Lemonade exposes no quality/reasoning scores** (only name, size, recipe), so
we use the best available **proxies**, in order of strength:

1. **Newest-first (recency).** Newer model generations correlate with better
   reasoning. This is the primary proxy. (Partly already encoded in the family
   scores — Qwen4 > Qwen3.8 > Qwen3.6 > Qwen3.5 > Qwen3 — but it should be a
   deliberate, explicit reasoning signal, not just a side effect.)
2. **Family strength.** Qwen3.x / gpt-oss / strong-coder families.
3. **Size within headroom.** Bigger generally reasons better, bounded by fit.
4. **MoE active params.** More active params → more reasoning capacity (but
   slower); a useful tiebreak.

### 4.2 Forget the Hermes cache cost — the interview runs in Pi

The current reserve (≈25%, min 4 GB) is partly justified by **Hermes's** very
large default context and big fixed prompt budget. But **the Stage 1 interview
is conducted in Pi**, whose prompt budget is far smaller.

Therefore the **staging model's** memory budget must **not** subtract
Hermes-scale cache/prompt costs. Doing so frees budget for a larger,
higher-reasoning staging model — a better outcome for the same hardware.

> Note: the *final* model (chosen in Stage 1) may well be Hermes-scale, and
> Stage 1 sizes its context accordingly. This relaxation applies to the
> **staging** pick, whose primary duty is the Pi-conducted interview.

### 4.3 Bounds still apply

Reasoning-first does **not** mean "largest that fits" again. The staging pick
still respects:

- a **quality floor** (≥ 3B params — no toys for agentic work),
- **fit with KV-cache headroom** (the cache must still fit alongside the
  weights, even if the reserve is Pi-sized rather than Hermes-sized),
- **loopback-only**, and
- the **1-swap cap** downstream.

### 4.4 External model-quality data (optional enrichment, offline-first)

Lemonade exposes no quality scores, so §4.1 uses proxies. But collated external
data exists and we can **leverage it rather than reinvent the wheel**:

- **Capability ranking:** **Artificial Analysis** (artificialanalysis.ai) —
  Intelligence Index v5.1.1 (0–100, 250+ models, open-weights filter, plus a
  Progress Index for capability-over-time). Trustworthy and independent. **But**
  it is cloud/API-based and explicitly *not* hardware-aware, and its top models
  are proprietary (not in the Lemonade catalog).
- **Hardware-fit / speed ranking:** community sources map GPU/VRAM → models that
  fit → measured tok/s — **turbollm.dev/gpu** ("57 cards measured by real users"
  + VRAM fit checker), **khadim.tech** (by VRAM tier), zerouter.ai, getrigbase.com,
  localai.computer, localllmbench.com. Some cover our exact cards (RX 9070) and
  models (Qwen4-35B-A3B, Qwen3.8-27B).
- **HF Open LLM Leaderboard is dead** (archived March 2025) — do not rely on it.
- **The catch:** capability (AA) and hardware-fit (turbollm/etc.) are *split*
  across sources, and they disagree on quant (AA = FP16/API; we serve Q4 GGUF).
  No single source answers "best reasoning model that fits on *this* GPU."

**Decision — vendor a snapshot, don't live-scrape.** If we use external data, we
pull down a collated static file (AA capability + a hardware-fit table), ship it /
refresh it periodically, and **fall back to the offline proxy (§4.1) when
unavailable**. Live scraping adds failure modes and ToS issues, against the
no-accounts/offline ethos. This is an *enrichment*, never a dependency — the
offline proxy remains the floor.

### 4.5 Empirical validation — does the staging pick even matter?

Before investing in a better staging pick, validate empirically whether it matters:

- **The test:** load several models that fit on a constrained card (e.g. 8 GB),
  run a fixed test set of (use-case → expected best model) judgment tasks through
  each, and see whether they **converge** on the same final pick.
- **Why:** it validates against *our actual use case* (the interview), not generic
  benchmarks, and it is offline + local (fits the ethos).
- **Interpretation:** if the 4B and 8B models agree → the staging pick is
  low-stakes and "good enough" is fine. If they diverge → staging-model quality
  matters, and we invest (better pick / external data per §4.4).

This answers "is our good-enough approach most of the way there?" with **evidence,
not opinion**. Tracked in TODO.md; run on the test machine.

---

## 5. Model picker — current state and direction

**Current (implemented):** a scored picker replaces "largest that fits".
Candidates are filtered (recipe exactly `llamacpp` — experimental `llamacpp-hrx`
excluded; non-text/multimodal excluded; ≥3B floor) and scored on family
tool-calling reputation, MoE active params, coder bonus, quant quality, and fit
headroom (sweet spot 60–80% of budget; flagship-first above 32 GB). The active
model is preserved across re-runs; `STARTER_MODEL=` overrides.

**Direction (see TODO.md):** re-tune the picker for the **staging** role —
make **newest-first reasoning** an explicit primary signal, and apply the
**Pi-sized reserve** (§4.2) so the staging model can be the highest-reasoning
model the hardware comfortably supports. The picker remains a *tool* the Stage 1
AI calls; it never becomes the final decision-maker.

---

## 6. Stage 1 — interview → research → judge → propose → confirm

Stage 1 is the heart of "interview = model selection". Its shape:

1. **Interview.** Ask the user, in natural guided conversation, what they want
   the AI for. Offer presets (e.g. **coding**, **creativity**, **desktop
   help**, general) and an explicit capability checklist (tool-call — on by
   default; vision; long context; speech). Presets and explicit toggles are the
   source of truth — **not** incidental chatter. Optionally ask whether they
   want the **Hermes** agent installed (recording the preference; the actual
   install is a separate, offered step — never silent).
2. **Record.** Write a machine-readable **criteria file**
   (`~/.local/state/omarchy-local-ai/criteria.env`): `PRESET`, `CAP_TOOLCALL`,
   `CAP_VISION`, `CAP_LONG_CONTEXT`, `CAP_SPEECH`, `HERMES_WANTED`. This is the
   single source of truth for the decision — the picker/selection reads *this*,
   never the transcript.
3. **Research.** Probe the real hardware; query the live catalog; run fitness
   checks on the top candidates that match the criteria (including unlocking
   capability classes the default picker excludes — e.g. vision models only if
   `CAP_VISION=1`).
4. **Judge.** Weigh criteria + hardware + candidate checks; pick the best fit.
5. **Propose & confirm.** State the reasoning explicitly and **wait for the
   user's yes** before swapping or writing `deploy-final.sh`.
6. **Deploy.** Write a reviewable `deploy-final.sh` (never run it itself);
   `check-deploy` lints it; the user runs it.

The existing `stage1-architect-prompt.md` is the **audit** version; reworking it
into this interview shape is tracked in TODO.md.

---

## 7. Hard safety rules (never drift)

- **No accounts / no logins.** Local only.
- **Loopback only.** Inference servers bind `127.0.0.1`, never `0.0.0.0`.
- **No `sudo`, `pacman -S/-R`, `rm -rf`, bootloader edits**, or writes outside
  the state dir, without the user's explicit approval.
- **Built-in tools only.** `omarchy-snapshot` + local file backups — never a
  third-party dotfile backup tool.
- **Two restore points** per Stage 0 run (pre-change + known-good), and the
  snapshot prompt **defaults to yes** (the easy path is the safe path).
- **1-swap cap**, preserved across re-runs — Stage 1 can never swap twice
  because of a re-run.
- **Reviewable, never auto-run.** Stage 1 writes `deploy-final.sh`; the user
  lints (`check-deploy`) and runs it.

---

## 8. Anti-drift checklist

Before any change to Stage 0, Stage 1, or the picker, confirm it is consistent
with:

- [ ] §3 — the AI is the researcher/judge; the picker is a tool, not the judge.
- [ ] §3 — the user confirms; the drift guard is the user, not a script.
- [ ] §4 — the staging model is bias toward highest reasoning, newest-first,
      with a Pi-sized (not Hermes-sized) reserve.
- [ ] §6 — Stage 1 is interview → research → judge → propose → confirm, with a
      recorded criteria file as the single source of truth.
- [ ] §7 — all hard safety rules intact.
- [ ] §9 — Stage 2 integrations are proposed, confirmed, and bounded; never autonomous.

If a change would violate one of these, stop and reconcile first.

---

## 9. Stage 2 — confirmed integrations & self-setup (future direction, not yet designed)

After Stage 1 selects and deploys the model, there is a natural extension: the
selected AI helps set up the rest of the stack the interview revealed the user
wants. But it must be **bounded and confirmed, never autonomous**:

- **Scope:** connection points, integrations (e.g. Hermes email access, which
  needs credentials/OAuth), service config — anything the interview surfaced.
- **Guardrails (same as everything else):** propose → confirm → reviewable →
  never silent or autonomous. Email/credential flows are sensitive; each
  integration is a separate confirmed step (like `deploy-final.sh`).
- **Why bounded:** open-ended "the AI completes its own setup" is exactly where
  drift and safety risk creep in. The drift guard stays the user.
- **Gaming-session unload (recorded so it's not forgotten):** if the user is a
  gamer and wants the AI to step aside during gaming sessions, provide a mechanism
  to **unload the model while gaming** (free GPU/memory) and **reload after** —
  e.g. detect a gaming session, stop/unload the Lemonade model, reload when done.
  This is a Stage 2 system integration, **not** a model-selection input: it should
  not change the model pick. Design it after the final model is established.
- **Status:** future direction. Design it *after* Stage 1 (interview + selection)
  is solid. Tracked in TODO.md.