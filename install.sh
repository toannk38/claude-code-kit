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
WITH_LANGFUSE=0
LF_PROJECT=ask          # project: ask | override | inherit | off
LF_HOST=""
LF_PK=""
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
  --langfuse             cấu hình Langfuse (trace Claude Code + agy). User: lưu key mặc định
                         + hook Stop. Project: hỏi có ghi đè cặp key cho dự án không
                         (ghi vào <dir>/.claude/settings.local.json, không commit)
  --langfuse-host URL    host Langfuse (tự host: https://langfuse.example.com)
  --langfuse-public-key  pk-lf-… (secret: nhập ẩn, hoặc biến môi trường LANGFUSE_SECRET_KEY)
  --langfuse-inherit     project: dùng key mặc định level user (bỏ key riêng nếu có)
  --langfuse-off         project: tắt Langfuse cho dự án này
  --uninstall            gỡ những gì kit đã cài (skill được chuyển vào thư mục backup)
  --dry-run              chỉ in các việc sẽ làm
  -h, --help

Ví dụ:
  ./install.sh                                   # user level, symlink
  ./install.sh --claude-md                       # kèm quy ước vào ~/.claude/CLAUDE.md
  ./install.sh --scope project --project ~/code/app --claude-md
  ./install.sh --skills fe-via-agy --no-hook
  ./install.sh --langfuse --langfuse-host https://langfuse.example.com
  ./install.sh --scope project --project ~/code/app --langfuse     # hỏi key riêng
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
    --langfuse) WITH_LANGFUSE=1; shift ;;
    --langfuse-host) WITH_LANGFUSE=1; LF_HOST="${2:?}"; shift 2 ;;
    --langfuse-public-key) WITH_LANGFUSE=1; LF_PK="${2:?}"; shift 2 ;;
    --langfuse-inherit) WITH_LANGFUSE=1; LF_PROJECT=inherit; shift ;;
    --langfuse-off) WITH_LANGFUSE=1; LF_PROJECT=off; shift ;;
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

