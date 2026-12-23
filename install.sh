#!/usr/bin/env bash
# claude-code-kit installer — macOS, Linux, Windows (Git Bash).
# Installs the skills + hook at user level (~/.claude) or project level (<project>/.claude).
# Safe to re-run any number of times (idempotent). Kept compatible with bash 3.2 (macOS /bin/bash).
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
Usage: ./install.sh [options]

  --scope user|project   user: ~/.claude (default) | project: <dir>/.claude
  --project DIR          project directory for --scope project (default: current directory)
  --mode link|copy       link: symlink to this repo (git pull updates it immediately)
                         copy: copy the files (re-run install.sh to update)
                         default: link for user, copy for project; Windows always copies
  --skills a,b           install only these skills (default: everything in skills/)
  --no-hook              do not install the require-agy.sh hook
  --claude-md            insert/update the rules block (claude-md/rules.md) in CLAUDE.md
  --langfuse             configure Langfuse (traces Claude Code + agy). User: stores the default keys
                         + a Stop hook. Project: asks whether to override the key pair for the project
                         (written to <dir>/.claude/settings.local.json, not committed)
  --langfuse-host URL    Langfuse host (self-hosted: https://langfuse.example.com)
  --langfuse-public-key  pk-lf-… (secret: hidden prompt, or the LANGFUSE_SECRET_KEY environment variable)
  --langfuse-inherit     project: use the user-level default keys (removes project keys if any)
  --langfuse-off         project: turn Langfuse off for this project
  --uninstall            remove what the kit installed (skills are moved to the backup directory)
  --dry-run              only print what would be done
  -h, --help

Examples:
  ./install.sh                                   # user level, symlink
  ./install.sh --claude-md                       # also add the rules to ~/.claude/CLAUDE.md
  ./install.sh --scope project --project ~/code/app --claude-md
  ./install.sh --skills fe-via-agy --no-hook
  ./install.sh --langfuse --langfuse-host https://langfuse.example.com
  ./install.sh --scope project --project ~/code/app --langfuse     # asks about project keys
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
    *) echo "Invalid option: $1" >&2; usage >&2; exit 1 ;;
  esac
done

info() { printf '  %s\n' "$*"; }
warn() { printf '  ⚠ %s\n' "$*" >&2; }
die()  { printf '✗ %s\n' "$*" >&2; exit 1; }
run()  { if [ "$DRY_RUN" = 1 ]; then printf '  [dry-run] %s\n' "$*"; else "$@"; fi; }

# ---------- Platform ----------
OS="$(uname -s)"
IS_WIN=0
case "$OS" in MINGW*|MSYS*|CYGWIN*) IS_WIN=1 ;; esac

case "$SCOPE" in user|project) ;; *) die "--scope must be user or project" ;; esac
if [ -z "$MODE" ]; then
  if [ "$SCOPE" = user ]; then MODE=link; else MODE=copy; fi
fi
case "$MODE" in link|copy) ;; *) die "--mode must be link or copy" ;; esac
if [ "$IS_WIN" = 1 ] && [ "$MODE" = link ]; then
  info "Windows: symlinks need Developer Mode/admin rights, so using --mode copy."
  MODE=copy
fi

if [ "$SCOPE" = user ]; then
  TARGET="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
  SETTINGS="$TARGET/settings.json"
  CLAUDE_MD="$TARGET/CLAUDE.md"
else
  [ -d "$PROJECT_DIR" ] || die "Project directory not found: $PROJECT_DIR"
  PROJECT_DIR="$(cd "$PROJECT_DIR" && pwd)"
  TARGET="$PROJECT_DIR/.claude"
  SETTINGS="$TARGET/settings.json"
  CLAUDE_MD="$PROJECT_DIR/CLAUDE.md"
  [ "$MODE" = link ] && warn "symlinks in the project point outside the project repo: they will not work for anyone else who clones it. Use --mode copy if you commit .claude/."
fi
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$TARGET/backups/claude-code-kit/$TS"   # outside skills/ so Claude does not load the backup

