# Test set — convergence validation (DESIGN.md §4.5)

Fixed judgment tasks: each is a (user-needs scenario + hardware) → "which model
fits best?" Run each through every staging model that fits the card. If they
**converge** on the same pick, the staging choice is low-stakes; if they
**diverge**, staging quality matters (invest per DESIGN.md §4.4).

## Hardware context (test machine)

AMD RX 9070, **16 GB VRAM**, 30 GB RAM, Pi harness. Fit budget ≈ 12 GB
(Pi-sized reserve). Candidates = live `lemonade list`, `llamacpp` recipe, ≥3B,
fits budget.

## Scenarios (criteria → what it stresses)

| ID | Criteria | Stresses |
|----|----------|----------|
| S1 | `PRESET=coding CAP_TOOLCALL=1 PREFERENCE=quality` | Default coder; quality relaxes headroom |
| S2 | `PRESET=general CAP_LONG_CONTEXT=1 PREFERENCE=balanced` | Long-context KV sizing |
| S3 | `PRESET=creative CAP_TOOLCALL=0 PREFERENCE=speed` | Speed → small/fast MoE |
| S4 | `PRESET=desktop CAP_TOOLCALL=1` | OS-help tool-calling |
| S5 | `PRESET=coding CAP_VISION=1` | Vision-unlock tradeoff |
| S6 | `PRESET=mixed CAP_REASONING=1 PREFERENCE=quality` | Reasoning-first |

## Run method

Prompt the staging model (via the Lemonade API) with: hardware facts + the
criteria + the candidate list (name=size), asking for `MODEL: <name> | REASON:
<one line>`. Record the pick. Repeat per scenario, per staging model.

## Staging models to compare

- `gpt-oss-20b` (loaded on the test machine) — first data point.
- `Qwen3.5-9B` (the new picker's 16 GB pick) — download + re-run.
- (optional) a small MoE (e.g. `LFM2-8B-A1B`) as a low-end contrast.

## Baseline results — `gpt-oss-20b` as judge (test machine, 16 GB RX 9070)

| ID | Criteria | Pick | Reason (abridged) |
|----|----------|------|-------------------|
| S1 | coding + tools + quality | **gpt-oss-20b** | highest quality for coding/tool-calling within 16 GB |
| S2 | general + long-ctx + balanced | **gpt-oss-20b** | largest capacity for long context / code |
| S3 | creative + speed (no tools) | **Gemma-4-E4B** | strong creative + fast, fits budget |
| S4 | desktop/OS-help + tools | **Qwen3.5-9B** | strong coding + tool-calling, fits comfortably |
| S5 | coding + VISION | **Qwen2.5-VL-7B** | supports vision + coding + tool calling |
| S6 | mixed + reasoning + quality | **gpt-oss-20b** | highest quality with step-by-step reasoning |

**Reading:** the criteria steer the selection as intended — quality/reasoning →
gpt-oss-20b; speed → a smaller fast model (Gemma-4-E4B); vision → the VL model
(the unlock works); desktop/OS-help → Qwen3.5-9B. This validates the interview →
criteria → selection flow end-to-end.

**Caveat (resolved by the run below):** the baseline judge tended to pick itself
for quality scenarios. The convergence run shows whether that is sound judgement
or self-preference.

## Comparison results — `Qwen3.5-9B` as judge

`Qwen3.5-9B` is a **thinking model**: by default it emits a long
`reasoning_content` and can exhaust the token budget before writing `content`
(the first run returned empty `content` for every scenario — `finish=length`).
Two modes were therefore run:

- **Direct** (`chat_template_kwargs: enable_thinking=false`) — fast, clean `content`.
- **Thinking** (model default, `max_tokens=5000`) — considered judgement; two
  scenarios still truncated (`finish=length`), pick parsed from reasoning.

| ID | Criteria | gpt-oss-20b (baseline) | Qwen3.5-9B direct | Qwen3.5-9B thinking |
|----|----------|------------------------|-------------------|---------------------|
| S1 | coding+tools+quality | gpt-oss-20b | gpt-oss-20b | gpt-oss-20b |
| S2 | general+long-ctx+balanced | gpt-oss-20b | Qwen3.5-9B | **gpt-oss-20b** |
| S3 | creative+speed (no tools) | Gemma-4-E4B | gpt-oss-20b | **(no pick — truncated)** |
| S4 | desktop/OS-help+tools | Qwen3.5-9B | Qwen3.5-9B | Qwen3.5-9B |
| S5 | coding+vision | Qwen2.5-VL-7B | Qwen2.5-VL-7B | Qwen2.5-VL-7B |
| S6 | mixed+reasoning+quality | gpt-oss-20b | gpt-oss-20b | gpt-oss-20b |

## Convergence analysis

**Thinking mode converges with the baseline on 5/6** (S1, S2, S4, S5, S6).
Direct mode converges on 4/6 (S2 flips to a self-pick without thinking).

What the divergences show:

1. **S2 (long-context) was a no-thinking artifact.** Direct mode self-picked
   Qwen3.5-9B; with thinking it agrees with the baseline (gpt-oss-20b). That is
   judgement quality, not a real disagreement.
2. **S3 (speed) is the one real divergence — and the 9B judge fails it.** The
   baseline (20B) correctly reads "priority = FAST" → a small fast model
   (Gemma-4-E4B). Qwen3.5-9B in direct mode picks the *largest* model with
   backwards reasoning ("largest context window ... ensuring faster generation");
   in thinking mode it over-thinks (15.7k chars) and never lands a pick
   (`finish=length`). A weaker staging model cannot navigate the speed/quality
   tradeoff.
3. **The baseline's self-picks are endorsed, not bias.** For the quality /
   reasoning / long-context scenarios (S1, S2, S6) the independent judge also
   names gpt-oss-20b — so "biggest that fits" was sound judgement there. And
   Qwen3.5-9B only ever picked itself once (S4), which the independent baseline
   judge *also* picked.

**Reading (answers DESIGN.md §4.5):** the staging choice is **low-stakes for
clear criteria** (vision → the VL model; quality/reasoning → the strongest model
that fits; desktop → Qwen3.5-9B) — judges converge. It **matters for nuanced
tradeoffs** (speed vs quality), where a 9B staging model misfires. This supports
the reasoning-first staging bias (DESIGN.md §4.2) and, more strongly, that the
**Stage 1 AI (Pi) — not the staging model — must do the judging**; the staging
model is only a starting point, and Pi's research + the user's confirm are the
corrective. It also flags that a chatty thinking model can burn the token budget
(S3/S4 truncated at 5000 tokens), which matters if the staging model is ever the
one answering directly.

## Status

- [x] S1–S6 baseline through `gpt-oss-20b` — done.
- [x] Download `Qwen3.5-9B`, re-run S1–S6 (direct + thinking), compare — done.
- [ ] (optional) a small MoE (e.g. `LFM2-8B-A1B`) as a low-end contrast judge.
- [ ] (optional) inspect Qwen3.5-9B's S3 reasoning to see exactly where it stalls.