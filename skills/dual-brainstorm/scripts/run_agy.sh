#!/usr/bin/env bash
# Calls agy (Antigravity CLI) headless for the dual-brainstorm skill.
# Usage: run_agy.sh <prompt_file> <out_prefix>
# Optional environment variables: AGY_MODEL (fixed slug), AGY_TIMEOUT (seconds, default 600)
# Exit: 0 OK | 1 bad arguments | 2 agy not installed | 3 no Carbon/Neon/Argon/Hydrogen high model | 4 agy call failed / empty output
#       5 agy had a shell command blocked (prints AGY_DENIED + AGY_ALLOW_CMD: send that command to the user, do not run it yourself)
# Method A (stream-json) succeeds when result.response is not empty; the answer is also written to <out_prefix>.md.
set -u
# macOS (BSD) compatibility: use gtimeout/shasum when timeout/sha1sum are missing (brew install coreutils).
if ! command -v timeout >/dev/null 2>&1 && command -v gtimeout >/dev/null 2>&1; then timeout() { gtimeout "$@"; }; fi

PROMPT_FILE="${1:-}"
OUT_PREFIX="${2:-}"
TIMEOUT="${AGY_TIMEOUT:-600}"

# Langfuse (optional): send one trace per agy call when TRACE_TO_LANGFUSE=true (see install.sh --langfuse).
# Errors/missing uv are ignored and never affect this script's result.
lf_trace() {
  [ "${TRACE_TO_LANGFUSE:-}" = true ] || return 0
  command -v uv >/dev/null 2>&1 || return 0
  timeout 60 uv run --no-project --quiet --with "opentelemetry-sdk>=1.20,<2" \
    --with "opentelemetry-exporter-otlp-proto-http>=1.20,<2" \
    python "$(dirname "$0")/langfuse_otel.py" agy "$@" </dev/null >/dev/null 2>&1 || true
}
lf_done() { # status output-file [reason]
  lf_trace --skill dual-brainstorm --model "$AGY_MODEL" --status "$1" --output-file "$2" --reason "${3:-}" \
    --start "$START" --end "$(date +%s)" --prompt-file "$PROMPT_FILE" \
    --session "dual-brainstorm-$(basename "$(dirname "$OUT_PREFIX")")" --cwd "$PWD"
}

if [ -z "$PROMPT_FILE" ] || [ -z "$OUT_PREFIX" ] || [ ! -s "$PROMPT_FILE" ]; then
  echo "FAIL usage: run_agy.sh <prompt_file> <out_prefix> (the prompt file must exist and not be empty)"
  exit 1
fi

if ! command -v agy >/dev/null 2>&1; then
  echo "FAIL AGY_UNAVAILABLE: agy command not found in PATH"
  exit 2
fi

ERR_FILE="$OUT_PREFIX.err"
: > "$ERR_FILE"

# Model choice: preset AGY_MODEL > Carbon high > Neon high > Argon high > Hydrogen high
# Only accept slugs ending in exactly "-<family>-high" (e.g. gemini-4-carbon-high): excludes xhigh/medium/low
# and Orchestrator variants (e.g. gemini-pro-orchestrator-argon). Families without a high variant are skipped.
MODEL_FAMILIES="carbon neon argon hydrogen"
if [ -z "${AGY_MODEL:-}" ]; then
  SLUGS="$(timeout 60 agy models 2>>"$ERR_FILE" | awk '{print $1}' || true)"
  for fam in $MODEL_FAMILIES; do
    AGY_MODEL="$(printf '%s\n' "$SLUGS" | grep -E "^[a-z0-9._-]*-${fam}-high\$" | grep -v orchestrator | head -n1)"
    [ -n "$AGY_MODEL" ] && break
  done
fi
if [ -z "${AGY_MODEL:-}" ]; then
  echo "FAIL NO_MODEL: no Carbon/Neon/Argon/Hydrogen high slug found in 'agy models'"
  exit 3
fi
export AGY_MODEL PROMPT_FILE
START=$(date +%s)

# Method A: stream-json, prompt via stdin
timeout "$TIMEOUT" agy --model "$AGY_MODEL" --output-format stream-json \
  < "$PROMPT_FILE" > "$OUT_PREFIX.jsonl" 2>>"$ERR_FILE"
HINT="$(dirname "$0")/agy-allow-hint.sh"
if [ -s "$OUT_PREFIX.jsonl" ]; then
  jq -r 'select(.event=="result") | .result.response // empty' "$OUT_PREFIX.jsonl" 2>/dev/null > "$OUT_PREFIX.md"
  if grep -q '[^[:space:]]' "$OUT_PREFIX.md"; then
    echo "OK MODEL=$AGY_MODEL METHOD=stream-json OUT=$OUT_PREFIX.jsonl TEXT=$OUT_PREFIX.md"
    bash "$HINT" "$OUT_PREFIX.jsonl" 2>/dev/null | sed 's/^/WARN /'   # it answered, but some commands were blocked
    lf_done OK "$OUT_PREFIX.md"
    exit 0
  fi
  # Empty answer: usually because a shell command was blocked (headless mode cannot ask for permission).
  if bash "$HINT" "$OUT_PREFIX.jsonl"; then
    echo "FAIL AGY_DENIED: agy stopped because a shell command was blocked (model=$AGY_MODEL). Send the user the AGY_ALLOW_CMD line above to grant permission, then run again."
    lf_done FAIL "$OUT_PREFIX.jsonl" AGY_DENIED
    exit 5
  fi
fi

# Method B: emulate a TTY (util-linux script) to avoid the bug where agy -p is silent without a TTY
# (macOS: BSD `script` has a different syntax, so method B is skipped)
if script -V >/dev/null 2>&1; then
timeout "$TIMEOUT" script -qec 'agy --model "$AGY_MODEL" -p "$(cat "$PROMPT_FILE")"' /dev/null \
  2>>"$ERR_FILE" | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\x1b\][^\x07]*\x07//g; s/\r//g' > "$OUT_PREFIX.txt"
if [ -s "$OUT_PREFIX.txt" ] && grep -q '[^[:space:]]' "$OUT_PREFIX.txt"; then
  echo "OK MODEL=$AGY_MODEL METHOD=tty OUT=$OUT_PREFIX.txt"
  lf_done OK "$OUT_PREFIX.txt"
  exit 0
fi
fi

echo "FAIL CALL_FAILED: agy returned no output (model=$AGY_MODEL). See $ERR_FILE"
lf_done FAIL "$ERR_FILE" CALL_FAILED
exit 4
