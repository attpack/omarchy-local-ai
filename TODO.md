# TODO — next implementation steps

Captured so the direction in [DESIGN.md](DESIGN.md) is not lost and nothing drifts.
Ordered by priority. **DESIGN.md is the source of truth**; if a step below conflicts
with it, reconcile with DESIGN.md first.

> **CURRENT DIRECTION (2026-12-28): Route 2 — "AI decides, scripts do."** Full
> rationale in [app_goals.md](app_goals.md). The Route 1 sections below (§1–§7) are
> kept as history/rationale and are **superseded** by the Route 2 plan in §0.

---

## 0. Route 2 — AI decides, scripts do (current plan)

**Principle:** the AI makes exactly one decision — *which model* — and scripts do all
the mechanics. "AI = the decision. Scripts = the work. Any mechanism that is efficient
and reliable."

### Design decisions (settled)
- **Harness is an explicit user choice** (Pi or Hermes) at install time, replacing
  Stage 0's auto-detect.
- **Stage 0 still loads the best-fit model** (the picker — "newest that fits").
- **The AI's only job:** a short prompt that asks 2–4 onboarding questions (use case,
  speed-vs-quality, vision/long-context), reads hardware (`state.env`) + the live
  catalog (`lemonade list`), and decides **keep-or-swap** (swap capped at 1). It
  records the decision by calling a helper — it never hand-writes files.
- **Scripts apply the decision:** swap the model if needed, configure the OS (service,
  helpers, env, endpoint), and emit `deploy-final.sh` via `make-deploy`.
- **User confirms** and runs the deploy (unchanged).

### Open design point (decide during implementation)
- Does `apply` *generate* `deploy-final.sh` for the user to run (current safety model),
  or *apply directly* after confirmation (more seamless, still reversible via
  snapshot/backups)? Leaning: generate + user runs, to keep the human in the loop.

### Implementation steps
- [ ] Harness-choice prompt (Pi / Hermes) in `stage0-bootstrap.sh` / `install.sh`.
- [ ] `stage1-decision-prompt.md` — the short (~1–2 KB) AI decision prompt: onboarding
      Q&A → keep/swap → call `omarchy-local-ai decide`.
- [ ] `decide` helper (script): records `criteria.env` + `model-decision.env` from the
      AI's call (the AI never writes these by hand).
- [ ] `apply` helper (script): reads the decision → swap if needed → OS config →
      `make-deploy` → `deploy-final.sh`.
- [ ] Rewire the `install.sh` auto-chain: Stage 0 → decision prompt (Pi/Hermes) → apply.
- [ ] Retire `stage1-architect-prompt.md` (Route 1) once Route 2 is proven.
- [ ] Revise `DESIGN.md` §6 (Stage 1) to Route 2 after implementation.
- [ ] Full Route 2 runthrough on testpc.
- [ ] Fix the `SKIP_UPDATE_CHECK=1 curl … | bash` docs bug (the env var binds to curl,
      not bash) in README + index.html + the install.sh hint.

### Superseded (Route 1) — kept for history
§1–§7 below describe the Route 1 "AI as full architect" approach. They remain useful as
rationale (especially §1 staging-model reasoning and §4.5 convergence), but the *flow*
they describe is replaced by §0.

---

## 1. Staging model — bias toward the highest reasoning (DESIGN.md §4)

The staging model runs the Stage 1 interview + research + judgement (in **Pi**), so
its reasoning quality is what makes the whole selection reliable.

