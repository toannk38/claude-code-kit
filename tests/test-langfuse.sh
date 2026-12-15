#!/usr/bin/env bash
# Test tích hợp Langfuse với server OTLP giả (cần uv): bash tests/test-langfuse.sh
set -u
KIT="$(cd "$(dirname "$0")/.." && pwd)"
command -v uv >/dev/null 2>&1 || { echo "skip: cần uv"; exit 0; }
T="$(mktemp -d)"
export HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" GIT_CONFIG_GLOBAL="$T/home/.gitconfig"
unset CLAUDE_CONFIG_DIR TRACE_TO_LANGFUSE LANGFUSE_PUBLIC_KEY LANGFUSE_SECRET_KEY LANGFUSE_BASE_URL
mkdir -p "$HOME/.claude"
PK=pk-lf-test SK=sk-lf-secret1234
SPANS="$T/spans.jsonl"; : > "$SPANS"
uv run --no-project --quiet --with "opentelemetry-proto>=1.20,<2" python "$KIT/tests/mock_langfuse.py" "$T/port" "$SPANS" "$PK" "$SK" &
SRV=$!
trap 'kill $SRV 2>/dev/null; rm -rf "$T"' EXIT
for _ in $(seq 1 300); do [ -s "$T/port" ] && break; sleep 0.1; done
HOST="http://127.0.0.1:$(cat "$T/port")"
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
q() { local f="$1"; shift; jq -s "$@" "$f" "$SPANS"; }
LF=(uv run --no-project --quiet --with "opentelemetry-sdk>=1.20,<2" --with "opentelemetry-exporter-otlp-proto-http>=1.20,<2" python "$KIT/hooks/langfuse_otel.py")
export TRACE_TO_LANGFUSE=true LANGFUSE_BASE_URL="$HOST" LANGFUSE_PUBLIC_KEY="$PK" LANGFUSE_SECRET_KEY="$SK"

check "3 bản langfuse_otel.py giống hệt" 'cmp -s "$KIT/hooks/langfuse_otel.py" "$KIT/skills/fe-via-agy/scripts/langfuse_otel.py" && cmp -s "$KIT/hooks/langfuse_otel.py" "$KIT/skills/dual-brainstorm/scripts/langfuse_otel.py"'
check "check: key đúng → OK" '"${LF[@]}" check | grep -q "LANGFUSE_CHECK_OK.*demo"'
check "check: key sai → FAIL" '! LANGFUSE_SECRET_KEY=bad "${LF[@]}" check >/dev/null'

