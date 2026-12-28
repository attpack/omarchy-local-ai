# app_goals.md — the local-AI deploy: the goal, two routes, and the way forward

*Written 2026-12-28 after the second testpc runthrough. This is the direction document:
what we are building, the two ways we have tried/considered to get there, and the
principle that decides between them.*

## The goal (identical under both routes)

One command on a fresh Omarchy Linux machine bootstraps a complete, private, local AI:

```
curl -fsSL https://attpack.github.io/omarchy-local-ai/install.sh | bash
```

The end state:

- a local model is running (Lemonade, loopback-only — nothing leaves the machine);
- no accounts, no logins, no cloud, no telemetry;
- the model is a good fit for the user's hardware **and** what they actually want to do;
- the OS is configured so it survives reboots (service, shell helpers, environment);
- the chosen coding harness (Pi or Hermes) is wired to the model;
- everything is reviewable and reversible (snapshots + file backups; the user confirms).

## The principle that decides between the routes

> **The AI's only job is the one genuinely complex decision — which model fits this
> hardware and this user. Everything else is mechanics, and mechanics belong in
> scripts, because scripts are efficient and reliable and a small local model is not.**

An 8–12B local model is a fine *decision-maker* and a poor *foreman*. It can weigh
"16 GB VRAM + wants to code + wants speed" and pick a model. It cannot be trusted to
reliably write a 300-line script, edit the right files, and resist executing things —
especially after its context has been compacted. So the line is:

- **AI = decision.** One judgment call, a few inputs, an explanation.
- **Scripts = work.** Every file, every config, every command. Deterministic,
  testable, repeatable. "Any mechanism that is efficient and reliable."

---

## Route 1 — "AI as full architect" (what we have been building)

### The flow
Stage 0 (scripts) installs Lemonade and loads a staging model. Stage 1 then hands the
AI (Pi, running on the staging model) the *entire* remainder:

1. probe the hardware and report (Phase 0);
2. interview the user (use case, capabilities, preferences, harness);
3. record the answers as `criteria.env`;
4. research the live catalog and measured hardware;
5. judge which model wins;
6. propose it with reasoning and wait for confirmation;
7. author `deploy-final.sh` (service, helpers, IDE config, memory file) for the user
   to review and run.

The idea: the AI is researcher *and* judge, the old picker is demoted to a tool, the
user confirms. "AI judges, user confirms, hardware bounds."

### Why we tried it
It keeps judgment in one place, adapts to any hardware/use-case combination without
hard-coded rules, and the AI can explain *why* — which is more trustworthy than a
score table.

### What broke (measured, not guessed)
- **Field test #2:** the AI tried to hand-write the ~300-line `deploy-final.sh`. The
  write exceeded the single-response output budget, the harness refused the malformed
  tool call, and its "re-issue with complete arguments" hint was unsatisfiable — an
  infinite loop at the deploy step.
- **Runthrough #3 (after the template fix):** the AI *still* hand-authored the deploy
  script instead of running the `make-deploy` generator; wrote it to the wrong
  directory; offered to **execute** it (the one thing the design forbids); and never
  wrote `criteria.env` at all.
- **Root cause (session log):** the session compacted twice; the significant compaction
  landed exactly at the interview→deploy transition. The 13 KB prompt's instructions
  (use the generator, never execute, record criteria) were summarized away, and the 9B
  model fell back to its defaults.

### The lesson
The more we ask the AI to *do*, the more that can go wrong — and the failure is silent.
No amount of prompt wording fixes a task that is too large for the model's reliable
working memory under compaction. We patched a symptom (template + generator) while the
disease (AI as foreman) remained.

---

## Route 2 — "AI decides, scripts do" (the new direction)

### The flow
1. **Scripts** install Lemonade and load the newest/best model that fits the hardware
   (the existing picker — "load the newest that fits").
2. **User** picks a harness once: **Pi or Hermes** (an explicit choice, not auto-detect).
3. **AI** (running on the staged model) does exactly one thing — the model decision. It
   asks a few short onboarding questions (what will you use this for? speed or quality?
   need vision / long context?), looks at the hardware and the live catalog, and decides:
   *keep the staged model, or swap to a better fit* (swap still capped at one). The AI
   effectively "changes its own model."
4. **Scripts** apply the decision and do all the mechanics: swap the model if needed,
   install the service + helpers + environment ("configure the OS"), wire the endpoint
   and harness ("connect its endpoints"), and emit the reviewable `deploy-final.sh`
   (always via `make-deploy`, never by the model).
5. **User** reviews and confirms.

### Why it is better
- **Reliability:** the mechanics are scripts. They do not forget, truncate, misplace
  files, or "helpfully" execute things. The unreliability we kept hitting is removed
  from the critical path.
- **Right-sized AI:** the AI's task shrinks from "run a seven-phase architecture
  engagement" to "ask three questions, pick a model." A short, focused task fits
  comfortably in a small model's working memory — compaction cannot eat instructions
  that were never long-winded.
- **Safety by construction:** the AI never writes the deploy script, never edits the OS,
  never runs the deployment. Its worst mistake is a bad model pick — caught by user
  confirmation. The blast radius of AI error collapses.
- **It matches the evidence:** both field tests failed at the *mechanics* (writing
  files, executing), never at the *judgment*. Route 2 keeps the AI where it is strong
  and removes it from where it is weak.

### What it keeps from Route 1
- The AI still makes the genuine judgment call (hardware × use case → model), with
  reasoning the user can check.
- The user still confirms before anything changes.
- Hardware still bounds everything.
- "AI judges, user confirms, hardware bounds" survives — only the AI's job description
  got smaller and honest.

### Trade-offs to watch
- Scripts now own more, so they must be tested hard — they are the load-bearing wall.
- The AI's decision must be *meaningful*: it should refine the "newest that fits"
  default, not rubber-stamp it. (A speed-focused user should not get the largest model;
  a vision need should pull a vision-capable one.)
- Onboarding questions still happen — but short and focused, feeding the one decision.

---

## Verdict

**Route 2 is the right design, and the runthroughs proved it the hard way.** The
instinct behind Route 1 was correct — a judgment call *should* be made by an AI that can
weigh variables and explain itself. The mistake was scope: we made the AI the foreman of
the whole install. The fix is not a better prompt or a bigger template; it is giving the
AI exactly one decision and giving the scripts everything else.

> **AI = the decision. Scripts = the work. Any mechanism that is efficient and reliable.**

## Concrete shape of Route 2 (where the code goes)

| Step | Owner | Notes |
|---|---|---|
| install + update preflight | script | `install.sh` (exists) |
| detect hardware, load best-fit model | script | `stage0-bootstrap.sh` picker (exists) |
| choose harness (Pi / Hermes) | script prompt | explicit choice, replaces auto-detect |
| onboarding Q&A + model decision | **AI** | short, focused; keep-or-swap (≤ 1) |
| apply: swap / service / helpers / env / endpoint | script | new "apply" step + `make-deploy` |
| review + confirm | user | unchanged |

The 13 KB Stage 1 architect prompt collapses to a ~1–2 KB decision prompt. The AI is
invoked once, briefly, to decide — and the scripts carry the rest.