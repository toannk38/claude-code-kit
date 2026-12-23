---
name: dual-brainstorm
description: Use during design brainstorming (together with superpowers:brainstorming). Claude and agy (Gemini Carbon/Neon/Argon/Hydrogen high) each write an independent design, then Claude synthesizes them and settles the final approach. If agy cannot run, continue with Claude only.
---

# Two-design brainstorming: Claude + agy

Purpose: get two independent designs from two different model families for the same requirements, then synthesize them with verification, to explore new directions and catch wrong assumptions/hallucinations before writing the spec.

## When to run
- In `superpowers:brainstorming`, after the user has confirmed the Playback and the work is classified as "project", before the Written design step.
- Or when the user invokes this skill directly (`/dual-brainstorm`).
- Skip for a quick task / small change, unless the user asks for it.

## Working directory
`docs/superpowers/specs/drafts/YYYY-MM-DD-<topic>/`, assigned to the variable `DIR`, containing:
- `brief.md`: the requirements (no solution)
- `brief_agy_prompt.md`: the brief + instructions for agy
- `design-claude.md`: design A
- `design-agy.md`: design B (if agy runs)
- `synthesis.md`: the synthesis table
The drafts directory does not need to be committed unless the user wants it.

## Step 1: Write the brief (requirements only)
From the confirmed Playback rounds, write a self-contained `brief.md` (agy does not see this session):
- Purpose, goals, non-goals, current state, constraints (stack, infrastructure, scale, deadline), prior art.
- Paths of the relevant files/directories in the repo.
- Do NOT include approaches, chosen technologies, or Claude's design suggestions, unless they are constraints the user stated.
- Required outline for both designs: (1) Approach summary, (2) Architecture & components, (3) Data/schema, (4) API/interfaces, (5) Error handling & edge cases, (6) Testing, (7) Risks & unverified assumptions, (8) Alternatives considered and why they were rejected.

## Step 2: Claude writes design A and SAVES IT FIRST
Write `design-claude.md` following the outline. Mark `[unverified]` on every claim about an API/library/version that has not been checked. Only move to step 3 once the file is saved. Do not edit design A after reading design B; every adjustment goes into the synthesis.

## Step 3: agy writes design B

### Prompt
`brief_agy_prompt.md` = the contents of `brief.md` + this closing paragraph:
"Design the solution yourself, following exactly the outline above. Only read files in the repo; do not create/edit any file. Prefer the built-in read tools (read_file, list_dir, grep_search); only run read-only shell commands (find, ls, grep, rg, cat, head, wc, git log/show/diff) when really needed, and if a command is denied, skip it and keep writing. Mark anything you are not sure about with [guess]. Return the entire design as markdown, in the same language as the brief."

### Model (high reasoning level only)
In priority order, take the first model present in `agy models`:
1. Gemini Carbon, high
2. Gemini Neon, high
3. Gemini Argon, high
4. Gemini Hydrogen, high
5. None of the above: treat agy as unavailable and switch to Claude-only mode (see below).
- Only accept slugs of the form `...-<family>-high` (e.g. `gemini-4-carbon-high`). If a family only has an Orchestrator variant (e.g. `gemini-pro-orchestrator-argon`) or has no high variant, skip that family; do not use xhigh.
- Do NOT use Claude models in agy (Opus/Sonnet), and do not drop to low/medium.
- If CLAUDE.md or the environment already sets `AGY_MODEL`, the script uses that value.

### Calling agy
Run from the repo root. `<skill-dir>` is the "Base directory for this skill" that Claude Code shows when it loads the skill (user-level install: `~/.claude/skills/dual-brainstorm`; project level: `.claude/skills/dual-brainstorm`). The script picks the model and tries two ways of calling agy (stream-json, then an emulated TTY). Never use `--dangerously-skip-permissions`.

```bash
bash "<skill-dir>/scripts/run_agy.sh" "$DIR/brief_agy_prompt.md" "$DIR/agy_raw"
```

Results:
- Exit 0: stdout has `OK MODEL=<slug> METHOD=... OUT=<file>` (the stream-json method adds `TEXT=<out>.md`, the already extracted answer: copy it into `design-agy.md`). A `.txt` file (TTY method) is cleaned text output: copy the design part into `design-agy.md`. A `WARN AGY_DENIED`/`WARN f=...` line = agy still answered but had some commands blocked: tell the user and send the permission command verbatim.
- Exit 5 (`FAIL AGY_DENIED`): agy stopped because a shell command was blocked. The script prints the blocked commands and one command line that grants permission (after `AGY_ALLOW_CMD`). **Do not run that command yourself** (it edits the user's global configuration): send it verbatim to the user with the list of blocked commands and the ⚠ warnings if any; continue in Claude-only mode. If the user grants permission right away, run the script again once.
- Exit 3 (no model found): run `agy models` once and look for a high slug yourself in the order Carbon → Neon → Argon → Hydrogen (skipping Orchestrator variants). If there is one, run the script again with `AGY_MODEL=<slug>`. If not, switch to Claude-only mode.
- Any other non-zero exit (agy not installed, not logged in, out of quota, timeout, empty output): read `agy_raw.err` for the reason, then switch to Claude-only mode. Do not retry more than once.

### Claude-only mode (when agy is unavailable)
- Tell the user in one sentence: agy could not run, the short reason (taken from the error), and that the brainstorm continues with Claude only. Do not stop to wait for the user.
- Never write "agy's design" on its behalf.
- To make up for the missing second viewpoint, Claude critiques design A itself, section by section, as a demanding reviewer. For each section, give at least one serious alternative and one assumption that may be wrong. Write it into `synthesis.md` as "Design A + self-critique".
- The verification in Step 4 is still done in full.
- The first line of `synthesis.md` says: `Mode: Claude only (agy unavailable: <reason>)`.

## Step 4: Synthesis with verification
Compare each section of the outline. Put each item in one category:
- **Same in both**: keep it, but still verify any specific technical claim (two models agreeing is not evidence).
- **Only in one**: judge it against the constraints in the brief; accept or reject it with a reason.
- **Factual conflict** (does the API have function X, what does a version support, system limits): verify with the code in the repo, official docs, or a quick test run; record the evidence.
- **Conflict of choice/trade-off** (both valid): summarize the two options, recommend one, and let the user decide.

Do not favour design A just because it is your own; if design B is better in a section, say so clearly.

Write `synthesis.md`. The first line states the mode and the agy model used (say explicitly if Carbon was not available and a later model in the list was used). Present it to the user as:

| Item | Claude (A) | agy (B) | Decision | Reason / evidence |
|---|---|---|---|---|

Add short lists: "Valuable new ideas from agy", "Wrong assumptions caught", "Needs the user's decision". Ask the user about the points to decide, one question at a time, in the Superpowers style.

## Step 5: Return to the Superpowers flow
Once the user has decided: write the final spec to `docs/superpowers/specs/YYYY-MM-DD-<topic>-design.md` (or the location the user chose), with a short "Decision sources" section pointing to `synthesis.md`. Continue with the builder check, wait for the user's approval, then `superpowers:writing-plans` as usual.
