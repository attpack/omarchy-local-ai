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

**Caveat:** only one staging model so far, and it tends to pick itself for the
quality scenarios. Whether that is sound judgement or self-preference is exactly
what the convergence run (a second judge) will disentangle.

## Status

- [x] S1–S6 baseline through `gpt-oss-20b` — done (table above).
- [ ] Download `Qwen3.5-9B`, re-run S1–S6, compare convergence.