# ---- stop-hook: transcript 2 lượt (lượt 1 có tool, message assistant bị tách 2 dòng)
TR="$T/transcript.jsonl"
cat > "$TR" <<'J'
{"type":"user","timestamp":"2026-12-15T10:00:00Z","message":{"role":"user","content":"liệt kê file"}}
{"type":"assistant","timestamp":"2026-12-15T10:00:02Z","message":{"id":"m1","model":"claude-opus-5-5","content":[{"type":"text","text":"Để tôi xem."}]}}
{"type":"assistant","timestamp":"2026-12-15T10:00:03Z","message":{"id":"m1","model":"claude-opus-5-5","content":[{"type":"tool_use","id":"tu1","name":"Bash","input":{"command":"ls"}}],"usage":{"input_tokens":10,"output_tokens":5}}}
{"type":"user","timestamp":"2026-12-15T10:00:04Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu1","content":"a.txt\nb.txt"}]}}
{"type":"assistant","timestamp":"2026-12-15T10:00:06Z","message":{"id":"m2","model":"claude-opus-5-5","content":[{"type":"text","text":"Có a.txt và b.txt."}],"usage":{"input_tokens":20,"output_tokens":7,"cache_read_input_tokens":3}}}
{"type":"user","timestamp":"2026-12-15T10:01:00Z","message":{"role":"user","content":"cảm ơn"}}
{"type":"assistant","timestamp":"2026-12-15T10:01:01Z","message":{"id":"m3","model":"claude-opus-5-5","content":[{"type":"text","text":"Không có gì."}]}}
J
payload() { printf '{"session_id":"s-1","transcript_path":"%s","cwd":"/work/app"}' "$TR"; }
payload | "${LF[@]}" stop-hook
check "stop-hook: 2 trace Turn 1, Turn 2" '[ "$(q "[.[]|select(.name|startswith(\"Claude Code - Turn\"))|.name]|sort|join(\",\")" -r)" = "Claude Code - Turn 1,Claude Code - Turn 2" ]'
check "endpoint OTLP đúng" '[ "$(q "[.[].path]|unique|.[0]" -r)" = "/api/public/otel/v1/traces" ]'
T1="$(q '.[]|select(.name=="Claude Code - Turn 1")|.span_id' -r)"
check "Turn 1: session, input/output, thời gian thật" "q '.[]|select(.name==\"Claude Code - Turn 1\")|.attrs[\"session.id\"]==\"s-1\" and .attrs[\"langfuse.trace.input\"]==\"liệt kê file\" and .attrs[\"langfuse.trace.output\"]==\"Có a.txt và b.txt.\" and .attrs[\"langfuse.trace.metadata.cwd\"]==\"/work/app\" and (.end-.start)==6000000000' | grep -qx true"
check "Turn 1: 2 generation (m1 gộp 2 dòng), con của turn" "[ \"\$(q '[.[]|select(.parent==\"$T1\" and .attrs[\"langfuse.observation.type\"]==\"generation\")]|length')\" = 2 ]"
check "generation: model + usage" "q '.[]|select(.name==\"Claude Generation 2\" and .parent==\"$T1\")|.attrs[\"langfuse.observation.model.name\"]==\"claude-opus-5-5\" and (.attrs[\"langfuse.observation.usage_details\"]|fromjson|.input==20 and .cache_read_input_tokens==3)' | grep -qx true"
check "tool: Bash input/output, con của generation 1" "q '(.[]|select(.name==\"Claude Generation 1\" and .parent==\"$T1\")|.span_id) as \$g | .[]|select(.name==\"Tool: Bash\")|.parent==\$g and .attrs[\"langfuse.observation.type\"]==\"tool\" and .attrs[\"langfuse.observation.output\"]==\"a.txt\nb.txt\"' | grep -qx true"
N="$(wc -l < "$SPANS")"
payload | "${LF[@]}" stop-hook
check "chạy lại không có dòng mới → không gửi trùng" '[ "$(wc -l < "$SPANS")" = "$N" ]'
printf '%s\n' '{"type":"user","timestamp":"2026-12-15T10:02:00Z","message":{"role":"user","content":"tiếp"}}' '{"type":"assistant","timestamp":"2026-12-15T10:02:01Z","message":{"id":"m4","content":[{"type":"text","text":"ok"}]}}' >> "$TR"
payload | "${LF[@]}" stop-hook
check "lượt mới đánh số tiếp (Turn 3)" '[ "$(q "[.[]|select(.name==\"Claude Code - Turn 3\")]|length")" = 1 ]'
N="$(wc -l < "$SPANS")"
TRACE_TO_LANGFUSE=false payload | TRACE_TO_LANGFUSE=false "${LF[@]}" stop-hook
check "TRACE_TO_LANGFUSE=false → không gửi" '[ "$(wc -l < "$SPANS")" = "$N" ]'
check "server lỗi → vẫn exit 0" 'payload | LANGFUSE_BASE_URL=http://127.0.0.1:9 "${LF[@]}" stop-hook'

# ---- agy-run.sh với agy giả
mkdir -p "$T/bin" "$T/repo/src"
cat > "$T/bin/agy" <<'A'
#!/usr/bin/env bash
echo "<div/>" > src/Page.tsx
echo '{"event":"result","result":{"status":"DONE","response":"đã tạo src/Page.tsx"}}'
A
chmod +x "$T/bin/agy"
git -C "$T/repo" init -q && git -C "$T/repo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
printf '# Task\n## File được phép sửa/tạo\n- `src/Page.tsx`\n' > "$T/repo/spec.md"
( cd "$T/repo" && PATH="$T/bin:$PATH" AGY_MODELS=fake-model bash "$KIT/skills/fe-via-agy/scripts/agy-run.sh" spec.md t1 ) > "$T/agy.out" 2>&1
check "agy-run.sh vẫn AGY_OK" 'grep -q "^AGY_OK model=fake-model" "$T/agy.out"'
check "agy-run.sh gửi trace agy - fe-via-agy" "q '.[]|select(.name==\"agy - fe-via-agy\")|.service==\"agy\" and .attrs[\"session.id\"]==\"fe-via-agy-t1\" and .attrs[\"langfuse.trace.metadata.status\"]==\"OK\"' | grep -qx true"
check "generation agy có model" "q '[.[]|select(.name==\"agy fake-model\" and .attrs[\"langfuse.observation.model.name\"]==\"fake-model\")]|length' | grep -qx 1"

