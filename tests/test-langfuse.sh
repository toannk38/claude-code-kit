#!/usr/bin/env bash
# Test the Langfuse integration against a mock OTLP server (needs uv): bash tests/test-langfuse.sh
set -u
KIT="$(cd "$(dirname "$0")/.." && pwd)"
command -v uv >/dev/null 2>&1 || { echo "skip: needs uv"; exit 0; }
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

check "identical copies of langfuse_otel.py" '( for s in "$KIT"/skills/*/scripts/langfuse_otel.py; do cmp -s "$KIT/hooks/langfuse_otel.py" "$s" || exit 1; done; [ "$(ls "$KIT"/skills/*/scripts/langfuse_otel.py | wc -l)" -eq 3 ] )'
check "check: correct keys → OK" '"${LF[@]}" check | grep -q "LANGFUSE_CHECK_OK.*demo"'
check "check: wrong key → FAIL" '! LANGFUSE_SECRET_KEY=bad "${LF[@]}" check >/dev/null'

# ---- stop-hook: transcript with 2 turns (turn 1 has a tool call and an assistant message split over 2 lines)
TR="$T/transcript.jsonl"
cat > "$TR" <<'J'
{"type":"user","timestamp":"2026-12-15T10:00:00Z","message":{"role":"user","content":"list the files → now"}}
{"type":"assistant","timestamp":"2026-12-15T10:00:02Z","message":{"id":"m1","model":"claude-opus-5-5","content":[{"type":"text","text":"Let me look."}]}}
{"type":"assistant","timestamp":"2026-12-15T10:00:03Z","message":{"id":"m1","model":"claude-opus-5-5","content":[{"type":"tool_use","id":"tu1","name":"Bash","input":{"command":"ls"}}],"usage":{"input_tokens":10,"output_tokens":5}}}
{"type":"user","timestamp":"2026-12-15T10:00:04Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu1","content":"a.txt\nb.txt"}]}}
{"type":"assistant","timestamp":"2026-12-15T10:00:06Z","message":{"id":"m2","model":"claude-opus-5-5","content":[{"type":"text","text":"Found a.txt and b.txt ✓"}],"usage":{"input_tokens":20,"output_tokens":7,"cache_read_input_tokens":3}}}
{"type":"user","timestamp":"2026-12-15T10:01:00Z","message":{"role":"user","content":"thanks"}}
{"type":"assistant","timestamp":"2026-12-15T10:01:01Z","message":{"id":"m3","model":"claude-opus-5-5","content":[{"type":"text","text":"You're welcome."}]}}
J
payload() { printf '{"session_id":"s-1","transcript_path":"%s","cwd":"/work/app"}' "$TR"; }
payload | "${LF[@]}" stop-hook
check "stop-hook: 2 trace Turn 1, Turn 2" '[ "$(q "[.[]|select(.name|startswith(\"Claude Code - Turn\"))|.name]|sort|join(\",\")" -r)" = "Claude Code - Turn 1,Claude Code - Turn 2" ]'
check "correct OTLP endpoint" '[ "$(q "[.[].path]|unique|.[0]" -r)" = "/api/public/otel/v1/traces" ]'
T1="$(q '.[]|select(.name=="Claude Code - Turn 1")|.span_id' -r)"
check "Turn 1: session, input/output, real timestamps" "q '.[]|select(.name==\"Claude Code - Turn 1\")|.attrs[\"session.id\"]==\"s-1\" and .attrs[\"langfuse.trace.input\"]==\"list the files → now\" and .attrs[\"langfuse.trace.output\"]==\"Found a.txt and b.txt ✓\" and .attrs[\"langfuse.trace.metadata.cwd\"]==\"/work/app\" and (.end-.start)==6000000000' | grep -qx true"
check "Turn 1: 2 generations (m1 merges 2 lines), children of the turn" "[ \"\$(q '[.[]|select(.parent==\"$T1\" and .attrs[\"langfuse.observation.type\"]==\"generation\")]|length')\" = 2 ]"
check "generation: model + usage" "q '.[]|select(.name==\"Claude Generation 2\" and .parent==\"$T1\")|.attrs[\"langfuse.observation.model.name\"]==\"claude-opus-5-5\" and (.attrs[\"langfuse.observation.usage_details\"]|fromjson|.input==20 and .cache_read_input_tokens==3)' | grep -qx true"
check "tool: Bash input/output, child of generation 1" "q '(.[]|select(.name==\"Claude Generation 1\" and .parent==\"$T1\")|.span_id) as \$g | .[]|select(.name==\"Tool: Bash\")|.parent==\$g and .attrs[\"langfuse.observation.type\"]==\"tool\" and .attrs[\"langfuse.observation.output\"]==\"a.txt\nb.txt\"' | grep -qx true"
N="$(wc -l < "$SPANS")"
payload | "${LF[@]}" stop-hook
check "re-run with no new lines → nothing sent twice" '[ "$(wc -l < "$SPANS")" = "$N" ]'
printf '%s\n' '{"type":"user","timestamp":"2026-12-15T10:02:00Z","message":{"role":"user","content":"continue"}}' '{"type":"assistant","timestamp":"2026-12-15T10:02:01Z","message":{"id":"m4","content":[{"type":"text","text":"ok"}]}}' >> "$TR"
payload | "${LF[@]}" stop-hook
check "a new turn continues the numbering (Turn 3)" '[ "$(q "[.[]|select(.name==\"Claude Code - Turn 3\")]|length")" = 1 ]'
N="$(wc -l < "$SPANS")"
TRACE_TO_LANGFUSE=false payload | TRACE_TO_LANGFUSE=false "${LF[@]}" stop-hook
check "TRACE_TO_LANGFUSE=false → nothing sent" '[ "$(wc -l < "$SPANS")" = "$N" ]'
check "server error → still exit 0" 'payload | LANGFUSE_BASE_URL=http://127.0.0.1:9 "${LF[@]}" stop-hook'