if [ -z "$SKILLS" ]; then
  SKILLS="$(cd "$KIT_DIR/skills" && for d in */; do [ -f "$d/SKILL.md" ] && printf '%s ' "${d%/}"; done)"
else
  SKILLS="$(printf '%s' "$SKILLS" | tr ',' ' ')"
fi
for s in $SKILLS; do [ -f "$KIT_DIR/skills/$s/SKILL.md" ] || die "No skill '$s' in $KIT_DIR/skills"; done

# Path written to settings.json: on Windows use the C:/... form so both cmd and Git Bash understand it.
native_path() { if [ "$IS_WIN" = 1 ] && command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

# ---------- Dependency check ----------
check_deps() {
  echo "▸ Checking dependencies ($OS)"
  local missing=0
  command -v git >/dev/null 2>&1 || { warn "git is missing"; missing=1; }
  if ! command -v jq >/dev/null 2>&1; then
    warn "jq is missing (required by the hook, the skills, and the installer to edit settings.json)"
    case "$OS" in
      Darwin) info "→ brew install jq" ;;
      Linux)  info "→ sudo apt install jq   (or dnf/pacman)" ;;
      *)      info "→ winget install jqlang.jq" ;;
    esac
    missing=1
  fi
  local bv
  bv="$(bash -c 'echo ${BASH_VERSINFO[0]}' 2>/dev/null || echo 0)"
  if [ "$bv" -lt 4 ]; then
    warn "bash in PATH is version $bv.x; the skill scripts need bash ≥ 4 (mapfile)."
    [ "$OS" = Darwin ] && info "→ brew install bash  (then make sure $(brew --prefix 2>/dev/null || echo /opt/homebrew)/bin comes before /bin in PATH)"
  fi
  if ! command -v timeout >/dev/null 2>&1 && ! command -v gtimeout >/dev/null 2>&1; then
    warn "timeout is missing"; [ "$OS" = Darwin ] && info "→ brew install coreutils"
  fi
  command -v agy >/dev/null 2>&1 || warn "agy (Antigravity CLI) is not in PATH: the skills are still installed, but will run in Claude-only mode / AGY_ALL_FAILED."
  [ "$missing" = 0 ] || die "Install the missing dependencies and run again."
}

# ---------- Skill & hook file ----------
# Move whatever is at $1 into the backup (unless it is already a symlink to exactly $2).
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
    info "unchanged: $dest"; return 0
  fi
  backup_existing "$dest" "$src"
  run mkdir -p "$(dirname "$dest")"
  if [ "$MODE" = link ]; then
    if [ -L "$dest" ]; then info "already linked: $dest"; return 0; fi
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

# In hooks.<event>: drop every entry whose command contains $name (removes duplicates/old ones); add a new entry if $cmd is not empty.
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

# settings_jq <file> <jq-filter> [jq args...]: apply the filter; back up and write only if something changed.
settings_jq() {
  local file="$1" filter="$2" new base
  shift 2
  if [ -f "$file" ]; then
    new="$(jq "$@" "$filter" "$file")" || die "not valid JSON: $file"
    if [ "$new" = "$(jq . "$file")" ]; then info "$(basename "$file") unchanged"; return 0; fi
  else
    new="$(echo '{}' | jq "$@" "$filter")"
    if [ "$new" = "{}" ]; then return 0; fi
  fi
  if [ "$DRY_RUN" = 1 ]; then
    # never print secret values
    info "[dry-run] would write $file:"; printf '%s\n' "$new" | sed -E 's/("LANGFUSE_SECRET_KEY": ")[^"]*/\1***/; s/^/      /'; return 0
  fi
  if [ -f "$file" ]; then
    base="$(basename "$file")"
    mkdir -p "$BACKUP_DIR"
    if [ -e "$BACKUP_DIR/$base" ]; then
      info "($base already backed up in this run)"   # keep the pre-run original, do not overwrite it
    else
      cp -p "$file" "$BACKUP_DIR/$base"; info "backup: $BACKUP_DIR/$base"
    fi
  else
    mkdir -p "$(dirname "$file")"
  fi
  ( umask 077; printf '%s\n' "$new" > "$file.tmp.$$" ) && mv "$file.tmp.$$" "$file"
  info "updated $file"
}