- [ ] **Pi-sized reserve (forget the Hermes cache cost).** The current reserve
      (≈25%, min 4 GB) is partly justified by **Hermes's** huge default context and
      big fixed prompt budget. But the interview runs in **Pi**, which is far
      lighter. So the *staging* model's budget should not subtract Hermes-scale
      cache/prompt costs. Concretely:
      - do **not** apply the `HARNESS_MIN_CTX` (Hermes `prompt-size`) bump to the
        **staging** model's context sizing; and
      - consider a smaller staging reserve so a larger, higher-reasoning model
        fits (e.g. a 16 GB card could reach Qwen3-14B / a 30B-A3B MoE instead of
        settling for ~9B).
      - **Test the tradeoff on the test machine** (16 GB RX 9070): confirm the
        larger model still leaves real KV-cache headroom and does not thrash.
      - The *final* model (chosen in Stage 1) may still be Hermes-scale; Stage 1
        sizes its context then. This relaxation is for the **staging** pick only.
- [ ] **Make newest-first / reasoning an explicit primary signal.** Lemonade
      exposes **no quality/reasoning scores** (only name/size/recipe), so recency
      is the best proxy. The family scores already encode generations
      (Qwen4 > Qwen3.8 > Qwen3.5 > Qwen3 …), so newest-first is *partly* in place —
      but it is currently framed as "tool-calling reputation". Reframe/elevate it
      as the deliberate **reasoning proxy** for the staging role, and keep the
      MoE-active-params and size-within-headroom signals as tiebreaks.
- [ ] **Keep the hard bounds.** Reasoning-first is *not* "largest that fits"
      again: retain the ≥3B quality floor, fit-with-headroom, loopback-only, and
      the 1-swap cap downstream.
- [ ] **Finding (from the re-examination):** on a 16 GB card, freeing the Hermes
      reserve (12→13 GB budget) does **not** change the staging pick —
      gpt-oss-20b-mxfp4 (12.10 GB) still loses to Qwen3.5-9B because the
      >85%-fill headroom penalty (-8) and name-based scoring (no MoE-active/quant
      bonus for gpt-oss, whose name hides its 3.6B active) sink it. So the binding
      constraint for "highest reasoning" is the **scoring balance** (headroom
      penalty vs. capability signal), not just the reserve. Biasing toward reasoning
      means the headroom penalty must yield to a capability signal for models that
      still fit with KV reserve — but that trades away KV headroom on unknown
      hardware, so it needs testing and is likely a **Stage-1-AI judgment call**
      rather than a rigid script rule. Also: name-based scoring systematically
      underestimates models whose names hide MoE-active/quant (e.g. gpt-oss).

## 2. Stage 1 — interview → research → judge → propose → confirm (DESIGN.md §6)

- [x] **Rework `stage1-architect-prompt.md`** from a pure audit into the interview
      flow — **done.** It now runs interview → record (`criteria.env`) → research →
      judge → propose → confirm → deploy (DESIGN.md §6). The picker is a tool it
      calls; hardware fit is the hard floor; the user confirms before any swap or
      `deploy-final.sh`.
- [ ] **Criteria file** (`~/.local/state/omarchy-local-ai/criteria.env`) as the
      single source of truth: `PRESET` (coding / creativity / desktop help /
      general), `CAP_TOOLCALL` (default on), `CAP_VISION`, `CAP_LONG_CONTEXT`,
      `CAP_SPEECH`, `HERMES_WANTED`. The picker/selection reads *this*, never the
      transcript.
- [ ] **Anti-drift guard = the user, not a script.** The AI's pick is a *proposal*
      with explicit reasoning that the user confirms. Incidental questions
      ("can it see images?") are answered but do **not** enter the criteria unless
      the user explicitly selects them.
- [ ] **Capability unlocking.** The selection may unlock capability classes the
      default picker excludes — e.g. vision/VL models only when `CAP_VISION=1`.
- [ ] **Hermes question.** Record `HERMES_WANTED`; the actual Hermes install is a
      separate, offered step — never silent.
- [x] **Design the interview questions + answer set** (`INTERVIEW.md`) — **done,
      design locked.** 4 questions + confirm; the 8 open questions are resolved (see
      INTERVIEW.md "Resolved decisions"): speech → Stage 2; `mixed` → no family
      bias; `quality` → relax headroom but keep a margin; vision → full switch to
      VL models weighted by `PRESET`; hardware-tailored options; 4+1 count; keep it
      simple (no expert mode); `CAP_REASONING` opt-in but reasoning generally
      favoured.