# ---- agy-run.sh with a fake agy
mkdir -p "$T/bin" "$T/repo/src"
cat > "$T/bin/agy" <<'A'
#!/usr/bin/env bash
echo "<div/>" > src/Page.tsx
echo '{"event":"result","result":{"status":"DONE","response":"created src/Page.tsx"}}'
A
chmod +x "$T/bin/agy"
git -C "$T/repo" init -q && git -C "$T/repo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
printf '# Task\n## Files/folders allowed to edit/create\n- `src/Page.tsx`\n' > "$T/repo/spec.md"
( cd "$T/repo" && PATH="$T/bin:$PATH" AGY_MODELS=fake-model bash "$KIT/skills/fe-via-agy/scripts/agy-run.sh" spec.md t1 ) > "$T/agy.out" 2>&1
check "agy-run.sh still AGY_OK" 'grep -q "^AGY_OK model=fake-model" "$T/agy.out"'
check "agy-run.sh sends the agy - fe-via-agy trace" "q '.[]|select(.name==\"agy - fe-via-agy\")|.service==\"agy\" and .attrs[\"session.id\"]==\"fe-via-agy-t1\" and .attrs[\"langfuse.trace.metadata.status\"]==\"OK\"' | grep -qx true"
check "agy generation has the model" "q '[.[]|select(.name==\"agy fake-model\" and .attrs[\"langfuse.observation.model.name\"]==\"fake-model\")]|length' | grep -qx 1"

# ---- agy-polish.sh with a fake agy
mkdir -p "$T/bin2"
cat > "$T/bin2/agy" <<'A'
#!/usr/bin/env bash
cat > /dev/null
echo '{"event":"result","result":{"status":"DONE","response":"<<<POLISHED\nBetter text.\nPOLISHED>>>"}}'
A
chmod +x "$T/bin2/agy"; echo "Text." > "$T/guide.md"
( PATH="$T/bin2:$PATH" TMPDIR="$T" AGY_MODELS=fake-model bash "$KIT/skills/docs-via-agy/scripts/agy-polish.sh" "$T/guide.md" ) > "$T/polish.out" 2>&1
check "agy-polish.sh sends the agy - docs-via-agy trace" "grep -q '^AGY_OK' '$T/polish.out' && q '.[]|select(.name==\"agy - docs-via-agy\")|.attrs[\"session.id\"]==\"docs-via-agy-guide.md\" and .attrs[\"langfuse.trace.metadata.status\"]==\"OK\"' | grep -qx true"