# ---- installer
unset TRACE_TO_LANGFUSE LANGFUSE_BASE_URL LANGFUSE_PUBLIC_KEY
S="$HOME/.claude/settings.json"
LANGFUSE_SECRET_KEY="$SK" bash "$KIT/install.sh" --no-hook --skills dual-brainstorm --langfuse-host "$HOST/" --langfuse-public-key "$PK" </dev/null > "$T/i1.log" 2>&1
check "install user --langfuse: env + check OK" "grep -q 'demo' '$T/i1.log' && jq -e '.env.TRACE_TO_LANGFUSE==\"true\" and .env.LANGFUSE_BASE_URL==\"$HOST\" and .env.LANGFUSE_SECRET_KEY==\"$SK\"' '$S' >/dev/null"
check "hook Stop dùng uv + langfuse_otel.py, settings.json chmod 600" "jq -r '.hooks.Stop[0].hooks[0].command' '$S' | grep -q '^uv run .*langfuse_otel.py\" stop-hook$' && [ \"\$(stat -c %a '$S' 2>/dev/null || stat -f %Lp '$S')\" = 600 ]"
check "log cài đặt không lộ secret" "! grep -q '$SK' '$T/i1.log'"
LANGFUSE_SECRET_KEY="$SK" bash "$KIT/install.sh" --no-hook --skills dual-brainstorm --langfuse-host "$HOST" --langfuse-public-key "$PK" </dev/null >/dev/null 2>&1
check "chạy lại: đúng 1 hook Stop" '[ "$(jq ".hooks.Stop|length" "$S")" = 1 ]'

P="$T/proj"; mkdir -p "$P"
LANGFUSE_SECRET_KEY=sk-lf-proj bash "$KIT/install.sh" --scope project --project "$P" --no-hook --skills dual-brainstorm --langfuse-public-key pk-lf-proj </dev/null > "$T/i2.log" 2>&1
L="$P/.claude/settings.local.json"
check "project ghi đè key: settings.local.json, host kế thừa từ user" "jq -e '.env.LANGFUSE_PUBLIC_KEY==\"pk-lf-proj\" and .env.LANGFUSE_SECRET_KEY==\"sk-lf-proj\" and .env.LANGFUSE_BASE_URL==\"$HOST\"' '$L' >/dev/null && grep -qxF .claude/settings.local.json '$P/.gitignore'"
check "project không tạo hook Stop thứ 2" '[ ! -f "$P/.claude/settings.json" ] || ! grep -q langfuse_otel "$P/.claude/settings.json"'
bash "$KIT/install.sh" --scope project --project "$P" --no-hook --skills dual-brainstorm --langfuse-off </dev/null >/dev/null 2>&1
check "--langfuse-off: TRACE_TO_LANGFUSE=false, xoá key" "jq -e '.env.TRACE_TO_LANGFUSE==\"false\" and (.env|has(\"LANGFUSE_SECRET_KEY\")|not)' '$L' >/dev/null"
bash "$KIT/install.sh" --scope project --project "$P" --no-hook --skills dual-brainstorm --langfuse-inherit </dev/null >/dev/null 2>&1
check "--langfuse-inherit: bỏ env Langfuse của dự án" "! jq -e '.env' '$L' >/dev/null"
bash "$KIT/install.sh" --uninstall --skills dual-brainstorm </dev/null >/dev/null 2>&1
check "uninstall: gỡ hook Stop + env Langfuse" "! grep -q 'langfuse_otel\|LANGFUSE' '$S' && [ ! -e '$HOME/.claude/hooks/langfuse_otel.py' ]"

exit $fail
