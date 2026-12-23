---
name: fe-via-agy
description: Use for every frontend task that BUILDS or CHANGES UI — a new feature/page/component/view/form, or changing layout, styling (CSS/SCSS/Tailwind), markup, visual design, responsive behaviour — in React, Vue, Svelte, Next/Nuxt or plain HTML/CSS/JS/TS, before writing that code. agy (Antigravity CLI, Gemini models set per level in models.conf) writes the code first; Claude reviews, verifies and fixes; Claude codes it itself only after AGY_ALL_FAILED. NOT for logic bug fixes in frontend code (wrong state, event handling, data flow, validation, API calls, crashes) — Claude fixes those directly (use .fe-bugfix marker for the hook). Applies inside Superpowers executing-plans and subagent-driven-development (tasks labelled [FE → fe-via-agy]). Not for brainstorming or writing-plans.
---

# fe-via-agy: agy codes first, Claude reviews + fixes

agy does not see this conversation. It only sees the spec file you write and the repo.

## Scope: which tasks go through agy
| Through agy (this skill) | Claude fixes directly (do NOT use agy) |
|---|---|
| New feature with a UI: page, component, view, form, modal… | Logic bug: wrong state, event handler, data flow, validation, API call, error handling, crash, race condition |
| UI change: layout, style, markup, responsive, component redesign | Type/build/lint bug, refactor that does not change the UI |
| UI bug that needs significant layout/style/markup changes | Logic fix with only a tiny markup change (adding 1 attribute, changing 1 prop) |

If unsure, ask: "When this is done, will the UI look different or have a new screen/component?" Yes → agy. No → Claude.

**Logic bugs (Claude fixes directly):** follow superpowers:systematic-debugging / TDD as usual. Before editing an FE file, create a marker for the hook, then delete it when done:
```bash
mkdir -p .claude && touch .claude/.fe-bugfix-<id>    # short id, e.g. bug-cart-total
# ... fix, verify ...
rm -f .claude/.fe-bugfix-<id>
```
Do not use this marker to avoid agy for a new feature or a UI change.

## Model per phase
Models, effort and timeouts are in `models.conf` next to this file. Read that file when you need the current values; if the user wants to change models, edit that file and run `agy-run.sh --check`.

| Phase | Level | Who |
|---|---|---|
| Reading requirements, plan, spec (steps 1–3), review + fix (step 5) | `claude` | Claude in the current session. When dispatching a subagent for an FE task: `inherit` → do not pass `model`/`effort`, even when another skill says to always state the model; any other value → pass exactly that value. |
| Code (step 4) | `standard` | agy, light model, medium effort. |
| Code (step 4) | `advanced` | agy, light model, high effort. |
| Code (step 4) | `complex` | agy, Neon. |

Check from top to bottom and stop at the first level that matches:
1. `complex`: the user/plan asks for a polished design (landing page, main screen, close match to a mockup/Figma, building or changing a design system); a layout shared by many pages changes; or the task has two or more `advanced` signs and cannot be split.
2. `advanced`: there is one sign: complex state (several state sources, optimistic updates, a multi-step form with dependent steps); complex interaction (drag and drop, hand-drawn canvas/SVG, multi-step animation, virtual scroll); edits to several files whose interfaces/state must match each other.
3. `standard`: everything else, including components, forms, CRUD, style changes, and the same repeated change across many files.

If the plan already states a level for the task, use that level. Urgency is not a reason to change the level.

