#!/usr/bin/env bash
# fe-via-agy: cho agy (Antigravity CLI) code task frontend trước, Claude review + fix sau.
#
# Cách dùng: agy-run.sh <prompt-file> [task-id] [mức]
#   task-id mặc định = 8 ký tự đầu sha1 của prompt-file.
#   mức = standard (mặc định) | advanced | complex | mức khác khai báo trong ../models.conf
#            agy-run.sh --check    in cấu hình và đối chiếu slug với `agy models`
#
# Model, effort, timeout của từng mức nằm trong ../models.conf.
#
# Biến môi trường:
#   AGY_MODELS      danh sách slug đầy đủ, ghi đè model của mức (vd "gemini-4-neon-high")
#   AGY_TIMEOUT     giây cho mỗi model, ghi đè timeout của mức
#   AGY_CONF        file cấu hình khác thay cho ../models.conf
#   AGY_EXTRA_ARGS  flag thêm cho agy (mặc định rỗng). Đừng truyền --settings ở đây: script đã tự truyền.
#   AGY_SETTINGS    settings gốc (mặc định ~/.gemini/antigravity-cli/settings.json)
#
# Kết quả:
#   exit 0  AGY_OK model=<slug> level=<mức> task=<id> log=<path>   (+ 60 dòng cuối log)
#           (+ AGY_WARN / AGY_DENIED / AGY_ALLOW_CMD khi có lệnh shell bị chặn: gửi lệnh thêm quyền cho user)
#   exit 3  AGY_ALL_FAILED level=<mức> task=<id>                   (+ lý do lỗi từng model)
#   exit 1  sai tham số / cấu hình, hoặc AGY_SPEC_ERROR (spec thiếu mục "File được phép sửa/tạo") | exit 2 không phải git repo
# Cả exit 0 và 3 đều touch <workdir>/.claude/.agy-ran-<task-id> (hook require-agy.sh đọc marker này).
#
# Ghi chú:
# - agy không có flag --cwd: script cd vào workdir rồi mới gọi agy (agy lấy cwd làm workspace).
# - Không dùng --dangerously-skip-permissions. agy 1.5.x headless (permission_mode request-review) TỰ TỪ CHỐI
#   mọi công cụ không khớp permissions.allow, kể cả write_file, và một lần bị từ chối là dừng cả lượt.
#   Vì vậy mỗi lượt script tạo settings riêng = settings gốc + write_file(<path>) cho đúng các file trong mục
#   "File được phép sửa/tạo" của spec (agy-write-rules.sh), truyền qua --settings (chỉ cho phiên đó, không ghi đè
#   settings gốc). Lưu ý: --settings THAY THẾ cả khoá permissions nên phải gộp từ settings gốc.
#   Rule write_file nhận đường dẫn tuyệt đối chính xác hoặc tiền tố thư mục; KHÔNG nhận glob (* **).
# - Đã kiểm tra: agy -p chạy bình thường khi không có TTY, không cần bọc `script`.
set -u
# Tương thích macOS (BSD): dùng gtimeout/shasum khi thiếu timeout/sha1sum (brew install coreutils).
if ! command -v timeout >/dev/null 2>&1 && command -v gtimeout >/dev/null 2>&1; then timeout() { gtimeout "$@"; }; fi
if ! command -v sha1sum >/dev/null 2>&1; then sha1sum() { shasum -a 1 "$@"; }; fi

# Langfuse (tuỳ chọn): gửi 1 trace cho lần gọi agy khi TRACE_TO_LANGFUSE=true (xem install.sh --langfuse).
# Lỗi/thiếu uv chỉ bỏ qua, không ảnh hưởng kết quả của script.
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

