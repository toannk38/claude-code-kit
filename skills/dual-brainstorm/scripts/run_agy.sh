#!/usr/bin/env bash
# Gọi agy (Antigravity CLI) headless cho skill dual-brainstorm.
# Cách dùng: run_agy.sh <prompt_file> <out_prefix>
# Biến môi trường tuỳ chọn: AGY_MODEL (slug cố định), AGY_TIMEOUT (giây, mặc định 600)
# Exit: 0 OK | 1 sai tham số | 2 chưa cài agy | 3 không có model Carbon/Neon/Argon/Hydrogen high | 4 gọi agy thất bại / output rỗng
#       5 agy bị chặn lệnh shell (in AGY_DENIED + AGY_ALLOW_CMD: gửi lệnh đó cho user, không tự chạy)
# Cách A (stream-json) thành công khi result.response không rỗng; câu trả lời được ghi thêm ra <out_prefix>.md.
set -u
# Tương thích macOS (BSD): dùng gtimeout/shasum khi thiếu timeout/sha1sum (brew install coreutils).
if ! command -v timeout >/dev/null 2>&1 && command -v gtimeout >/dev/null 2>&1; then timeout() { gtimeout "$@"; }; fi

PROMPT_FILE="${1:-}"
OUT_PREFIX="${2:-}"
TIMEOUT="${AGY_TIMEOUT:-600}"

# Langfuse (tuỳ chọn): gửi 1 trace cho lần gọi agy khi TRACE_TO_LANGFUSE=true (xem install.sh --langfuse).
# Lỗi/thiếu uv chỉ bỏ qua, không ảnh hưởng kết quả của script.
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
  echo "FAIL usage: run_agy.sh <prompt_file> <out_prefix> (prompt file phải tồn tại và không rỗng)"
  exit 1
fi

if ! command -v agy >/dev/null 2>&1; then
  echo "FAIL AGY_UNAVAILABLE: không tìm thấy lệnh agy trong PATH"
  exit 2
fi

ERR_FILE="$OUT_PREFIX.err"
: > "$ERR_FILE"

# Chọn model: AGY_MODEL có sẵn > Carbon high > Neon high > Argon high > Hydrogen high
# Chỉ nhận slug kết thúc đúng "-<họ>-high" (vd gemini-4-carbon-high): loại xhigh/medium/low
# và loại bản Orchestrator (vd gemini-pro-orchestrator-argon). Họ nào không có bản high thì bỏ qua.
MODEL_FAMILIES="carbon neon argon hydrogen"
if [ -z "${AGY_MODEL:-}" ]; then
  SLUGS="$(timeout 60 agy models 2>>"$ERR_FILE" | awk '{print $1}' || true)"
  for fam in $MODEL_FAMILIES; do
    AGY_MODEL="$(printf '%s\n' "$SLUGS" | grep -E "^[a-z0-9._-]*-${fam}-high\$" | grep -v orchestrator | head -n1)"
    [ -n "$AGY_MODEL" ] && break
  done
fi
if [ -z "${AGY_MODEL:-}" ]; then
  echo "FAIL NO_MODEL: không tìm thấy slug Carbon/Neon/Argon/Hydrogen high trong 'agy models'"
  exit 3
fi
export AGY_MODEL PROMPT_FILE
START=$(date +%s)

# Cách A: stream-json, prompt qua stdin
timeout "$TIMEOUT" agy --model "$AGY_MODEL" --output-format stream-json \
  < "$PROMPT_FILE" > "$OUT_PREFIX.jsonl" 2>>"$ERR_FILE"
HINT="$(dirname "$0")/agy-allow-hint.sh"
if [ -s "$OUT_PREFIX.jsonl" ]; then
  jq -r 'select(.event=="result") | .result.response // empty' "$OUT_PREFIX.jsonl" 2>/dev/null > "$OUT_PREFIX.md"
  if grep -q '[^[:space:]]' "$OUT_PREFIX.md"; then
    echo "OK MODEL=$AGY_MODEL METHOD=stream-json OUT=$OUT_PREFIX.jsonl TEXT=$OUT_PREFIX.md"
    bash "$HINT" "$OUT_PREFIX.jsonl" 2>/dev/null | sed 's/^/WARN /'   # trả lời được nhưng có lệnh bị chặn
    lf_done OK "$OUT_PREFIX.md"
    exit 0
  fi
  # Trả lời rỗng: thường do một lệnh shell bị chặn (headless không hỏi quyền được).
  if bash "$HINT" "$OUT_PREFIX.jsonl"; then
    echo "FAIL AGY_DENIED: agy dừng vì bị chặn lệnh shell (model=$AGY_MODEL). Gửi user dòng lệnh AGY_ALLOW_CMD ở trên để thêm quyền, rồi chạy lại."
    lf_done FAIL "$OUT_PREFIX.jsonl" AGY_DENIED
    exit 5
  fi
fi

# Cách B: giả lập TTY (util-linux script), tránh bug agy -p im lặng khi không có TTY
# (macOS: `script` của BSD khác cú pháp nên bỏ qua cách B)
if script -V >/dev/null 2>&1; then
timeout "$TIMEOUT" script -qec 'agy --model "$AGY_MODEL" -p "$(cat "$PROMPT_FILE")"' /dev/null \
  2>>"$ERR_FILE" | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\x1b\][^\x07]*\x07//g; s/\r//g' > "$OUT_PREFIX.txt"
if [ -s "$OUT_PREFIX.txt" ] && grep -q '[^[:space:]]' "$OUT_PREFIX.txt"; then
  echo "OK MODEL=$AGY_MODEL METHOD=tty OUT=$OUT_PREFIX.txt"
  lf_done OK "$OUT_PREFIX.txt"
  exit 0
fi
fi

echo "FAIL CALL_FAILED: agy không trả output (model=$AGY_MODEL). Xem $ERR_FILE"
lf_done FAIL "$ERR_FILE" CALL_FAILED
exit 4