# ---- installer
unset TRACE_TO_LANGFUSE LANGFUSE_BASE_URL LANGFUSE_PUBLIC_KEY
S="$HOME/.claude/settings.json"
LANGFUSE_SECRET_KEY="$SK" bash "$KIT/install.sh" --no-hook --skills dual-brainstorm --langfuse-host "$HOST/" --langfuse-public-key "$PK" </dev/null > "$T/i1.log" 2>&1
check "install user --langfuse: env + check OK" "grep -q 'demo' '$T/i1.log' && jq -e '.env.TRACE_TO_LANGFUSE==\"true\" and .env.LANGFUSE_BASE_URL==\"$HOST\" and .env.LANGFUSE_SECRET_KEY==\"$SK\"' '$S' >/dev/null"
check "Stop hook uses uv + langfuse_otel.py, settings.json chmod 600" "jq -r '.hooks.Stop[0].hooks[0].command' '$S' | grep -q '^uv run .*langfuse_otel.py\" stop-hook$' && [ \"\$(stat -c %a '$S' 2>/dev/null || stat -f %Lp '$S')\" = 600 ]"
check "install log does not leak the secret" "! grep -q '$SK' '$T/i1.log'"
LANGFUSE_SECRET_KEY="$SK" bash "$KIT/install.sh" --no-hook --skills dual-brainstorm --langfuse-host "$HOST" --langfuse-public-key "$PK" </dev/null >/dev/null 2>&1
check "re-run: exactly 1 Stop hook" '[ "$(jq ".hooks.Stop|length" "$S")" = 1 ]'

P="$T/proj"; mkdir -p "$P"
LANGFUSE_SECRET_KEY=sk-lf-proj bash "$KIT/install.sh" --scope project --project "$P" --no-hook --skills dual-brainstorm --langfuse-public-key pk-lf-proj </dev/null > "$T/i2.log" 2>&1
L="$P/.claude/settings.local.json"
check "project overrides keys: settings.local.json, host inherited from user" "jq -e '.env.LANGFUSE_PUBLIC_KEY==\"pk-lf-proj\" and .env.LANGFUSE_SECRET_KEY==\"sk-lf-proj\" and .env.LANGFUSE_BASE_URL==\"$HOST\"' '$L' >/dev/null && grep -qxF .claude/settings.local.json '$P/.gitignore'"
check "project does not create a second Stop hook" '[ ! -f "$P/.claude/settings.json" ] || ! grep -q langfuse_otel "$P/.claude/settings.json"'
bash "$KIT/install.sh" --scope project --project "$P" --no-hook --skills dual-brainstorm --langfuse-off </dev/null >/dev/null 2>&1
check "--langfuse-off: TRACE_TO_LANGFUSE=false, keys removed" "jq -e '.env.TRACE_TO_LANGFUSE==\"false\" and (.env|has(\"LANGFUSE_SECRET_KEY\")|not)' '$L' >/dev/null"
bash "$KIT/install.sh" --scope project --project "$P" --no-hook --skills dual-brainstorm --langfuse-inherit </dev/null >/dev/null 2>&1
check "--langfuse-inherit: drops the project's Langfuse env" "! jq -e '.env' '$L' >/dev/null"
bash "$KIT/install.sh" --uninstall --skills dual-brainstorm </dev/null >/dev/null 2>&1
check "uninstall: removes the Stop hook + Langfuse env" "! grep -q 'langfuse_otel\|LANGFUSE' '$S' && [ ! -e '$HOME/.claude/hooks/langfuse_otel.py' ]"

exit $fail