[ -r "$CONF" ] || { echo "AGY_CONFIG: không đọc được $CONF"; exit 1; }
# In "<mức> <timeout> <slug>..." cho từng mức code (bỏ dòng claude): model:effort → model-effort, model:- → model.
conf_levels() {
  tr -d '\r' < "$CONF" | awk '{ sub(/#.*/, "") } NF && $1 != "claude" {
    line = $1 " " $2
    for (i = 3; i <= NF; i++) { m = $i; if (!sub(/:-$/, "", m)) sub(/:/, "-", m); line = line " " m }
    print line }'
}

if [ "$PROMPT_FILE" = "--check" ]; then
  AVAIL="$(timeout 60 agy models 2>/dev/null | awk '{print $1}')"
  [ -n "$AVAIL" ] || { echo "AGY_CONFIG: không lấy được danh sách từ 'agy models'"; exit 1; }
  BAD=0
  while read -r L T SLUGS; do
    echo "$L (timeout ${T}s)"
    [[ "$T" =~ ^[0-9]+$ ]] || { echo "  LỖI timeout không phải số: $T"; BAD=1; }
    [ -n "$SLUGS" ] || { echo "  LỖI chưa khai báo model"; BAD=1; }
    for s in $SLUGS; do
      if grep -qxF -- "$s" <<< "$AVAIL"; then echo "  OK  $s"; else echo "  LỖI $s không có trong 'agy models'"; BAD=1; fi
    done
  done < <(conf_levels)
  exit "$BAD"
fi

read -r _ CONF_TIMEOUT CONF_MODELS < <(conf_levels | awk -v l="$LEVEL" '$1 == l { print; exit }')
if [ -z "${CONF_MODELS:-}" ] || ! [[ "$CONF_TIMEOUT" =~ ^[0-9]+$ ]]; then
  echo "AGY_CONFIG: mức '$LEVEL' không có hoặc sai định dạng trong $CONF (các mức: $(conf_levels | awk '{print $1}' | xargs))"
  exit 1
fi
MODELS="${AGY_MODELS:-$CONF_MODELS}"
TIMEOUT="${AGY_TIMEOUT:-$CONF_TIMEOUT}"

if [ -z "$PROMPT_FILE" ] || [ ! -s "$PROMPT_FILE" ]; then
  echo "AGY_USAGE: agy-run.sh <prompt-file> [task-id] [mức]  (prompt-file phải tồn tại và không rỗng)"
  exit 1
fi
PROMPT_FILE="$(cd "$(dirname "$PROMPT_FILE")" && pwd)/$(basename "$PROMPT_FILE")"
[ -n "$TASK_ID" ] || TASK_ID="$(sha1sum < "$PROMPT_FILE" | cut -c1-8)"
TASK_ID="$(printf '%s' "$TASK_ID" | tr -c 'A-Za-z0-9._-' '_')"

if ! WORKDIR="$(git rev-parse --show-toplevel 2>/dev/null)"; then
  echo "AGY_ERROR task=$TASK_ID: thư mục hiện tại không nằm trong git repo/worktree ($PWD)"
  exit 2
fi

LOG_DIR="$WORKDIR/.claude/agy-logs"
MARKER="$WORKDIR/.claude/.agy-ran-$TASK_ID"
mkdir -p "$LOG_DIR"

# Quyền ghi theo spec + settings riêng cho lượt chạy này.
if ! WRITE_RULES="$(bash "$(dirname "$0")/agy-write-rules.sh" "$PROMPT_FILE" "$WORKDIR")"; then
  echo "AGY_SPEC_ERROR task=$TASK_ID: spec cần mục '## File được phép sửa/tạo', mỗi dòng '- \`đường/dẫn\`' (tương đối với repo)."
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

# Dấu vân tay working tree (tracked diff + untracked + nội dung untracked), bỏ qua file của skill này.
EXCLUDES=(':!.claude/agy-logs' ':!.claude/agy-task-*' ':!.claude/.agy-ran-*')
snapshot() {
  (
    cd "$WORKDIR" || exit 0
    git status --porcelain=v1 -uall -- . "${EXCLUDES[@]}" 2>/dev/null
    git diff HEAD --binary -- . "${EXCLUDES[@]}" 2>/dev/null
    git ls-files -o --exclude-standard -z -- . "${EXCLUDES[@]}" 2>/dev/null | while IFS= read -r -d '' f; do sha1sum "$f"; done 2>/dev/null
  ) | sha1sum | cut -d' ' -f1
}

