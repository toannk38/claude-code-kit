#!/usr/bin/env bash
# fe-via-agy: let agy (Antigravity CLI) code the frontend task first; Claude reviews + fixes afterwards.
#
# Usage: agy-run.sh <prompt-file> [task-id] [level]
#   task-id defaults to the first 8 characters of the prompt-file's sha1.
#   level = standard (default) | advanced | complex | any other level declared in ../models.conf
#            agy-run.sh --check    print the configuration and check the slugs against `agy models`
#
# Model, effort and timeout for each level are in ../models.conf.
#
# Environment variables:
#   AGY_MODELS      list of full slugs, overrides the level's models (e.g. "gemini-4-neon-high")
#   AGY_TIMEOUT     seconds per model, overrides the level's timeout
#   AGY_CONF        another configuration file instead of ../models.conf
#   AGY_EXTRA_ARGS  extra flags for agy (default empty). Do not pass --settings here: the script already does.
#   AGY_SETTINGS    base settings (default ~/.gemini/antigravity-cli/settings.json)
#
# Results:
#   exit 0  AGY_OK model=<slug> level=<level> task=<id> log=<path>   (+ last 60 log lines)
#           (+ AGY_WARN / AGY_DENIED / AGY_ALLOW_CMD when a shell command was blocked: send the grant command to the user)
#   exit 3  AGY_ALL_FAILED level=<level> task=<id>                   (+ failure reason per model)
#   exit 1  bad arguments / configuration, or AGY_SPEC_ERROR (the spec has no "Files/folders allowed to edit/create" section) | exit 2 not a git repo
# Both exit 0 and 3 touch <workdir>/.claude/.agy-ran-<task-id> (the require-agy.sh hook reads this marker).
#
# Notes:
# - agy has no --cwd flag: the script cds into the workdir before calling agy (agy uses cwd as its workspace).
# - Does not use --dangerously-skip-permissions. Headless agy 1.5.x (permission_mode request-review) AUTOMATICALLY DENIES
#   every tool that does not match permissions.allow, including write_file, and one denial stops the whole run.
#   So for each run the script builds its own settings = base settings + write_file(<path>) for exactly the files in the
#   spec's "Files/folders allowed to edit/create" section (agy-write-rules.sh), passed via --settings (this session only,
#   the base settings are not overwritten). Note: --settings REPLACES the whole permissions key, so it must be merged from the base settings.
#   A write_file rule takes an exact absolute path or a directory prefix; it does NOT take globs (* **).
# - Verified: agy -p works without a TTY, no need to wrap it in `script`.
set -u
# macOS (BSD) compatibility: use gtimeout/shasum when timeout/sha1sum are missing (brew install coreutils).
if ! command -v timeout >/dev/null 2>&1 && command -v gtimeout >/dev/null 2>&1; then timeout() { gtimeout "$@"; }; fi
if ! command -v sha1sum >/dev/null 2>&1; then sha1sum() { shasum -a 1 "$@"; }; fi

# Langfuse (optional): send one trace per agy call when TRACE_TO_LANGFUSE=true (see install.sh --langfuse).
# Errors/missing uv are ignored and never affect this script's result.
lf_trace() {
  [ "${TRACE_TO_LANGFUSE:-}" = true ] || return 0
  command -v uv >/dev/null 2>&1 || return 0
  timeout 60 uv run --no-project --quiet --with "opentelemetry-sdk>=1.20,<2" \
    --with "opentelemetry-exporter-otlp-proto-http>=1.20,<2" \
    python "$(dirname "$0")/langfuse_otel.py" agy "$@" </dev/null >/dev/null 2>&1 || true
}

PROMPT_FILE="${1:-}"
TASK_ID="${2:-}"
LEVEL="${3:-standard}"
CONF="${AGY_CONF:-$(cd "$(dirname "$0")/.." && pwd)/models.conf}"

