#!/usr/bin/env bash
# claude-code-kit installer — macOS, Linux, Windows (Git Bash).
# Cài skill + hook vào level user (~/.claude) hoặc level dự án (<project>/.claude).
# Chạy lại bao nhiêu lần cũng được (idempotent). Viết tương thích bash 3.2 (macOS /bin/bash).
set -eu

KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
SCOPE=user
PROJECT_DIR="$PWD"
MODE=""
SKILLS=""
WITH_HOOK=1
WITH_CLAUDE_MD=0
UNINSTALL=0
DRY_RUN=0
HOOK_NAME="require-agy.sh"
MARK_BEGIN="<!-- claude-code-kit:begin -->"
MARK_END="<!-- claude-code-kit:end -->"
GITIGNORE_LINES=".claude/agy-logs/
.claude/agy-task-*.md
.claude/.agy-ran-*
.claude/.fe-bugfix-*"

usage() {
  cat <<EOF
Cách dùng: ./install.sh [tuỳ chọn]

  --scope user|project   user: ~/.claude (mặc định) | project: <dir>/.claude
  --project DIR          thư mục dự án khi --scope project (mặc định: thư mục hiện tại)
  --mode link|copy       link: symlink về repo này (git pull là cập nhật luôn)
                         copy: chép file (chạy lại install.sh để cập nhật)
                         mặc định: link cho user, copy cho project; Windows luôn copy
  --skills a,b           chỉ cài các skill này (mặc định: tất cả trong skills/)
  --no-hook              không cài hook require-agy.sh
  --claude-md            chèn/cập nhật khối quy ước (claude-md/rules.md) vào CLAUDE.md
  --uninstall            gỡ những gì kit đã cài (skill được chuyển vào thư mục backup)
  --dry-run              chỉ in các việc sẽ làm
  -h, --help

Ví dụ:
  ./install.sh                                   # user level, symlink
  ./install.sh --claude-md                       # kèm quy ước vào ~/.claude/CLAUDE.md
  ./install.sh --scope project --project ~/code/app --claude-md
  ./install.sh --skills fe-via-agy --no-hook
  ./install.sh --uninstall
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --scope) SCOPE="${2:?}"; shift 2 ;;
    --project) PROJECT_DIR="${2:?}"; shift 2 ;;
    --mode) MODE="${2:?}"; shift 2 ;;
    --skills) SKILLS="${2:?}"; shift 2 ;;
    --no-hook) WITH_HOOK=0; shift ;;
    --claude-md) WITH_CLAUDE_MD=1; shift ;;
    --uninstall) UNINSTALL=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Tuỳ chọn không hợp lệ: $1" >&2; usage >&2; exit 1 ;;
  esac
done

info() { printf '  %s\n' "$*"; }
warn() { printf '  ⚠ %s\n' "$*" >&2; }
die()  { printf '✗ %s\n' "$*" >&2; exit 1; }
run()  { if [ "$DRY_RUN" = 1 ]; then printf '  [dry-run] %s\n' "$*"; else "$@"; fi; }

# ---------- Nền tảng ----------
OS="$(uname -s)"
IS_WIN=0
case "$OS" in MINGW*|MSYS*|CYGWIN*) IS_WIN=1 ;; esac

case "$SCOPE" in user|project) ;; *) die "--scope phải là user hoặc project" ;; esac
if [ -z "$MODE" ]; then
  if [ "$SCOPE" = user ]; then MODE=link; else MODE=copy; fi
fi
case "$MODE" in link|copy) ;; *) die "--mode phải là link hoặc copy" ;; esac
if [ "$IS_WIN" = 1 ] && [ "$MODE" = link ]; then
  info "Windows: symlink cần Developer Mode/quyền admin nên dùng --mode copy."
  MODE=copy
fi

if [ "$SCOPE" = user ]; then
  TARGET="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
  SETTINGS="$TARGET/settings.json"
  CLAUDE_MD="$TARGET/CLAUDE.md"
