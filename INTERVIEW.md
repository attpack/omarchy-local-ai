# Interview design — "what a good model for me and my system looks like"

> **Status: DESIGN LOCKED.** The open questions are resolved (see "Resolved
> decisions" below), and this has folded into `stage1-architect-prompt.md`, which
> now implements the interview → research → judge → propose → confirm flow.
> [DESIGN.md](DESIGN.md) §6 remains the high-level source of truth.

---

## Purpose

A user installs local AI and generally does **not** know (a) what they need it for,
or (b) what their hardware can really do. The interview closes gap (a); the
hardware probe (already done in Stage 0) covers gap (b). Together they answer:

> **"What does a good model for *me*, on *this system*, look like?"**

The interview's output is a machine-readable **criteria file** (`criteria.env`) —
the single source of truth for model selection. The AI judges against it; the user
confirms it. (*AI judges, user confirms, hardware bounds* — DESIGN.md §3.)

## Design principles

1. **Concrete, not abstract.** The user doesn't know the jargon. Ask about
   scenarios ("show the AI a screenshot to debug a UI"), not features ("do you
   want vision capability?").
2. **Short.** 4 questions + 1 confirmation. It's an interview, not a survey.
3. **Sensible defaults.** Omarchy is a coding + OS tool, so tool-calling is on by
   default and coding is a likely preset. The user shouldn't fight defaults.
4. **Hardware-aware.** The interview knows the hardware. It reports it, and tails
   options to what's feasible (don't offer what can't fit).
5. **Anti-drift.** Incidental questions don't change the criteria. The user
   confirms every criterion before it's recorded.
6. **The AI judges, the user confirms.** The interview produces a *proposal*; the
   user is the check on "did the AI promote something I didn't ask for?"

---

## The flow

**Phase 0 — Report (no questions).** State what was found and what's possible, so
the user is grounded before answering anything:

> "Here's your system: GPU **[AMD RX 9070, 16 GB VRAM]**, RAM **[30 GB]**,
> **[16 GB class]**. I'm running **[Qwen3.5-9B]** as a staging model. Realistically,
> hardware like yours runs **[top 3 candidates]** well. Let me ask a few quick
> questions to find the best fit for *you*."

Then **Q1–Q4** below, then **Q5 — Confirm**.

---

## The questions & answer set

### Q1 — Primary use → `PRESET`

*"What will you use this AI for most? Pick the closest — we can blend later."*
(single-select)

| Option | `PRESET` | Notes |
|---|---|---|
| Coding & development | `coding` | Omarchy's default use case |
| General questions, writing, brainstorming | `general` | |
| Creative work (writing, ideas, roleplay) | `creative` | |
| Desktop & OS help (maintaining this machine) | `desktop` | Omarchy-specific |
| A bit of everything | `mixed` | No single-family bias |

The anchor for everything else.

### Q2 — Capabilities → `CAP_*` (multi-select)

*"Beyond typing and chat, what should the AI be able to do? Pick all that apply."*

| Option | Criterion | Default | Notes |
|---|---|---|---|
| Use tools & control the system (run commands, edit files) | `CAP_TOOLCALL` | **on** | It's a coding agent; on by default |
| See images & screenshots (e.g. debug a UI from a screenshot) | `CAP_VISION` | off | Unlocks vision/VL model classes |
| Handle very long documents or whole codebases at once | `CAP_LONG_CONTEXT` | off | Needs big context + KV-cache room |
| Understand & speak voice (talk to it / have it talk back) | `CAP_SPEECH` | off | Likely a Stage 2 integration, not the chat model |
| Deep step-by-step reasoning (math, logic, hard problems) | `CAP_REASONING` | off | Often implied by `coding`/`creative` |

Multi-select, 0/1 each.

### Q3 — Quality vs speed → `PREFERENCE`

*"When there's a tradeoff, which matters more to you?"* (single-select)

| Option | `PREFERENCE` | Effect on selection |
|---|---|---|
| Best possible quality (I'll wait a bit longer) | `quality` | Relax the fit-headroom penalty; prefer bigger/reasoning models that still fit |
| Fast responses (I'll accept a little less quality) | `speed` | Prefer MoE (fast active params) + smaller quant; tighten headroom |
| Balanced | `balanced` | Current scoring behavior |

Directly addresses the scoring-balance finding (the headroom penalty vs. capability
tension from the re-examination).

### Q4 — Harness → `HARNESS`, `HERMES_WANTED`

*"Which AI harness do you want to use?"* (single-select)

| Option | `HARNESS` | `HERMES_WANTED` |
|---|---|---|
| Pi (default — ships with Omarchy, lightweight) | `pi` | 0 |
| Hermes (heavier, more integrations) | `hermes` | 1 |
| Not sure — recommend one for me | `pi` (recommend) | 0 |

Hermes needs more context (heavier prompt budget); Pi leaves more room for the
model. "Not sure" → recommend Pi.

### Q5 — Confirm (the anti-drift guard)

*"Here's what I heard. Does this match what you want? Anything to add, remove, or
change? This is what I'll use to pick your model."*

> - Main use: **[coding]**
> - Capabilities: **[tools, vision, long context]**
> - Priority: **[best quality]**
> - Harness: **[Pi]**

The user confirms or corrects. **Only confirmed criteria are written to
`criteria.env`.** Incidental questions during the interview ("can it see images?")
are answered but do **not** enter the criteria unless the user selects them.

> **Deferred (recorded so it's not forgotten):** a future lightweight question —
> *"Are you a gamer, and do you want the AI to step aside during gaming
> sessions?"* — may be added to set a flag for the **Stage 2 gaming-unload
> mechanism** (unload the model while gaming, reload after). It does **not** drive
> model selection. The mechanism is designed after the final model is established
> (DESIGN.md §9).

---

## The criteria file (`criteria.env`)

```sh
PRESET=coding            # coding|general|creative|desktop|mixed
CAP_TOOLCALL=1           # 0/1 (default 1)
CAP_VISION=0             # 0/1
CAP_LONG_CONTEXT=0       # 0/1
CAP_SPEECH=0             # 0/1
CAP_REASONING=0          # 0/1
PREFERENCE=balanced      # quality|speed|balanced
HARNESS=pi               # pi|hermes
HERMES_WANTED=0          # 0/1 (derived from HARNESS)
```

Written to `~/.local/state/omarchy-local-ai/criteria.env`. The picker/selection
reads *this*, never the transcript.

---

## How the AI judges (criteria → model)

The AI reads `criteria.env` + the hardware probe + the live catalog, and judges.
The picker is a *tool* it calls for candidates + fit numbers; the AI decides
(DESIGN.md §3). This is guidance, not a rigid formula — **hardware bounds
everything**:

- **Hardware (given).** The model must fit `fit_budget` with KV-cache headroom.
  This is a hard floor, not a preference.
- **`PRESET`.** `coding` → favor coder families (Qwen3-Coder, Devstral) +
  reasoning. `general`/`creative` → favor general/reasoning families (Qwen4,
  Qwen3.5, gpt-oss). `desktop` → favor tool-calling + general. `mixed` → no
  family bias; lean on capabilities + `PREFERENCE`.
- **`CAP_TOOLCALL=1`.** Require tool-calling (most modern models have it; exclude
  non-tool models).
- **`CAP_VISION=1`.** Unlock vision/VL models (excluded by default otherwise).
  *Tradeoff:* vision models are often weaker at coding — weigh against `PRESET`.
- **`CAP_LONG_CONTEXT=1`.** Favor large-context models; size the KV cache for long
  context (may force a smaller model to fit the cache).
- **`CAP_SPEECH=1`.** Usually a **Stage 2** integration (Superwhisper STT / a TTS
  model), not the chat model. Flag for Stage 2; don't force it into the chat pick.
- **`CAP_REASONING=1`.** Favor reasoning models (newest generation, larger MoE).
- **`PREFERENCE`.** `quality` → relax headroom penalty, prefer bigger/reasoning
  that still fits. `speed` → prefer MoE + smaller quant. `balanced` → current.
- **`HARNESS`/`HERMES_WANTED`.** Hermes → size context for its heavier prompt
  budget; configure the harness accordingly.

---

## Resolved decisions (locked for implementation)

The design questions below were resolved with sensible defaults so the interview can
be implemented. Each is recorded so the reasoning is visible and can be overturned
later. These decisions are reflected in `stage1-architect-prompt.md` (Step 3, Judge).

1. **Speech → Stage 2 integration, not a chat-model requirement.** `CAP_SPEECH=1`
   flags an integration (Superwhisper for STT; a separate TTS model), never a
   requirement on the chat model. It is not forced into the chat pick.
2. **`mixed` preset → drop family bias entirely.** "A bit of everything" means no
   single-family preference; lean purely on capabilities + `PREFERENCE` + hardware
   bounds.
3. **`quality` relaxes the headroom penalty but keeps a safety margin.** "Best
   quality" allows a higher fill (the >85% penalty softens), but the KV cache must
   still fit and the model must never exceed `fit_budget`. A judgement guideline,
   not a rigid rule — hardware is the hard floor. (This is the scoring-balance
   finding from the re-examination.)
4. **Vision → full switch to vision-capable models, weighted by `PRESET`.** When
   `CAP_VISION=1`, vision is a hard requirement, so the pick moves to a vision-capable
   (VL) model; among those, prefer the best `PRESET` fit (vision models are often
   weaker at coding, so that is weighed).
5. **Hardware-tailored questions → yes, tailor.** Report the hardware and offer only
   feasible options (caveat or hide what cannot fit). Keep it simple — tailoring
   filters options; it does not add questions.
6. **Question count → 4 questions + confirm is right.** It stays short; no more.
7. **Power-user mode → keep it simple for everyone.** No granular expert questions in
   the interview; the AI can go deeper in follow-up if the user wants.
8. **`CAP_REASONING` → stays an opt-in Q2 option (default off), but reasoning is
   generally favoured.** Reasoning quality is favoured for coding/desktop regardless
   (newest generation, larger MoE); `CAP_REASONING=1` strengthens that, and
   `PREFERENCE=speed` is the explicit tradeoff against it. Keeps user agency while
   staying aligned with the reasoning-first direction (DESIGN.md §4.2).

---

## Next step

The interview shape now lives in `stage1-architect-prompt.md` (Step 1). Next:
field-test the flow end-to-end on the test machine (interview → `criteria.env` →
research → judge → propose → confirm → `deploy-final.sh`).