[ -r "$CONF" ] || { echo "AGY_CONFIG: cannot read $CONF"; exit 1; }
# Print "<level> <timeout> <slug>..." for each coding level (skipping the claude line): model:effort → model-effort, model:- → model.
conf_levels() {
  tr -d '\r' < "$CONF" | awk '{ sub(/#.*/, "") } NF && $1 != "claude" {
    line = $1 " " $2
    for (i = 3; i <= NF; i++) { m = $i; if (!sub(/:-$/, "", m)) sub(/:/, "-", m); line = line " " m }
    print line }'
}

if [ "$PROMPT_FILE" = "--check" ]; then
  AVAIL="$(timeout 60 agy models 2>/dev/null | awk '{print $1}')"
  [ -n "$AVAIL" ] || { echo "AGY_CONFIG: could not get the list from 'agy models'"; exit 1; }
  BAD=0
  while read -r L T SLUGS; do
    echo "$L (timeout ${T}s)"
    [[ "$T" =~ ^[0-9]+$ ]] || { echo "  ERROR timeout is not a number: $T"; BAD=1; }
    [ -n "$SLUGS" ] || { echo "  ERROR no model declared"; BAD=1; }
    for s in $SLUGS; do
      if grep -qxF -- "$s" <<< "$AVAIL"; then echo "  OK  $s"; else echo "  ERROR $s is not in 'agy models'"; BAD=1; fi
    done
  done < <(conf_levels)
  exit "$BAD"
fi

read -r _ CONF_TIMEOUT CONF_MODELS < <(conf_levels | awk -v l="$LEVEL" '$1 == l { print; exit }')
if [ -z "${CONF_MODELS:-}" ] || ! [[ "$CONF_TIMEOUT" =~ ^[0-9]+$ ]]; then
  echo "AGY_CONFIG: level '$LEVEL' is missing or malformed in $CONF (levels: $(conf_levels | awk '{print $1}' | xargs))"
  exit 1
fi
MODELS="${AGY_MODELS:-$CONF_MODELS}"
TIMEOUT="${AGY_TIMEOUT:-$CONF_TIMEOUT}"

if [ -z "$PROMPT_FILE" ] || [ ! -s "$PROMPT_FILE" ]; then
  echo "AGY_USAGE: agy-run.sh <prompt-file> [task-id] [level]  (prompt-file must exist and not be empty)"
  exit 1
fi
PROMPT_FILE="$(cd "$(dirname "$PROMPT_FILE")" && pwd)/$(basename "$PROMPT_FILE")"
[ -n "$TASK_ID" ] || TASK_ID="$(sha1sum < "$PROMPT_FILE" | cut -c1-8)"
TASK_ID="$(printf '%s' "$TASK_ID" | tr -c 'A-Za-z0-9._-' '_')"

if ! WORKDIR="$(git rev-parse --show-toplevel 2>/dev/null)"; then
  echo "AGY_ERROR task=$TASK_ID: the current directory is not inside a git repo/worktree ($PWD)"
  exit 2
fi

LOG_DIR="$WORKDIR/.claude/agy-logs"
MARKER="$WORKDIR/.claude/.agy-ran-$TASK_ID"
mkdir -p "$LOG_DIR"

# Write permissions from the spec + separate settings for this run.
if ! WRITE_RULES="$(bash "$(dirname "$0")/agy-write-rules.sh" "$PROMPT_FILE" "$WORKDIR")"; then
  echo "AGY_SPEC_ERROR task=$TASK_ID: the spec needs a '## Files/folders allowed to edit/create' section with one '- \`path\`' per line (relative to the repo)."
  exit 1
fi
BASE_SETTINGS="${AGY_SETTINGS:-$HOME/.gemini/antigravity-cli/settings.json}"
SESSION_SETTINGS="$LOG_DIR/$TASK_ID.settings.json"
RULES_JSON="$(printf '%s\n' "$WRITE_RULES" | jq -R . | jq -s .)"
if [ -f "$BASE_SETTINGS" ]; then
  jq --argjson r "$RULES_JSON" '.permissions.allow = (((.permissions.allow // []) + $r) | unique)' "$BASE_SETTINGS" > "$SESSION_SETTINGS"
else
  jq -n --argjson r "$RULES_JSON" '{permissions: {allow: $r}}' > "$SESSION_SETTINGS"
