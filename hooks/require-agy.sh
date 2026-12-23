#!/usr/bin/env bash
# PreToolUse hook (Edit|Write|MultiEdit): forces frontend tasks through the fe-via-agy skill.
# Blocks edits to FE files (.tsx .jsx .vue .svelte .css .scss .html) in a git repo when there is no
# <root>/.claude/.agy-ran-* marker newer than 60 minutes (created by agy-run.sh).
# Exit 0 = allow, exit 2 = block (stderr is sent to Claude).
set -u

if ! command -v jq >/dev/null 2>&1; then
  echo "require-agy.sh: jq is missing, skipping the fe-via-agy check" >&2
  exit 0
fi

INPUT="$(cat)"
FILE="$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null)"
CWD="$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null)"
[ -n "$FILE" ] || exit 0
[ -n "$CWD" ] || CWD="$PWD"
case "$FILE" in /*) ;; *) FILE="$CWD/$FILE" ;; esac

# Only check FE files
case "$(printf '%s' "$FILE" | tr '[:upper:]' '[:lower:]')" in
  *.tsx|*.jsx|*.vue|*.svelte|*.css|*.scss|*.html) ;;
  *) exit 0 ;;
esac

# Root = the repo/worktree containing FILE (nearest existing parent directory), falling back to cwd.
# Based on the file rather than cwd so a file in a git worktree (including Claude Code's
# .claude/worktrees/) uses that worktree's own marker.
DIR="$(dirname "$FILE")"
while [ ! -d "$DIR" ] && [ "$DIR" != "/" ]; do DIR="$(dirname "$DIR")"; done
ROOT="$(git -C "$DIR" rev-parse --show-toplevel 2>/dev/null || git -C "$CWD" rev-parse --show-toplevel 2>/dev/null || true)"
[ -n "$ROOT" ] || exit 0   # not in a git repo: does not apply

case "$FILE" in
  "$ROOT"/*) REL="${FILE#"$ROOT"/}" ;;
  *) exit 0 ;;             # file outside the repo
esac

# Always allowed: tests, docs/ (Superpowers plans/specs), .claude/, mockups/brainstorms
case "/$REL" in
  *.test.*|*.spec.*|*/__tests__/*|*/tests/*|*/e2e/*) exit 0 ;;
esac
case "$REL" in
  docs/*|.claude/*|.superpowers/*) exit 0 ;;
esac
case "/$REL" in
  */mockup/*|*/mockups/*|*/brainstorm/*|*/brainstorms/*) exit 0 ;;
esac

# A marker newer than 60 minutes → allow:
#   .agy-ran-*    created by agy-run.sh (new feature / UI change tasks)
#   .fe-bugfix-*  created by Claude when fixing an FE logic bug (no agy)
if [ -d "$ROOT/.claude" ] && [ -n "$(find "$ROOT/.claude" -maxdepth 1 \( -name '.agy-ran-*' -o -name '.fe-bugfix-*' \) -mmin -60 -print -quit 2>/dev/null)" ]; then
  exit 0
fi

echo "FE file ($REL, repo: $ROOT) is blocked. New feature / UI change: run the fe-via-agy skill (agy-run.sh) first, and only write the code yourself after AGY_ALL_FAILED. Logic bug (UI unchanged): Claude fixes it directly, creating a marker first: mkdir -p '$ROOT/.claude' && touch '$ROOT/.claude/.fe-bugfix-<id>' (delete it when done)." >&2
exit 2