# Trong hooks.<event>: bỏ mọi entry có command chứa $name (gỡ trùng/cũ); thêm entry mới nếu $cmd khác rỗng.
JQ_HOOK='
  (.hooks // {}) as $h
  | .hooks = $h
  | .hooks[$event] = (
      [ ($h[$event] // [])[]
        | .hooks = [ (.hooks // [])[] | select(((.command // "") | contains($name)) | not) ]
        | select((.hooks | length) > 0) ]
      + (if $cmd == "" then [] else
          [ (if $matcher == "" then {} else { matcher: $matcher } end)
            + { hooks: [ { type: "command", command: $cmd, timeout: ($timeout | tonumber) } ] } ] end))
  | if (.hooks[$event] | length) == 0 then del(.hooks[$event]) else . end
  | if (.hooks | length) == 0 then del(.hooks) else . end'

# settings_jq <file> <jq-filter> [jq args...]: áp filter, backup rồi ghi nếu có thay đổi.
settings_jq() {
  local file="$1" filter="$2" new base
  shift 2
  if [ -f "$file" ]; then
    new="$(jq "$@" "$filter" "$file")" || die "không phải JSON hợp lệ: $file"
    if [ "$new" = "$(jq . "$file")" ]; then info "$(basename "$file") không đổi"; return 0; fi
  else
    new="$(echo '{}' | jq "$@" "$filter")"
    if [ "$new" = "{}" ]; then return 0; fi
  fi
  if [ "$DRY_RUN" = 1 ]; then
    # không in giá trị secret
    info "[dry-run] sẽ ghi $file:"; printf '%s\n' "$new" | sed -E 's/("LANGFUSE_SECRET_KEY": ")[^"]*/\1***/; s/^/      /'; return 0
  fi
  if [ -f "$file" ]; then
    base="$(basename "$file")"
    mkdir -p "$BACKUP_DIR"
    if [ -e "$BACKUP_DIR/$base" ]; then
      info "(đã backup $base trong lần chạy này)"   # giữ bản gốc trước khi chạy, không ghi đè
    else
      cp -p "$file" "$BACKUP_DIR/$base"; info "backup: $BACKUP_DIR/$base"
    fi
  else
    mkdir -p "$(dirname "$file")"
  fi
  ( umask 077; printf '%s\n' "$new" > "$file.tmp.$$" ) && mv "$file.tmp.$$" "$file"
  info "đã cập nhật $file"
}

set_hook() { # file event matcher name cmd ("" = gỡ) [timeout]
  settings_jq "$1" "$JQ_HOOK" --arg event "$2" --arg matcher "$3" --arg name "$4" --arg cmd "$5" --arg timeout "${6:-10}"
}

install_hook() {
  echo "▸ Hook $HOOK_NAME"
  place "$KIT_DIR/hooks/$HOOK_NAME" "$TARGET/hooks/$HOOK_NAME"
  [ "$DRY_RUN" = 1 ] || chmod +x "$KIT_DIR/hooks/$HOOK_NAME" 2>/dev/null || true
  set_hook "$SETTINGS" PreToolUse "Edit|Write|MultiEdit" "$HOOK_NAME" "$(hook_command)"
}

# ---------- Langfuse ----------
LF_FILE="langfuse_otel.py"
LF_DEPS='--with "opentelemetry-sdk>=1.20,<2" --with "opentelemetry-exporter-otlp-proto-http>=1.20,<2"'
LF_KEYS='["TRACE_TO_LANGFUSE","LANGFUSE_BASE_URL","LANGFUSE_PUBLIC_KEY","LANGFUSE_SECRET_KEY"]'
JQ_ENV_SET='.env = ((.env // {}) + {TRACE_TO_LANGFUSE: "true", LANGFUSE_BASE_URL: $host, LANGFUSE_PUBLIC_KEY: $pk, LANGFUSE_SECRET_KEY: $sk})'
JQ_ENV_OFF='.env = (((.env // {}) | delpaths([["LANGFUSE_BASE_URL"],["LANGFUSE_PUBLIC_KEY"],["LANGFUSE_SECRET_KEY"]])) + {TRACE_TO_LANGFUSE: "false"})'
JQ_ENV_DEL='if .env then .env |= delpaths('"$LF_KEYS"' | map([.])) | (if (.env | length) == 0 then del(.env) else . end) else . end'

lf_command() {
  printf 'uv run --no-project --quiet %s python "%s" stop-hook' "$LF_DEPS" "$(native_path "$TARGET/hooks/$LF_FILE")"
}
env_get() { [ -f "$1" ] && jq -r --arg k "$2" '.env[$k] // empty' "$1" 2>/dev/null || true; }

# Hỏi host/public/secret; giá trị cũ (từ $1) làm mặc định. Kết quả vào LF_HOST LF_PK LF_SK.
lf_prompt_keys() {
  local from="$1" cur_host cur_pk cur_sk ans
  cur_host="$(env_get "$from" LANGFUSE_BASE_URL)"; cur_pk="$(env_get "$from" LANGFUSE_PUBLIC_KEY)"; cur_sk="$(env_get "$from" LANGFUSE_SECRET_KEY)"
  LF_HOST="${LF_HOST:-$cur_host}"; LF_PK="${LF_PK:-$cur_pk}"; LF_SK="${LANGFUSE_SECRET_KEY:-}"
  if [ -t 0 ]; then
    printf '  Langfuse host (vd https://langfuse.example.com)%s: ' "${LF_HOST:+ [$LF_HOST]}"; read -r ans; LF_HOST="${ans:-$LF_HOST}"
    printf '  Public key (pk-lf-…)%s: ' "${LF_PK:+ [$LF_PK]}"; read -r ans; LF_PK="${ans:-$LF_PK}"
    if [ -z "$LF_SK" ]; then
      printf '  Secret key (sk-lf-…, ẩn)%s: ' "${cur_sk:+ [Enter = giữ key cũ …${cur_sk: -4}]}"; read -rs ans; echo
      LF_SK="${ans:-$cur_sk}"
    fi
  else
    LF_SK="${LF_SK:-$cur_sk}"
  fi
  LF_HOST="${LF_HOST%/}"
  [ -n "$LF_HOST" ] && [ -n "$LF_PK" ] && [ -n "$LF_SK" ] || die "thiếu host / public key / secret key Langfuse (không có TTY: dùng --langfuse-host, --langfuse-public-key và biến môi trường LANGFUSE_SECRET_KEY)"
  case "$LF_HOST" in http://*|https://*) ;; *) die "host phải bắt đầu bằng http:// hoặc https://: $LF_HOST" ;; esac
}

lf_check() {
  [ "$DRY_RUN" = 1 ] && return 0
  local out
  out="$(LANGFUSE_BASE_URL="$LF_HOST" LANGFUSE_PUBLIC_KEY="$LF_PK" LANGFUSE_SECRET_KEY="$LF_SK" \
    uv run --no-project --quiet python "$KIT_DIR/hooks/$LF_FILE" check 2>&1)" || true
  case "$out" in LANGFUSE_CHECK_OK*) info "✓ ${out#LANGFUSE_CHECK_OK }" ;; *) warn "${out:-không kiểm tra được kết nối} (key vẫn được lưu)" ;; esac
}

install_langfuse() {
  echo "▸ Langfuse"
  command -v uv >/dev/null 2>&1 || die "Langfuse cần uv (https://docs.astral.sh/uv/): curl -LsSf https://astral.sh/uv/install.sh | sh  |  Windows: winget install astral-sh.uv"
  local user_settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" local_settings
  if [ "$SCOPE" = user ]; then
    lf_prompt_keys "$SETTINGS"
    place "$KIT_DIR/hooks/$LF_FILE" "$TARGET/hooks/$LF_FILE"
    set_hook "$SETTINGS" Stop "" "$LF_FILE" "$(lf_command)" 30
    settings_jq "$SETTINGS" "$JQ_ENV_SET" --arg host "$LF_HOST" --arg pk "$LF_PK" --arg sk "$LF_SK"
    [ "$DRY_RUN" = 1 ] || chmod 600 "$SETTINGS"
    lf_check
    return 0
  fi
  # project: key riêng (ghi đè mặc định level user) nằm trong settings.local.json — không commit
  local_settings="$TARGET/settings.local.json"
  if [ "$LF_PROJECT" = off ]; then
    settings_jq "$local_settings" "$JQ_ENV_OFF"
    info "đã tắt Langfuse cho $PROJECT_DIR"
  else
    if [ "$LF_PROJECT" = ask ]; then
      if [ -t 0 ] && [ -z "$LF_PK" ]; then
        printf '  Dùng cặp key riêng cho dự án này (ghi đè key mặc định level user)? [y/N]: '; read -r ans
        case "$ans" in y|Y|yes) LF_PROJECT=override ;; *) LF_PROJECT=inherit ;; esac
      elif [ -n "$LF_PK" ]; then LF_PROJECT=override
      else LF_PROJECT=inherit; fi
    fi
    if [ "$LF_PROJECT" = override ]; then
      [ -n "$LF_HOST" ] || LF_HOST="$(env_get "$local_settings" LANGFUSE_BASE_URL)"
      [ -n "$LF_HOST" ] || LF_HOST="$(env_get "$user_settings" LANGFUSE_BASE_URL)"
      lf_prompt_keys "$local_settings"
      settings_jq "$local_settings" "$JQ_ENV_SET" --arg host "$LF_HOST" --arg pk "$LF_PK" --arg sk "$LF_SK"
      lf_check
    else
      settings_jq "$local_settings" "$JQ_ENV_DEL"
      info "dự án dùng key mặc định level user"
    fi
  fi
  ensure_gitignore "$PROJECT_DIR/.gitignore" ".claude/settings.local.json"
  if ! { [ -f "$user_settings" ] && grep -q "$LF_FILE" "$user_settings"; }; then
    warn "chưa có hook Langfuse level user: chạy './install.sh --langfuse' (scope user) để Claude Code gửi trace."
  fi
}

