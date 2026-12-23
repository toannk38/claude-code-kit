# claude-code-kit

**English** | [Vietnamese](README_vi.md)

A set of home-made skills, a hook and `CLAUDE.md` rules for [Claude Code](https://code.claude.com), with an installer for **user** or **project** level on macOS, Linux and Windows.

The kit is an add-on to [Superpowers](https://github.com/obra/superpowers): Superpowers drives the workflow (brainstorm → plan → implement → review), and this kit brings in a second agent, agy (Antigravity CLI, Gemini models), at two points of that workflow, plus a final polish of the documents Claude writes. [Langfuse](https://langfuse.com) tracing is recommended so you can see what each agent actually did.

> Personal, unofficial project. Not affiliated with or endorsed by Anthropic, Google, Superpowers or Langfuse.

## How it fits together

| Superpowers step | What the kit adds | Who does what |
|---|---|---|
| `brainstorming` | `dual-brainstorm` | Claude and agy each write an independent design; Claude verifies, synthesizes and asks you to decide |
| `writing-plans` | rules in `CLAUDE.md` | Claude labels UI tasks `[FE → fe-via-agy]` |
| `subagent-driven-development` / `executing-plans` | `fe-via-agy` + `require-agy.sh` | agy codes the UI task first; Claude reviews, verifies and fixes |
| any step that produces a document for people | `docs-via-agy` | Claude writes; agy polishes the prose; Claude checks that no fact or meaning changed |
| `systematic-debugging`, `test-driven-development`, reviews | nothing, used as is | Claude |

## What's inside

| Component | Description |
|---|---|
| `skills/dual-brainstorm` | During `superpowers:brainstorming`, Claude and agy (Gemini Carbon/Neon/Argon/Hydrogen high) each write an independent design, then Claude synthesizes them with verification. If agy fails, it continues with Claude only. |
| `skills/fe-via-agy` | FE tasks that create/change the UI: agy codes first at one of 3 levels, `standard`/`advanced`/`complex` (model, effort and timeout are set in `skills/fe-via-agy/models.conf`), then Claude reviews + fixes; Claude only writes the code itself on `AGY_ALL_FAILED`. Claude fixes FE logic bugs directly. |
| `skills/docs-via-agy` | After Claude writes a README, guide, report or proposal, agy (Gemini Neon medium, fallback Helium medium, set in `skills/docs-via-agy/models.conf`) returns a polished copy. A script reports changed code, links, numbers and headings; Claude checks the meaning, then updates the file. Not used for specs, plans or agent instructions. The text is sent to Gemini, so files with secrets are skipped. |
| `hooks/require-agy.sh` | PreToolUse hook (Edit/Write/MultiEdit): blocks edits to `.tsx .jsx .vue .svelte .css .scss .html` files when there is no `.claude/.agy-ran-*` / `.claude/.fe-bugfix-*` marker. |
| `hooks/langfuse_otel.py` | (recommended, `--langfuse`) Sends traces to Langfuse over OTLP: a Claude Code Stop hook (1 trace per turn, with generations and tools), and every agy call made by the skills. |
| `claude-md/rules.md` | The accompanying rules (when to call dual-brainstorm, fe-via-agy and docs-via-agy, the `[FE → fe-via-agy]` label in plans…). The installer inserts them into `CLAUDE.md` with `--claude-md`. |

## Requirements

| | macOS | Ubuntu/Debian | Windows |
|---|---|---|---|
| Shell | `brew install bash` (bash ≥ 4; `/bin/bash` 3.2 is not enough) | built in | [Git for Windows](https://git-scm.com/download/win) (Git Bash) — Claude Code on Windows needs it too |
| jq | `brew install jq` | `sudo apt install jq` | `winget install jqlang.jq` |
| timeout, sha1sum | `brew install coreutils` (the scripts use `gtimeout`/`shasum` automatically) | built in | built into Git Bash |
| Superpowers | Claude Code plugin, see below | same | same |
| agy (Antigravity CLI) | install + log in | install + log in | install + log in |
| uv (only for Langfuse) | [install uv](https://docs.astral.sh/uv/) | same | `winget install astral-sh.uv` |

The skills still work without agy: dual-brainstorm switches to Claude-only mode, fe-via-agy returns `AGY_ALL_FAILED` so Claude writes the code itself, and docs-via-agy keeps Claude's text.

## Installation

### 1. Superpowers

In Claude Code:

```
/plugin install superpowers@claude-plugins-official
```

Other ways to install it are in the [Superpowers README](https://github.com/obra/superpowers#installation).

### 2. The kit

```bash
git clone https://github.com/toannk38/claude-code-kit.git ~/claude-code-kit
cd ~/claude-code-kit
```

#### User level (applies to every project)

```bash
./install.sh --claude-md     # macOS / Linux / Git Bash — symlinks into ~/.claude + rules in ~/.claude/CLAUDE.md
./install.sh                 # skills + hook only, without the rules
```

```powershell
.\install.ps1 -ClaudeMd      # Windows PowerShell (copies files, calls install.sh through Git Bash)
.\install.ps1
```

With Superpowers, use `--claude-md`: those rules are what tells Claude to call the kit's skills at the right step of the Superpowers workflow.

#### Project level (committed with the repo, for the whole team)

```bash
./install.sh --scope project --project ~/code/my-app --claude-md
```

```powershell
.\install.ps1 -Scope project -Project C:\code\my-app -ClaudeMd
```

Result in the project: `.claude/skills/…`, `.claude/hooks/require-agy.sh`, the hook registered in `.claude/settings.json` (as `bash "$CLAUDE_PROJECT_DIR/.claude/hooks/require-agy.sh"`), the agy log/marker lines added to `.gitignore`, and the rules block in `CLAUDE.md`.

### 3. Langfuse (recommended)

```bash
./install.sh --langfuse
```

See [Tracing the agents with Langfuse](#tracing-the-agents-with-langfuse).

### Options

| `install.sh` | `install.ps1` | Meaning |
|---|---|---|
| `--scope user\|project` | `-Scope` | Where to install (default `user`) |
| `--project DIR` | `-Project` | Project directory (default: current directory) |
| `--mode link\|copy` | (always copy) | `link`: symlink to this repo, `git pull` updates it. `copy`: copy the files. Default: link for user, copy for project |
| `--skills a,b` | `-Skills a,b` | Install only some skills |
| `--no-hook` | `-NoHook` | Do not install the hook |
| `--claude-md` | `-ClaudeMd` | Insert/update the rules block in `CLAUDE.md` (between the `<!-- claude-code-kit:begin/end -->` markers) |
| `--langfuse` | (run `install.sh` in Git Bash) | Configure Langfuse, see below |
| `--uninstall` | `-Uninstall` | Remove what the kit installed |
| `--dry-run` | `-DryRun` | Only print what would be done |

The installer can be re-run any number of times. Whatever it replaces (old skills, `settings.json`, `CLAUDE.md`) is backed up to `<.claude>/backups/claude-code-kit/<timestamp>/` (outside `skills/` so Claude does not load the old copy). An old hook pointing to `require-agy.sh` at another path is replaced, not duplicated. If `CLAUDE.md` already has hand-written rules (outside the markers), the installer skips it to avoid duplicates.

## Tracing the agents with Langfuse

With several agents involved (Claude, agy with several Gemini models and fallbacks), the chat alone does not show who did what. Tracing is optional, but recommended to answer questions such as:

- Which agy model and level ran for a task, how long it took, and whether it failed and fell back to the next model.
- What exactly was sent to agy (the full spec/brief) and what it answered.
- Which tools Claude called in a turn, with their input/output, and how many tokens each generation used.

| Trace | One per | Contents |
|---|---|---|
| `Claude Code - Turn N` | your prompt → Claude's final answer | generations (model, tokens), tool calls with input/output; session = the Claude Code session |
| `agy - fe-via-agy` | model attempt on a UI task | spec, log, model, status and failure reason; metadata `task`, `level`; session `fe-via-agy-<task>` |
| `agy - dual-brainstorm` | agy design run | brief, design, model, status; session `dual-brainstorm-<topic>` |
| `agy - docs-via-agy` | model attempt on a document | prompt with the document, polished text, model, status; session `docs-via-agy-<file>` |

Filter by the tags `claude-code`, `agy`, `fe-via-agy`, `dual-brainstorm` and `docs-via-agy`. Current limits: the inner steps of Claude subagents are not traced (only the tool call that started them), and agy traces have no token counts.

> **Privacy:** traces contain your prompts, Claude's answers, and tool input/output, which can include source code, file contents and secrets printed by commands. Only send them to a Langfuse instance you trust (self-host if needed), and turn tracing off for sensitive projects with `--langfuse-off`.

### Setup

Works with Langfuse cloud or self-hosted; the server must have the OTLP endpoint `/api/public/otel/v1/traces`, i.e. v3 or later. Needs [uv](https://docs.astral.sh/uv/).

```bash
# 1. Default keys for every project (user level): asks for host, public key, secret key (hidden input)
./install.sh --langfuse
./install.sh --langfuse --langfuse-host https://langfuse.example.com

# 2. A project that needs its own key pair (overrides the default): asks whether to use separate keys
./install.sh --scope project --project ~/code/app --langfuse
./install.sh --scope project --project ~/code/app --langfuse-inherit   # back to the default keys
./install.sh --scope project --project ~/code/app --langfuse-off       # turn off for this project
```

- User level: writes `TRACE_TO_LANGFUSE`, `LANGFUSE_BASE_URL`, `LANGFUSE_PUBLIC_KEY`, `LANGFUSE_SECRET_KEY` to the `env` block of `~/.claude/settings.json` (chmod 600), and adds a single `Stop` hook running `uv run … langfuse_otel.py stop-hook`.
- Project level: separate keys live in `<project>/.claude/settings.local.json` (added to `.gitignore`, not committed). Claude Code gives this file priority over the user-level settings, so the project uses its own keys while other projects keep the default ones.
- agy: `agy-run.sh`, `run_agy.sh` and `agy-polish.sh` read the same variables (Claude Code passes `env` down to Bash commands); each agy call becomes one `agy - <skill>` trace.
- No TTY (CI, scripts): use `--langfuse-host`, `--langfuse-public-key` and the `LANGFUSE_SECRET_KEY` environment variable.
- Langfuse v4 in `events_only` mode only accepts traces over OTLP (which the kit uses). The old read API `/api/public/traces` returns 404; view the data in the web UI or through `/api/public/v2/observations`.
- Hosts behind Cloudflare: the kit always sends `User-Agent: claude-code-kit/1.0`, because Browser Integrity Check blocks the default `Python-urllib` UA (403).
- The installer checks host + keys (`GET /api/public/projects`) after saving. Errors while sending traces are only logged to `~/.claude/state/claude-code-kit-langfuse.log` and never block Claude Code. `LANGFUSE_DEBUG=true` enables detailed logging, `LANGFUSE_MAX_CHARS` (default 20000) limits the input/output length.

## Updating

- `link` installs: `cd ~/claude-code-kit && git pull` is all you need.
- `copy` installs (projects, Windows): `git pull`, then run the install command again.

Restart your Claude Code session after installing/updating the hook.

## Changing the agy models

Edit `skills/fe-via-agy/models.conf` (one line per level) or `skills/docs-via-agy/models.conf` (one `polish` line): timeout, then `model:effort` pairs tried in order. Check it, then commit:

```bash
bash skills/fe-via-agy/scripts/agy-run.sh --check      # check the slugs against `agy models`
bash skills/docs-via-agy/scripts/agy-polish.sh --check
git commit -am "Change agy models"
```

## Adding a new skill

1. Create `skills/<name>/SKILL.md` (frontmatter `name`, `description`), plus `scripts/` and `tests/` if needed.
2. In `SKILL.md`, call scripts as `"<skill-dir>/scripts/…"` (Claude Code states the "Base directory for this skill" when it loads a skill) instead of a hardcoded `~/.claude/...` path, so the skill works at both user and project level.
3. Add tests as `skills/<name>/tests/test-*.sh` and run `bash tests/run-all.sh`.
4. Commit; the installer picks up every directory in `skills/` that has a `SKILL.md`.

## Tests

```bash
bash tests/run-all.sh
```

`tests/test-install.sh` runs the installer in a fake HOME and never touches your real `~/.claude`.
