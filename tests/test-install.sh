#!/usr/bin/env bash
# Test install.sh in a fake HOME (never touches the real ~/.claude): bash tests/test-install.sh
set -u
KIT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" GIT_CONFIG_GLOBAL="$T/home/.gitconfig"
unset CLAUDE_CONFIG_DIR
mkdir -p "$HOME/.claude"
fail=0
ok()   { echo "ok   $1"; }
bad()  { echo "FAIL $1"; fail=1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
inst() { bash "$KIT/install.sh" "$@" >"$T/out.log" 2>&1 || { cat "$T/out.log"; return 1; }; }

# existing settings: another hook + an old require-agy entry (different path) that must be replaced, not duplicated
cat > "$HOME/.claude/settings.json" <<'J'
{"model":"opus","hooks":{"PreToolUse":[
 {"matcher":"Bash","hooks":[{"type":"command","command":"echo other"}]},
 {"matcher":"Edit|Write|MultiEdit","hooks":[{"type":"command","command":"bash \"/old/path/require-agy.sh\"","timeout":10}]}
]}}
J
mkdir -p "$HOME/.claude/skills/fe-via-agy" && echo old > "$HOME/.claude/skills/fe-via-agy/SKILL.md"

inst --claude-md; check "user link: install succeeds" '[ $? -eq 0 ]'
check "skill is a symlink to the kit" '[ "$(readlink "$HOME/.claude/skills/dual-brainstorm")" = "$KIT/skills/dual-brainstorm" ]'
check "every skill in the kit is installed" '( for d in "$KIT"/skills/*/; do [ -f "$HOME/.claude/skills/$(basename "$d")/SKILL.md" ] || exit 1; done ) && [ -x "$HOME/.claude/skills/docs-via-agy/scripts/agy-polish.sh" ]'
check "old version backed up outside skills/" 'ls "$HOME"/.claude/backups/claude-code-kit/*/skills/fe-via-agy/SKILL.md >/dev/null 2>&1'
check "hook is a symlink" '[ -L "$HOME/.claude/hooks/require-agy.sh" ]'
S="$HOME/.claude/settings.json"
check "keeps other keys + other hooks" '[ "$(jq -r .model "$S")" = opus ] && jq -e ".hooks.PreToolUse[]|select(.matcher==\"Bash\")" "$S" >/dev/null'
check "exactly 1 require-agy hook, new path" '[ "$(jq "[.hooks.PreToolUse[].hooks[]|select(.command|contains(\"require-agy.sh\"))]|length" "$S")" = 1 ] && jq -r ".hooks.PreToolUse[].hooks[].command" "$S" | grep -qF "$HOME/.claude/hooks/require-agy.sh"'
check "global gitignore has the markers" 'grep -qxF ".claude/.agy-ran-*" "$XDG_CONFIG_HOME/git/ignore"'
check "CLAUDE.md has the kit block" 'grep -c "claude-code-kit:begin" "$HOME/.claude/CLAUDE.md" | grep -qx 1'

cp "$S" "$T/s1"; cp "$HOME/.claude/CLAUDE.md" "$T/c1"; cp "$XDG_CONFIG_HOME/git/ignore" "$T/g1"
inst --claude-md
check "idempotent: settings/CLAUDE.md/gitignore unchanged" 'cmp -s "$S" "$T/s1" && cmp -s "$HOME/.claude/CLAUDE.md" "$T/c1" && cmp -s "$XDG_CONFIG_HOME/git/ignore" "$T/g1"'

# CLAUDE.md already has hand-written rules (any title or language) → skipped, no duplicate block
for title in "$(head -n1 "$KIT/claude-md/rules.md")" "## My own title"; do printf '# mine\n%s\nCall the `dual-brainstorm` skill.\n' "$title" > "$T/manual.md"; cp "$T/manual.md" "$HOME/.claude/CLAUDE.md"
inst --claude-md
check "does not duplicate hand-written rules: $title" 'cmp -s "$HOME/.claude/CLAUDE.md" "$T/manual.md"'; done

inst --uninstall
check "uninstall: removes links + hook entry, keeps other hooks" '[ ! -e "$HOME/.claude/skills/dual-brainstorm" ] && [ ! -e "$HOME/.claude/hooks/require-agy.sh" ] && ! grep -q require-agy "$S" && grep -q "echo other" "$S"'

# Project scope (copy)
P="$T/proj"; mkdir -p "$P"; git -C "$P" init -q
inst --scope project --project "$P" --claude-md
check "project: skill is a copy" '[ -f "$P/.claude/skills/fe-via-agy/SKILL.md" ] && [ ! -L "$P/.claude/skills/fe-via-agy" ]'
check "project: hook uses \$CLAUDE_PROJECT_DIR" 'jq -r ".hooks.PreToolUse[].hooks[].command" "$P/.claude/settings.json" | grep -qF "\$CLAUDE_PROJECT_DIR/.claude/hooks/require-agy.sh"'
check "project: .gitignore + CLAUDE.md" 'grep -qxF ".claude/agy-logs/" "$P/.gitignore" && grep -q "claude-code-kit:begin" "$P/CLAUDE.md"'
inst --scope project --project "$P"
check "project copy re-run: no new backup" '[ ! -d "$P/.claude/backups" ]'

# --skills + --no-hook
P2="$T/proj2"; mkdir -p "$P2"
inst --scope project --project "$P2" --skills dual-brainstorm --no-hook
check "--skills/--no-hook" '[ -d "$P2/.claude/skills/dual-brainstorm" ] && [ ! -e "$P2/.claude/skills/fe-via-agy" ] && [ ! -e "$P2/.claude/settings.json" ] && [ ! -e "$P2/.gitignore" ]'

mkdir -p "$T/proj3"
inst --dry-run --scope project --project "$T/proj3"
check "--dry-run writes nothing" '[ -z "$(ls -A "$T/proj3")" ]'

exit $fail