set_hook() { # file event matcher name cmd ("" = remove) [timeout]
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

# Ask for host/public/secret, with the old values (from $1) as defaults. Results go to LF_HOST LF_PK LF_SK.
lf_prompt_keys() {
  local from="$1" cur_host cur_pk cur_sk ans
  cur_host="$(env_get "$from" LANGFUSE_BASE_URL)"; cur_pk="$(env_get "$from" LANGFUSE_PUBLIC_KEY)"; cur_sk="$(env_get "$from" LANGFUSE_SECRET_KEY)"
  LF_HOST="${LF_HOST:-$cur_host}"; LF_PK="${LF_PK:-$cur_pk}"; LF_SK="${LANGFUSE_SECRET_KEY:-}"
  if [ -t 0 ]; then
    printf '  Langfuse host (e.g. https://langfuse.example.com)%s: ' "${LF_HOST:+ [$LF_HOST]}"; read -r ans; LF_HOST="${ans:-$LF_HOST}"
    printf '  Public key (pk-lf-…)%s: ' "${LF_PK:+ [$LF_PK]}"; read -r ans; LF_PK="${ans:-$LF_PK}"
    if [ -z "$LF_SK" ]; then
      printf '  Secret key (sk-lf-…, hidden)%s: ' "${cur_sk:+ [Enter = keep the current key …${cur_sk: -4}]}"; read -rs ans; echo
      LF_SK="${ans:-$cur_sk}"
    fi
  else
    LF_SK="${LF_SK:-$cur_sk}"
  fi
  LF_HOST="${LF_HOST%/}"
  [ -n "$LF_HOST" ] && [ -n "$LF_PK" ] && [ -n "$LF_SK" ] || die "missing Langfuse host / public key / secret key (no TTY: use --langfuse-host, --langfuse-public-key and the LANGFUSE_SECRET_KEY environment variable)"
  case "$LF_HOST" in http://*|https://*) ;; *) die "host must start with http:// or https://: $LF_HOST" ;; esac
}

lf_check() {
  [ "$DRY_RUN" = 1 ] && return 0
  local out
  out="$(LANGFUSE_BASE_URL="$LF_HOST" LANGFUSE_PUBLIC_KEY="$LF_PK" LANGFUSE_SECRET_KEY="$LF_SK" \
    uv run --no-project --quiet python "$KIT_DIR/hooks/$LF_FILE" check 2>&1)" || true
  case "$out" in LANGFUSE_CHECK_OK*) info "✓ ${out#LANGFUSE_CHECK_OK }" ;; *) warn "${out:-could not check the connection} (the keys were saved anyway)" ;; esac
}

install_langfuse() {
  echo "▸ Langfuse"
  command -v uv >/dev/null 2>&1 || die "Langfuse needs uv (https://docs.astral.sh/uv/): curl -LsSf https://astral.sh/uv/install.sh | sh  |  Windows: winget install astral-sh.uv"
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
  # project: its own keys (overriding the user-level defaults) live in settings.local.json — not committed
  local_settings="$TARGET/settings.local.json"
  if [ "$LF_PROJECT" = off ]; then
    settings_jq "$local_settings" "$JQ_ENV_OFF"
    info "Langfuse turned off for $PROJECT_DIR"
  else
    if [ "$LF_PROJECT" = ask ]; then
      if [ -t 0 ] && [ -z "$LF_PK" ]; then
        printf '  Use a separate key pair for this project (overrides the user-level default keys)? [y/N]: '; read -r ans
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
      info "the project uses the user-level default keys"
    fi
  fi
  ensure_gitignore "$PROJECT_DIR/.gitignore" ".claude/settings.local.json"
  if ! { [ -f "$user_settings" ] && grep -q "$LF_FILE" "$user_settings"; }; then
    warn "no user-level Langfuse hook yet: run './install.sh --langfuse' (user scope) so Claude Code sends traces."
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
  if [ "$DRY_RUN" = 1 ]; then info "[dry-run] $f: add $line"; return 0; fi
  mkdir -p "$(dirname "$f")"; touch "$f"
  [ -s "$f" ] && [ "$(tail -c1 "$f" | od -An -c | tr -d ' ')" != '\n' ] && echo >> "$f"
  echo "$line" >> "$f"; info "$f: added $line"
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
    if [ "$DRY_RUN" = 1 ]; then info "[dry-run] add: $line"; else
      # make sure the file ends with a newline before appending
      [ -s "$f" ] && [ "$(tail -c1 "$f" | od -An -c | tr -d ' ')" != '\n' ] && echo >> "$f"
      echo "$line" >> "$f"; info "added: $line"
    fi
  done
}