fi
ALLOWED_CMDS="$(jq -r '[.permissions.allow[]? | select(startswith("command(")) | sub("^command\\("; "") | sub("\\)$"; "")] | join(", ")' "$SESSION_SETTINGS")"

# Working tree fingerprint (tracked diff + untracked + untracked contents), ignoring this skill's own files.
EXCLUDES=(':!.claude/agy-logs' ':!.claude/agy-task-*' ':!.claude/.agy-ran-*')
snapshot() {
  (
    cd "$WORKDIR" || exit 0
    git status --porcelain=v1 -uall -- . "${EXCLUDES[@]}" 2>/dev/null
    git diff HEAD --binary -- . "${EXCLUDES[@]}" 2>/dev/null
    git ls-files -o --exclude-standard -z -- . "${EXCLUDES[@]}" 2>/dev/null | while IFS= read -r -d '' f; do sha1sum "$f"; done 2>/dev/null
  ) | sha1sum | cut -d' ' -f1
}

# Error signs in the log (case-insensitive). Matches error phrases, not single words,
# so an FE task about "quota"/"rate limit" (e.g. QuotaCard) is not mistaken for an error.
ERR_RE='quota[^.]{0,40}(exceeded|exhausted|reached)|exceeded[^.]{0,20}quota|rate[ _-]?limit(ed|[^.]{0,20}(exceeded|reached|hit))|too many requests|\b429\b[^.]{0,20}(too many|error|status|code)|(status|code|http)[ :=]*429\b|resource[ _]exhausted|authentication required|not authenticated|unauthenticated|please (log|sign) ?in|invalid model|model.{0,80}(unavailable|not found|not recognized|not available)'

PREAMBLE="[fe-via-agy] You are the frontend implementer, working in the repo: $WORKDIR
Hard rules:
- Do NOT run git commit / push / stash / reset / checkout / clean.
- Do NOT edit test files (*.test.*, *.spec.*, __tests__/, tests/, e2e/) — the tests are the acceptance criteria.
- Do NOT edit the backend/API, do NOT add dependencies unless the spec allows it, and only edit within the files the spec allows.
- If the working tree already has unfinished changes from a previous run, read them and continue/fix them; do not start over.
- Non-interactive mode: any action outside the permissions below is denied and THE RUN STOPS IMMEDIATELY, so do not try.
  + You may write/edit these paths (writes anywhere else are blocked). A path ending in / is a directory: you may create and split files and subdirectories inside it:
$(printf '%s\n' "$WRITE_RULES" | sed 's/^write_file(\(.*\))$/      \1/')
  + Shell commands: only commands starting with: $ALLOWED_CMDS.
    Run them from the repo root (cwd is already the repo), do NOT use 'cd ... &&', do not chain commands with && ; | and do not redirect.
- Do NOT guess the names of components, props, hooks, APIs, command flags or library versions: only use what is in the spec or what you have read in the repo.
- If the spec is incomplete or contradictory, still do the parts that are clear and list the rest at the end of your answer, under the heading MISSING INFORMATION, one item per line.
- When done: briefly list the files you changed and anything left unfinished.

--- TASK SPEC ---
"
export AGY_PROMPT="$PREAMBLE$(cat "$PROMPT_FILE")"

REASONS=()
for MODEL in $MODELS; do
  TS="$(date +%Y%m%d-%H%M%S)"
  SAFE_MODEL="$(printf '%s' "$MODEL" | tr -c 'A-Za-z0-9._-' '_')"
  LOG="$LOG_DIR/$TS-$TASK_ID-$SAFE_MODEL.log"
  BEFORE="$(snapshot)"
  START=$(date +%s)
  {
    echo "### fe-via-agy model=$MODEL level=$LEVEL task=$TASK_ID workdir=$WORKDIR timeout=${TIMEOUT}s start=$(date '+%Y-%m-%dT%H:%M:%S%z')"
    echo "### prompt-file=$PROMPT_FILE settings=$SESSION_SETTINGS"
    printf '%s\n' "$WRITE_RULES" | sed 's/^/### allow /'
    echo "### ---- agy output ----"
  } > "$LOG"

  # stream-json: the log shows every tool call (and which shell commands were blocked); the answer comes last.
  JSONL="${LOG%.log}.jsonl"
  # shellcheck disable=SC2086
  ( cd "$WORKDIR" && timeout -k 30 "$TIMEOUT" agy -p "$AGY_PROMPT" --model "$MODEL" --output-format stream-json --settings "$SESSION_SETTINGS" ${AGY_EXTRA_ARGS:-} ) \
    < /dev/null > "$JSONL" 2>> "$LOG"
  RC=$?
  jq -r '
    if .event=="step_update" and .step_update.step_type=="tool" and .step_update.state!="ACTIVE" then
      "[\(.step_update.tool_name) \(.step_update.state)] \((.step_update.tool_info.parameters // {}) | (.CommandLine // .TargetFile // .Path // .AbsolutePath // (tostring | .[0:160])))"
    elif .event=="result" then
      "### agy status=\(.result.status // "?")\(if (.result.denied_actions // []) | length > 0 then " denied=\((.result.denied_actions | length))" else "" end)\n\(.result.response // "")"
    else empty end' "$JSONL" >> "$LOG" 2>/dev/null
  HINT_OUT="$(bash "$(dirname "$0")/agy-allow-hint.sh" "$JSONL" 2>/dev/null)"
  DUR=$(( $(date +%s) - START ))
  AFTER="$(snapshot)"
  OUT_BYTES=$(sed '1,3d' "$LOG" | tr -d '[:space:]' | wc -c)

  REASON=""
  if [ "$RC" -eq 124 ] || [ "$RC" -eq 137 ]; then
    REASON="timeout after ${TIMEOUT}s"
  elif [ "$RC" -ne 0 ]; then
    REASON="exit code $RC"
  elif [ "$OUT_BYTES" -eq 0 ]; then
    REASON="empty output"
  elif MATCH="$(sed '1,3d' "$LOG" | grep -ioE "$ERR_RE" | head -n1)" && [ -n "$MATCH" ]; then
    REASON="log reports an error: '$MATCH'"
  elif [ "$BEFORE" = "$AFTER" ]; then
    REASON="no changes in the working tree"
  fi

  {
    echo "### ---- end ----"
    echo "### exit=$RC duration=${DUR}s changed=$([ "$BEFORE" = "$AFTER" ] && echo no || echo yes) result=${REASON:-OK}"
  } >> "$LOG"
  lf_trace --skill fe-via-agy --model "$MODEL" --status "$([ -z "$REASON" ] && echo OK || echo FAIL)" \
    --reason "$REASON" --start "$START" --end "$(date +%s)" --prompt-file "$PROMPT_FILE" --output-file "$LOG" \
    --session "fe-via-agy-$TASK_ID" --cwd "$WORKDIR" --meta "task=$TASK_ID" "level=$LEVEL" "log=$LOG" "exit=$RC"

  if [ -z "$REASON" ]; then
    touch "$MARKER"
    echo "AGY_OK model=$MODEL level=$LEVEL task=$TASK_ID log=$LOG"
    if [ -n "$HINT_OUT" ] || grep -qiE 'auto-denied|permission that headless mode cannot prompt' "$LOG"; then
      echo "AGY_WARN: agy was denied at least one shell command (not in permissions.allow) — check carefully for unfinished parts."
      [ -n "$HINT_OUT" ] && printf '%s\n' "$HINT_OUT"
    fi
    echo "----- last 60 log lines -----"
    tail -n 60 "$LOG"
    exit 0
  fi
  REASONS+=("$MODEL: $REASON (log=$LOG)")
  [ -n "$HINT_OUT" ] && LAST_HINT="$HINT_OUT"
done

touch "$MARKER"
echo "AGY_ALL_FAILED level=$LEVEL task=$TASK_ID"
for r in "${REASONS[@]}"; do echo "  - $r"; done
[ -n "${LAST_HINT:-}" ] && printf '%s\n' "$LAST_HINT"
exit 3