else
  [ -d "$PROJECT_DIR" ] || die "Không thấy thư mục dự án: $PROJECT_DIR"
  PROJECT_DIR="$(cd "$PROJECT_DIR" && pwd)"
  TARGET="$PROJECT_DIR/.claude"
  SETTINGS="$TARGET/settings.json"
  CLAUDE_MD="$PROJECT_DIR/CLAUDE.md"
  [ "$MODE" = link ] && warn "symlink trong dự án trỏ ra ngoài repo dự án: người khác clone về sẽ không dùng được. Nên dùng --mode copy nếu commit .claude/."
fi
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$TARGET/backups/claude-code-kit/$TS"   # ngoài skills/ để Claude không nạp bản backup

if [ -z "$SKILLS" ]; then
  SKILLS="$(cd "$KIT_DIR/skills" && for d in */; do [ -f "$d/SKILL.md" ] && printf '%s ' "${d%/}"; done)"
else
  SKILLS="$(printf '%s' "$SKILLS" | tr ',' ' ')"
fi
for s in $SKILLS; do [ -f "$KIT_DIR/skills/$s/SKILL.md" ] || die "Không có skill '$s' trong $KIT_DIR/skills"; done

# Đường dẫn ghi vào settings.json: trên Windows dùng dạng C:/... để cả cmd lẫn Git Bash hiểu.
native_path() { if [ "$IS_WIN" = 1 ] && command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

# ---------- Kiểm tra phụ thuộc ----------
check_deps() {
  echo "▸ Kiểm tra phụ thuộc ($OS)"
  local missing=0
  command -v git >/dev/null 2>&1 || { warn "thiếu git"; missing=1; }
  if ! command -v jq >/dev/null 2>&1; then
    warn "thiếu jq (bắt buộc cho hook, skill và để installer sửa settings.json)"
    case "$OS" in
      Darwin) info "→ brew install jq" ;;
      Linux)  info "→ sudo apt install jq   (hoặc dnf/pacman)" ;;
      *)      info "→ winget install jqlang.jq" ;;
    esac
    missing=1
  fi
  local bv
  bv="$(bash -c 'echo ${BASH_VERSINFO[0]}' 2>/dev/null || echo 0)"
  if [ "$bv" -lt 4 ]; then
    warn "bash trong PATH là bản $bv.x; script của skill cần bash ≥ 4 (mapfile)."
    [ "$OS" = Darwin ] && info "→ brew install bash  (rồi đảm bảo $(brew --prefix 2>/dev/null || echo /opt/homebrew)/bin đứng trước /bin trong PATH)"
  fi
  if ! command -v timeout >/dev/null 2>&1 && ! command -v gtimeout >/dev/null 2>&1; then
    warn "thiếu timeout"; [ "$OS" = Darwin ] && info "→ brew install coreutils"
  fi
  command -v agy >/dev/null 2>&1 || warn "chưa có agy (Antigravity CLI) trong PATH: skill vẫn cài, nhưng sẽ chạy chế độ chỉ Claude / AGY_ALL_FAILED."
  [ "$missing" = 0 ] || die "Cài các phụ thuộc còn thiếu rồi chạy lại."
}

# ---------- Skill & hook file ----------
# Chuyển thứ đang có ở $1 vào backup (trừ khi đã là symlink về đúng $2).
backup_existing() {
  local dest="$1" src="$2" rel
  if [ -L "$dest" ]; then
    if [ "$(readlink "$dest")" = "$src" ]; then return 0; fi
    run rm -f "$dest"; return 0
  fi
  [ -e "$dest" ] || return 0
  rel="${dest#"$TARGET"/}"
  run mkdir -p "$(dirname "$BACKUP_DIR/$rel")"
  run mv "$dest" "$BACKUP_DIR/$rel"
  info "backup: $dest → $BACKUP_DIR/$rel"
}

place() { # src dest
  local src="$1" dest="$2"
  if [ "$MODE" = copy ] && [ -e "$dest" ] && [ ! -L "$dest" ] && diff -rq "$src" "$dest" >/dev/null 2>&1; then
    info "không đổi: $dest"; return 0
  fi
  backup_existing "$dest" "$src"
  run mkdir -p "$(dirname "$dest")"
  if [ "$MODE" = link ]; then
    if [ -L "$dest" ]; then info "đã link: $dest"; return 0; fi
    run ln -s "$src" "$dest"
    info "link: $dest → $src"
  else
    run cp -R "$src" "$dest"
    info "copy: $src → $dest"
  fi
}