# Dấu hiệu lỗi trong log (không phân biệt hoa thường). Khớp theo cụm từ báo lỗi, không theo từ đơn,
# để task FE nói về "quota"/"rate limit" (vd QuotaCard) không bị coi nhầm là lỗi.
ERR_RE='quota[^.]{0,40}(exceeded|exhausted|reached)|exceeded[^.]{0,20}quota|rate[ _-]?limit(ed|[^.]{0,20}(exceeded|reached|hit))|too many requests|\b429\b[^.]{0,20}(too many|error|status|code)|(status|code|http)[ :=]*429\b|resource[ _]exhausted|authentication required|not authenticated|unauthenticated|please (log|sign) ?in|invalid model|model.{0,80}(unavailable|not found|not recognized|not available)'

PREAMBLE="[fe-via-agy] Bạn là frontend implementer, làm việc trong repo: $WORKDIR
Quy tắc cứng:
- KHÔNG chạy git commit / push / stash / reset / checkout / clean.
- KHÔNG sửa file test (*.test.*, *.spec.*, __tests__/, tests/, e2e/) — test là acceptance criteria.
- KHÔNG sửa backend/API, KHÔNG thêm dependency trừ khi spec cho phép, chỉ sửa trong phạm vi file spec cho phép.
- Nếu working tree đã có thay đổi dở dang từ lần chạy trước, đọc và làm tiếp/sửa lại, không làm lại từ đầu.
- Chế độ không tương tác: mọi thao tác ngoài quyền sau sẽ bị từ chối và LƯỢT CHẠY DỪNG NGAY, nên đừng thử.
  + Được ghi/sửa các đường dẫn sau (ghi chỗ khác bị chặn). Đường dẫn kết thúc bằng / là thư mục: được tự tạo, chia file và thư mục con bên trong:
$(printf '%s\n' "$WRITE_RULES" | sed 's/^write_file(\(.*\))$/      \1/')
  + Lệnh shell chỉ được dùng các lệnh bắt đầu bằng: $ALLOWED_CMDS.
    Chạy từ thư mục gốc repo (cwd đã là repo), KHÔNG dùng 'cd ... &&', không nối lệnh bằng && ; | và không redirect.
- KHÔNG đoán tên component, prop, hook, API, cờ lệnh hay version thư viện: chỉ dùng thứ có trong spec hoặc bạn đã đọc thấy trong repo.
- Nếu spec thiếu hoặc mâu thuẫn, vẫn làm phần đã rõ và liệt kê phần còn lại ở cuối câu trả lời, dưới tiêu đề THIẾU THÔNG TIN, mỗi dòng một mục.
- Khi xong: trả lời ngắn gọn các file đã sửa và những gì còn dang dở.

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
    REASON="timeout sau ${TIMEOUT}s"
  elif [ "$RC" -ne 0 ]; then
    REASON="exit code $RC"
  elif [ "$OUT_BYTES" -eq 0 ]; then
    REASON="output rỗng"
  elif MATCH="$(sed '1,3d' "$LOG" | grep -ioE "$ERR_RE" | head -n1)" && [ -n "$MATCH" ]; then
    REASON="log báo lỗi: '$MATCH'"
  elif [ "$BEFORE" = "$AFTER" ]; then
    REASON="không có thay đổi nào trong working tree"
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
      echo "AGY_WARN: agy bị từ chối ít nhất một lệnh shell (không có trong permissions.allow) — kiểm tra kỹ phần còn dang dở."
      [ -n "$HINT_OUT" ] && printf '%s\n' "$HINT_OUT"
    fi
    echo "----- 60 dòng cuối log -----"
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
