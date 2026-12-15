#!/usr/bin/env bash
# PreToolUse hook (Edit|Write|MultiEdit): ép task frontend đi qua skill fe-via-agy.
# Chặn sửa file FE (.tsx .jsx .vue .svelte .css .scss .html) trong git repo khi chưa có
# marker <root>/.claude/.agy-ran-* mới hơn 60 phút (do agy-run.sh tạo).
# Exit 0 = cho phép, exit 2 = chặn (stderr được gửi cho Claude).
set -u

if ! command -v jq >/dev/null 2>&1; then
  echo "require-agy.sh: thiếu jq, bỏ qua kiểm tra fe-via-agy" >&2
  exit 0
fi

INPUT="$(cat)"
FILE="$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null)"
CWD="$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null)"
[ -n "$FILE" ] || exit 0
[ -n "$CWD" ] || CWD="$PWD"
case "$FILE" in /*) ;; *) FILE="$CWD/$FILE" ;; esac

# Chỉ kiểm tra file FE
case "$(printf '%s' "$FILE" | tr '[:upper:]' '[:lower:]')" in
  *.tsx|*.jsx|*.vue|*.svelte|*.css|*.scss|*.html) ;;
  *) exit 0 ;;
esac

# Root = repo/worktree chứa FILE (thư mục cha gần nhất còn tồn tại), fallback về cwd.
# Lấy theo file chứ không theo cwd để file trong git worktree (kể cả .claude/worktrees/ của
# Claude Code) dùng đúng marker của worktree đó.
DIR="$(dirname "$FILE")"
while [ ! -d "$DIR" ] && [ "$DIR" != "/" ]; do DIR="$(dirname "$DIR")"; done
ROOT="$(git -C "$DIR" rev-parse --show-toplevel 2>/dev/null || git -C "$CWD" rev-parse --show-toplevel 2>/dev/null || true)"
[ -n "$ROOT" ] || exit 0   # không nằm trong git repo: không áp dụng

case "$FILE" in
  "$ROOT"/*) REL="${FILE#"$ROOT"/}" ;;
  *) exit 0 ;;             # file ngoài repo
esac

# Luôn cho phép: test, docs/ (plan/spec Superpowers), .claude/, mockup/brainstorm
case "/$REL" in
  *.test.*|*.spec.*|*/__tests__/*|*/tests/*|*/e2e/*) exit 0 ;;
esac
case "$REL" in
  docs/*|.claude/*|.superpowers/*) exit 0 ;;
esac
case "/$REL" in
  */mockup/*|*/mockups/*|*/brainstorm/*|*/brainstorms/*) exit 0 ;;
esac

# Có marker mới hơn 60 phút → cho phép:
#   .agy-ran-*    do agy-run.sh tạo (task tính năng mới / chỉnh giao diện)
#   .fe-bugfix-*  Claude tạo khi sửa bug logic FE (không dùng agy)
if [ -d "$ROOT/.claude" ] && [ -n "$(find "$ROOT/.claude" -maxdepth 1 \( -name '.agy-ran-*' -o -name '.fe-bugfix-*' \) -mmin -60 -print -quit 2>/dev/null)" ]; then
  exit 0
fi

echo "File FE ($REL, repo: $ROOT) đang bị chặn. Tính năng mới / chỉnh giao diện: chạy skill fe-via-agy (agy-run.sh) trước, chỉ tự code khi AGY_ALL_FAILED. Bug logic (không đổi giao diện): Claude tự sửa, tạo marker trước: mkdir -p '$ROOT/.claude' && touch '$ROOT/.claude/.fe-bugfix-<id>' (xoá khi xong)." >&2
exit 2