## Hard rules (for tasks in agy's scope)
- Do NOT write FE code yourself (except test files) before running `agy-run.sh` for that task.
- Only write FE code yourself after getting `AGY_ALL_FAILED`.
- The `require-agy.sh` hook (`~/.claude/hooks/` or the project's `.claude/hooks/`) blocks Edit/Write on `.tsx .jsx .vue .svelte .css .scss .html` files in a git repo when there is no `.claude/.agy-ran-*` or `.claude/.fe-bugfix-*` marker (newer than 60 minutes). For a task in agy's scope, being blocked means you are taking a shortcut: go back to step 1. Do not `touch` an `.agy-ran-*` marker yourself to get around the hook. The only exception: when the review/fix of a task agy HAS already run takes longer than 60 minutes, you may `touch .claude/.agy-ran-<task-id>` for that same task.
- UI-only `.js/.ts` files are not checked by the hook but still follow this skill.

## Steps

Run every command from the root of the repo/worktree you are working in (Superpowers worktrees too).

### 1. Base
```bash
BASE=$(git rev-parse HEAD); git status --porcelain
```
Note both. Do NOT commit WIP. Choose a short, unique `TASK_ID` (e.g. `task3-login-form`; in a plan, use the task number).

### 2. TDD (when following superpowers:test-driven-development)
- Claude writes the tests and watches them FAIL (RED) as usual. The hook allows test files.
- agy only writes the implementation that makes the tests pass. Put the test paths + the test command in the spec as acceptance criteria.

### 3. Spec: `.claude/agy-task-<TASK_ID>.md`
Each spec contains exactly one task: extract that task's part, do not paste the whole plan (light models easily miss requirements when instructions are long). If a task is too big, split it into several specs, each with its own `TASK_ID`, and run them sequentially.

It must be self-contained. Before writing it, read `package.json` (scripts, framework, versions), 1–2 existing components of the same kind, the design tokens/theme, and the directory structure. Include:
1. **Goal**: quote the task from the plan/brief verbatim if there is one, plus the interfaces (props, export names, types) that other tasks use.
2. **Files/folders allowed to edit/create**: the heading `## Files/folders allowed to edit/create` is required, with one `` - `the/path` `` per line (relative to the repo; the first `...` token on the line is the path). The script grants agy `write_file` permission for **exactly those paths only**; if agy writes anywhere else it is denied and the whole run stops, so grant enough for it to split files on its own:
   - New feature/component: list the feature's **directory**, with a trailing `/`, which includes subdirectories (e.g. `` - `src/features/profile/` ``). It may not exist yet.
   - Shared directories where the task needs new files (hooks, types, styles, i18n, assets): list those directories too.
   - Single files outside those directories (route, barrel `index.ts`, theme): list each file.
   - Do not grant the repo root, all of `src/`, backend/API directories or test-only directories. If a granted directory already has files that must not be touched, name those files in the Constraints section.
   - A glob is reduced to its parent directory. Without this section the script stops with `AGY_SPEC_ERROR`.
3. **Stack + conventions**: framework/versions, styling (Tailwind/CSS modules/…), existing components/hooks to reuse (with paths), design tokens, naming conventions, i18n if any. Write the real names and signatures of components, props, hooks, APIs and data types, plus library versions (taken from the code and `package.json`, not from memory).
4. **Constraints**: do not edit the backend/API, do not edit test files, do not add dependencies unless the spec allows it, do not commit; handle loading/error/empty states; basic a11y (label, alt, role, focus, keyboard).
5. **Acceptance criteria + test commands that must pass** (test file paths, lint/typecheck/test commands). Write commands that run from the repo root, without `cd ... &&` (e.g. `node --test dashboard/static/tests/`), and the commands must be in agy's `permissions.allow`, otherwise agy is blocked and stops.

### 4. Run agy
```bash
bash "<skill-dir>/scripts/agy-run.sh" .claude/agy-task-<TASK_ID>.md <TASK_ID> <standard|advanced|complex>
```
- `<skill-dir>` is the "Base directory for this skill" that Claude Code shows when it loads the skill (user level: `~/.claude/skills/fe-via-agy`; project level: `.claude/skills/fe-via-agy`).
- Call Bash with `timeout: 2400000`. If the tool still enforces a lower limit, use `run_in_background: true` and wait for the completion notification; do not poll.
- The script tries that level's models from `models.conf` in order; override once with `AGY_MODELS` (full slugs) and `AGY_TIMEOUT`. Logs: `.claude/agy-logs/`.
- A later model runs on a working tree that an earlier model may have left half-edited (the script does not revert). When reviewing, read both logs.
- Exit 1 (`AGY_USAGE`/`AGY_CONFIG`/`AGY_SPEC_ERROR`): agy has not run. Fix the arguments or the spec and run again; if `models.conf` is wrong, tell the user. This is not `AGY_ALL_FAILED`.
- Exit 2 (not a git repo): the skill cannot be applied; follow the original workflow and tell the user so.

### 5. `AGY_OK` → review + fix
1. Run the lint, typecheck, test and build commands the project has (read the `package.json` scripts). Read the real output.
2. `git diff $BASE` and `git status --porcelain` (including new files). Look for: out-of-scope edits, made-up imports/APIs/components/props, code deleted by mistake, hardcoding (colours, strings, URLs instead of tokens/i18n/config), edited test files, new dependencies, `console.log`/leftover code. If agy's answer has a `MISSING INFORMATION` section, handle each line: look it up in the code/plan and fill it in yourself; only ask the user when it is the user's decision. `AGY_WARN` means agy had a shell command blocked: check for unfinished parts. When the output has `AGY_DENIED` + `AGY_ALLOW_CMD` (on OK as well as `AGY_ALL_FAILED`): **do not run** the permission command yourself (it edits the user's global configuration); send it verbatim to the user with the list of blocked commands and the ⚠ warnings if any. The log (`.claude/agy-logs/*.log`) lists every tool agy called (`[run_command ERROR] <command>` = blocked); the `.jsonl` file with the same name is the raw output.
3. Check the UI: loading/error/empty states, responsive, basic a11y. If there is Playwright/e2e, run it.
4. Fix until clean. Revert out-of-scope edits by agy, only those parts (`git checkout $BASE -- <file>` only for files that were clean at base, otherwise edit by hand). Do not change tests to fit the code; if a test is wrong, tell the user.

### 6. `AGY_ALL_FAILED`
- Tell the user in 1 line: which models failed, why, and the log path (from the script output).
- Claude implements it with the original workflow (TDD/Superpowers) and verifies fully as in steps 5.1 and 5.3. The marker has been created, so the hook allows it.

### 7. Finish the task
```bash
rm -f .claude/.agy-ran-<TASK_ID> .claude/agy-task-<TASK_ID>.md
```
- fe-via-agy never commits by itself. Commit according to the commit step of the plan/workflow in progress (Superpowers), only `git add` the task's files, and never add `.claude/agy-*`. Check `git status` before committing.
- Keep the logs in `.claude/agy-logs/` (the installer already added them to the global gitignore or the project's `.gitignore`).

### 8. Report (in the task report / final message)
- Who coded: `agy <slug>, level <level>` (from the `AGY_OK` line) or `Claude (AGY_ALL_FAILED: <reason>)`.
- List of bugs/problems Claude fixed in agy's code (one item per line, file:line).
- Lint / typecheck / test / build results (command + result). Superpowers implementer: write them in the report file, with the TDD evidence the template requires.

## When running inside Superpowers
- FE tasks run SEQUENTIALLY, never in parallel: every agy run shares the same working tree. Do not dispatch two FE implementers at the same time.
- subagent-driven-development: the implementer subagent of an FE task runs this skill (the controller says so in the dispatch prompt). The implementer still commits per the plan and writes the report per the template. The Superpowers task reviewer and final review stay as they are.
- executing-plans: Claude is the implementer. The "Implement" step of an FE task = steps 3–5 of this skill. `task-start`/`task-done`, ledger and commits stay as they are.
- The review in this skill only makes sure the code works and passes verification. The overall review (spec compliance, quality, whole-branch) is done by the Superpowers task reviewer / code-reviewer / verification-before-completion; do not duplicate it.
- Logic bug tasks in a plan (without the `[FE → fe-via-agy]` label) or in systematic-debugging: Claude/the implementer fixes them directly, using the `.fe-bugfix-*` marker.
- brainstorming and writing-plans do NOT call agy through this skill (mockups in `.superpowers/brainstorm/` are ignored by the hook). It is only called at the implement step.

## Common mistakes
| Thought | Reality |
|---|---|
| "It's a 1-line CSS change, why call agy" | Still a UI change. Run agy; if it is small, it finishes quickly. |
| "There's a bug in the component, let agy fix it" | Logic bug → Claude fixes it directly (`.fe-bugfix-*` marker). agy is only for new features / UI changes. |
| "It's a new feature, but calling it a fix is faster" | New UI or a UI that looks different → agy. |
| "agy left it half-done, rewriting it myself is faster" | Only write the code yourself on AGY_ALL_FAILED. On AGY_OK, review + fix agy's code. |
| "A short spec is enough, agy will understand" | agy does not see the conversation. Without files/conventions/tests it guesses, and guesses wrong. |
| "The test fails because the test is wrong, just edit the test" | Tests are the acceptance criteria. Tell the user. |
| "Run two FE tasks in parallel to save time" | Two agy runs writing to one working tree. Run them sequentially. |
