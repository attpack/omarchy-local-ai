# Interview design — "what a good model for me and my system looks like"

> **Status: FOR REVIEW.** This is the *design* for the Stage 1 interview, not the
> implementation. [DESIGN.md](DESIGN.md) §6 is the high-level flow; this doc is the
> detailed question/answer design. Once you steer the open questions at the bottom,
> this folds into `stage1-architect-prompt.md`.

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

## Open questions (for your review)

These are the design decisions I want your steer on before implementing:

1. **Speech — chat model or Stage 2?** I lean **Stage 2** (Superwhisper handles
   STT; TTS is a separate model). So `CAP_SPEECH=1` flags an integration, not a
   chat-model requirement. Agree?
2. **`mixed` preset — how much family bias to drop?** If the user picks "a bit of
   everything," should the AI drop all family preferences and lean purely on
   capabilities + speed/quality?
3. **How aggressively should `quality` relax the headroom penalty?** This is the
   scoring-balance finding. Should "best quality" let a ~90%-fill model win, or
   still keep a safety margin?
4. **Vision — full switch or secondary?** When `CAP_VISION=1`, switch entirely to
   a vision model, or keep a strong coder/chat model and add vision as secondary?
   (Vision models are often worse at coding.)
5. **Hardware-tailored questions?** Should the interview skip/tailor infeasible
   options (e.g. don't offer long-context on an 8 GB card that can't fit it)? I
   lean **yes** — report hardware, tailor. But it adds complexity.
6. **Question count.** Is 4 questions + confirm right, or too many / too few?
7. **Power-user mode.** Granular questions for experts (exact context size, quant
   preference, model family), or keep it simple for everyone? I lean **keep it
   simple** — the AI can go deeper in follow-up if the user wants.
8. **`CAP_REASONING` — question or always-on?** Reasoning is almost always wanted
   for a coding/OS agent. Keep it as an opt-in capability, or always-on (and let
   `PREFERENCE=speed` be the way to opt out)?

---

## Next step

Once you've steered the open questions, this folds into
`stage1-architect-prompt.md` (the interview shape), and we field-test it on the
test machine.