install_skills() {
  echo "▸ Skill → $TARGET/skills ($MODE)"
  for s in $SKILLS; do
    place "$KIT_DIR/skills/$s" "$TARGET/skills/$s"
    [ "$DRY_RUN" = 1 ] || find "$KIT_DIR/skills/$s" -name '*.sh' -exec chmod +x {} + 2>/dev/null || true
  done
}

hook_command() {
  if [ "$SCOPE" = user ]; then
    printf 'bash "%s"' "$(native_path "$TARGET/hooks/$HOOK_NAME")"
  else
    printf 'bash "$CLAUDE_PROJECT_DIR/.claude/hooks/%s"' "$HOOK_NAME"
  fi
}

# Bỏ mọi entry hook chứa require-agy.sh (gỡ trùng/cũ); thêm entry mới nếu $1 khác rỗng.
JQ_HOOK='
  (.hooks // {}) as $h
  | .hooks = $h
  | .hooks.PreToolUse = (
      [ ($h.PreToolUse // [])[]
        | .hooks = [ (.hooks // [])[] | select(((.command // "") | contains($name)) | not) ]
        | select((.hooks | length) > 0) ]
      + (if $cmd == "" then [] else
          [ { matcher: "Edit|Write|MultiEdit",
              hooks: [ { type: "command", command: $cmd, timeout: 10 } ] } ] end))
  | if (.hooks.PreToolUse | length) == 0 then del(.hooks.PreToolUse) else . end
  | if (.hooks | length) == 0 then del(.hooks) else . end'

update_settings() { # cmd ("" = gỡ)
  local cmd="$1" new
  if [ -f "$SETTINGS" ]; then
    new="$(jq --arg cmd "$cmd" --arg name "$HOOK_NAME" "$JQ_HOOK" "$SETTINGS")" || die "settings.json không phải JSON hợp lệ: $SETTINGS"
    if [ "$new" = "$(jq . "$SETTINGS")" ]; then info "settings.json không đổi"; return 0; fi
  else
    [ -n "$cmd" ] || return 0
    new="$(echo '{}' | jq --arg cmd "$cmd" --arg name "$HOOK_NAME" "$JQ_HOOK")"
  fi
  if [ "$DRY_RUN" = 1 ]; then
    info "[dry-run] sẽ ghi $SETTINGS:"; printf '%s\n' "$new" | sed 's/^/      /'; return 0
  fi
  if [ -f "$SETTINGS" ]; then
    mkdir -p "$BACKUP_DIR"; cp "$SETTINGS" "$BACKUP_DIR/settings.json"
    info "backup: $BACKUP_DIR/settings.json"
  else
    mkdir -p "$(dirname "$SETTINGS")"
  fi
  printf '%s\n' "$new" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"
  info "đã cập nhật $SETTINGS"
}

install_hook() {
  echo "▸ Hook $HOOK_NAME"
  place "$KIT_DIR/hooks/$HOOK_NAME" "$TARGET/hooks/$HOOK_NAME"
  [ "$DRY_RUN" = 1 ] || chmod +x "$KIT_DIR/hooks/$HOOK_NAME" 2>/dev/null || true
  update_settings "$(hook_command)"
}

# ---------- gitignore ----------
install_gitignore() {
  local f line
  if [ "$SCOPE" = user ]; then
    f="$(git config --global core.excludesfile 2>/dev/null || true)"
    case "$f" in "~/"*) f="$HOME/${f#\~/}" ;; esac
    [ -n "$f" ] || f="${XDG_CONFIG_HOME:-$HOME/.config}/git/ignore"
  else
    f="$PROJECT_DIR/.gitignore"
  fi
  echo "▸ gitignore → $f"
  run mkdir -p "$(dirname "$f")"
  [ -f "$f" ] || run touch "$f"
  { printf '%s\n' "$GITIGNORE_LINES"; [ "$SCOPE" = project ] && echo ".claude/backups/"; } | while IFS= read -r line; do
    if [ -f "$f" ] && grep -qxF "$line" "$f"; then continue; fi
    if [ "$DRY_RUN" = 1 ]; then info "[dry-run] thêm: $line"; else
      # đảm bảo file kết thúc bằng newline trước khi nối
      [ -s "$f" ] && [ "$(tail -c1 "$f" | od -An -c | tr -d ' ')" != '\n' ] && echo >> "$f"
      echo "$line" >> "$f"; info "thêm: $line"
    fi
  done
}

# ---------- CLAUDE.md ----------
strip_block() { # in file $1 bỏ khối giữa marker
  awk -v b="$MARK_BEGIN" -v e="$MARK_END" '$0==b{skip=1;next} $0==e{skip=0;next} !skip' "$1"
}
install_claude_md() {
  echo "▸ CLAUDE.md → $CLAUDE_MD"
  [ "$DRY_RUN" = 1 ] && { info "[dry-run] chèn/cập nhật khối claude-code-kit"; return 0; }
  local tmp="$CLAUDE_MD.tmp.$$"
  mkdir -p "$(dirname "$CLAUDE_MD")"
  if [ -f "$CLAUDE_MD" ]; then
    if grep -qF "## Brainstorm hai bản với agy" "$CLAUDE_MD" && ! grep -qF "$MARK_BEGIN" "$CLAUDE_MD"; then
      warn "CLAUDE.md đã có quy ước dual-brainstorm/fe-via-agy viết tay (ngoài khối marker): bỏ qua để tránh trùng. Xoá phần đó rồi chạy lại nếu muốn kit quản lý."
      return 0
    fi
    strip_block "$CLAUDE_MD" > "$tmp"
  else
    : > "$tmp"
  fi
  { [ -s "$tmp" ] && echo; echo "$MARK_BEGIN"; cat "$KIT_DIR/claude-md/rules.md"; echo "$MARK_END"; } >> "$tmp"
  if [ -f "$CLAUDE_MD" ] && cmp -s "$tmp" "$CLAUDE_MD"; then rm -f "$tmp"; info "không đổi"; return 0; fi
  [ -f "$CLAUDE_MD" ] && { mkdir -p "$BACKUP_DIR"; cp "$CLAUDE_MD" "$BACKUP_DIR/CLAUDE.md"; }
  mv "$tmp" "$CLAUDE_MD"; info "đã cập nhật"
}

# ---------- Uninstall ----------
do_uninstall() {
  echo "▸ Gỡ claude-code-kit khỏi $TARGET"
  local s dest
  for s in $SKILLS; do
    dest="$TARGET/skills/$s"
    if [ -L "$dest" ]; then run rm -f "$dest"; info "xoá link $dest"
    elif [ -e "$dest" ]; then backup_existing "$dest" "$KIT_DIR/skills/$s"
    fi
  done
  dest="$TARGET/hooks/$HOOK_NAME"
  if [ -L "$dest" ]; then run rm -f "$dest"; info "xoá link $dest"
  elif [ -e "$dest" ]; then backup_existing "$dest" "$KIT_DIR/hooks/$HOOK_NAME"; fi
  [ -f "$SETTINGS" ] && update_settings ""
  if [ -f "$CLAUDE_MD" ] && grep -qF "$MARK_BEGIN" "$CLAUDE_MD"; then
    if [ "$DRY_RUN" = 1 ]; then info "[dry-run] gỡ khối khỏi $CLAUDE_MD"; else
      mkdir -p "$BACKUP_DIR"; cp "$CLAUDE_MD" "$BACKUP_DIR/CLAUDE.md"
      strip_block "$BACKUP_DIR/CLAUDE.md" > "$CLAUDE_MD"; info "gỡ khối khỏi $CLAUDE_MD"
    fi
  fi
  info "(gitignore giữ nguyên)"
}

# ---------- Main ----------
echo "claude-code-kit: scope=$SCOPE mode=$MODE target=$TARGET skills=[$SKILLS]"
if [ "$UNINSTALL" = 1 ]; then
  do_uninstall
else
  check_deps
  install_skills
  [ "$WITH_HOOK" = 1 ] && install_hook
  case " $SKILLS " in *" fe-via-agy "*) install_gitignore ;; esac
  [ "$WITH_CLAUDE_MD" = 1 ] && install_claude_md
fi
echo "✓ Xong. Mở lại phiên Claude Code (hoặc /hooks) để nạp skill/hook mới."