uninstall_langfuse() {
  local dest="$TARGET/hooks/$LF_FILE"
  if [ -L "$dest" ]; then run rm -f "$dest"; elif [ -e "$dest" ]; then backup_existing "$dest" "$KIT_DIR/hooks/$LF_FILE"; fi
  [ -f "$SETTINGS" ] && set_hook "$SETTINGS" Stop "" "$LF_FILE" ""
  [ -f "$SETTINGS" ] && settings_jq "$SETTINGS" "$JQ_ENV_DEL"
  [ "$SCOPE" = project ] && [ -f "$TARGET/settings.local.json" ] && settings_jq "$TARGET/settings.local.json" "$JQ_ENV_DEL"
  return 0
}

# ---------- gitignore ----------
ensure_gitignore() { # file line
  local f="$1" line="$2"
  [ -f "$f" ] && grep -qxF "$line" "$f" && return 0
  if [ "$DRY_RUN" = 1 ]; then info "[dry-run] $f: thêm $line"; return 0; fi
  mkdir -p "$(dirname "$f")"; touch "$f"
  [ -s "$f" ] && [ "$(tail -c1 "$f" | od -An -c | tr -d ' ')" != '\n' ] && echo >> "$f"
  echo "$line" >> "$f"; info "$f: thêm $line"
}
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
  [ -f "$SETTINGS" ] && set_hook "$SETTINGS" PreToolUse "Edit|Write|MultiEdit" "$HOOK_NAME" ""
  uninstall_langfuse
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
  [ "$WITH_LANGFUSE" = 1 ] && install_langfuse
fi
echo "✓ Xong. Mở lại phiên Claude Code (hoặc /hooks) để nạp skill/hook mới."