# ---------- CLAUDE.md ----------
strip_block() { # print file $1 without the block between the markers
  awk -v b="$MARK_BEGIN" -v e="$MARK_END" '$0==b{skip=1;next} $0==e{skip=0;next} !skip' "$1"
}
install_claude_md() {
  echo "▸ CLAUDE.md → $CLAUDE_MD"
  [ "$DRY_RUN" = 1 ] && { info "[dry-run] insert/update the claude-code-kit block"; return 0; }
  local tmp="$CLAUDE_MD.tmp.$$"
  mkdir -p "$(dirname "$CLAUDE_MD")"
  if [ -f "$CLAUDE_MD" ]; then
    if grep -qE "^## (Two-design brainstorming with agy|Brainstorm hai bản với agy)" "$CLAUDE_MD" && ! grep -qF "$MARK_BEGIN" "$CLAUDE_MD"; then   # second title: rules from before the kit was in English
      warn "CLAUDE.md already has hand-written dual-brainstorm/fe-via-agy rules (outside the marker block): skipped to avoid duplicates. Delete that part and run again if you want the kit to manage it."
      return 0
    fi
    strip_block "$CLAUDE_MD" > "$tmp"
  else
    : > "$tmp"
  fi
  { [ -s "$tmp" ] && echo; echo "$MARK_BEGIN"; cat "$KIT_DIR/claude-md/rules.md"; echo "$MARK_END"; } >> "$tmp"
  if [ -f "$CLAUDE_MD" ] && cmp -s "$tmp" "$CLAUDE_MD"; then rm -f "$tmp"; info "unchanged"; return 0; fi
  [ -f "$CLAUDE_MD" ] && { mkdir -p "$BACKUP_DIR"; cp "$CLAUDE_MD" "$BACKUP_DIR/CLAUDE.md"; }
  mv "$tmp" "$CLAUDE_MD"; info "updated"
}

# ---------- Uninstall ----------
do_uninstall() {
  echo "▸ Removing claude-code-kit from $TARGET"
  local s dest
  for s in $SKILLS; do
    dest="$TARGET/skills/$s"
    if [ -L "$dest" ]; then run rm -f "$dest"; info "removed link $dest"
    elif [ -e "$dest" ]; then backup_existing "$dest" "$KIT_DIR/skills/$s"
    fi
  done
  dest="$TARGET/hooks/$HOOK_NAME"
  if [ -L "$dest" ]; then run rm -f "$dest"; info "removed link $dest"
  elif [ -e "$dest" ]; then backup_existing "$dest" "$KIT_DIR/hooks/$HOOK_NAME"; fi
  [ -f "$SETTINGS" ] && set_hook "$SETTINGS" PreToolUse "Edit|Write|MultiEdit" "$HOOK_NAME" ""
  uninstall_langfuse
  if [ -f "$CLAUDE_MD" ] && grep -qF "$MARK_BEGIN" "$CLAUDE_MD"; then
    if [ "$DRY_RUN" = 1 ]; then info "[dry-run] remove the block from $CLAUDE_MD"; else
      mkdir -p "$BACKUP_DIR"; cp "$CLAUDE_MD" "$BACKUP_DIR/CLAUDE.md"
      strip_block "$BACKUP_DIR/CLAUDE.md" > "$CLAUDE_MD"; info "removed the block from $CLAUDE_MD"
    fi
  fi
  info "(gitignore left as is)"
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
echo "✓ Done. Restart your Claude Code session (or open /hooks) to load the new skills/hook."