## 3. The picker stays a tool, not the judge (DESIGN.md §3)

- [ ] Ensure the Stage 1 AI *calls* the picker for candidates + fit numbers, but
      makes the final decision itself (real research + in-the-moment judgement).
      Do **not** let a rigid script become the final decision-maker.

## 4. Testing & validation

- [ ] Validate the staging-model changes on the test machine (16 GB RX 9070):
      confirm it picks a higher-reasoning model and still fits with headroom.
- [x] Field-test the Stage 1 interview flow on the test machine — **ran** scenario
      coding+vision+quality+Pi: Phase 0 → criteria.env → research → fitness check →
      judge → propose all worked. **Fixed two issues found:** (A) criteria.env
      inline comments break `grep|cut` → prompt now mandates `source`; (B) capability
      detection by name is wrong (`Qwen3.5-9B` is vision-capable via label+mmproj,
      no `-VL`) → prompt now directs label-based detection (pull-to-reveal; labels
      only exist for downloaded models). `deploy-final.sh` step not yet exercised.
- [ ] Re-verify the anti-drift checklist in DESIGN.md §8 after each change.
- [x] **Run the test-set convergence validation (DESIGN.md §4.5)** — done on a
      16 GB RX 9070 (gpt-oss-20b vs Qwen3.5-9B, run in direct + thinking modes).
      **Finding:** thinking-mode converges 5/6; clear criteria (vision / quality /
      reasoning / desktop) are low-stakes. The one real divergence is **speed vs
      quality (S3)**, where the 9B judge misfires (picks the largest model, or
      over-thinks to no pick) while the 20B judge correctly picks a small fast
      model. The baseline's quality self-picks were *endorsed* by the independent
      judge (sound, not bias). → Staging quality matters for nuanced tradeoffs;
      supports reasoning-first staging (§4.2) and Stage 1 AI (Pi) doing the
      judging. Details in TEST-SET.md.

## 5. Docs (anti-drift) — status

- [x] `DESIGN.md` — north star / source of truth.
- [x] `README.md` — aligned (direction notes + DESIGN.md pointer).
- [x] `WORKFLOWS.md` — aligned (direction notes + DESIGN.md pointer).
- [x] `stage1-architect-prompt.md` — direction header added.
- [x] `INTERVIEW.md` — interview design (questions, answers, criteria, judge logic) — **locked & folded into `stage1-architect-prompt.md`**.
- [ ] Keep all docs in sync as the picker / Stage 1 change.

---

## 6. External ranking data (optional enrichment) — DESIGN.md §4.4

- [ ] **Vendor a collated ranking snapshot** (Artificial Analysis capability +
      hardware-fit/speed table) as a static file, refreshed periodically, with
      **offline fallback to the name-based proxy**. Never a hard live dependency.
- [ ] Decide whether it's worth it **after** the §4.5 convergence validation.
      → Convergence is done (TEST-SET.md): clear criteria converge *without* it;
      the gap is nuanced tradeoffs (speed), which a hardware-fit/speed snapshot
      could help, but the bigger lever is Stage 1 AI judgement + user confirm.
      Revisit if field testing shows staging mis-picks mattering in practice.

## 7. Stage 2 — confirmed integrations & self-setup (future) — DESIGN.md §9

- [ ] **Design Stage 2** *after* Stage 1 is solid: the selected AI offers to set
      up integrations the interview revealed (e.g. Hermes email access). Bounded:
      propose → confirm → reviewable; never autonomous.
- [ ] **Gaming-session unload (recorded so it's not forgotten):** the interview may
      ask "are you a gamer / want the AI to step aside during gaming?"; if yes,
      provide a mechanism to **unload the model during gaming** (free GPU/RAM) and
      **reload after**. Stage 2 system integration; design after the final model is
      established. Does **not** affect model selection.