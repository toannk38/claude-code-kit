#!/usr/bin/env bash
# Test agy-run.sh model selection per level (models.conf) with a fake agy: bash tests/test-levels.sh
set -u
R="$(cd "$(dirname "$0")/.." && pwd)/scripts/agy-run.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
unset AGY_MODELS AGY_TIMEOUT AGY_EXTRA_ARGS TRACE_TO_LANGFUSE
export AGY_SETTINGS="$T/none.json" CALLS="$T/calls" AGY_CONF="$T/models.conf"
mkdir -p "$T/bin" "$T/repo"
# Fixed config for the tests, so changing the real models.conf does not break them.
printf '%s\n' '# note' 'claude - inherit:inherit' 'standard 5 light:medium big:medium # x' \
  'advanced 5 light:high big:medium' 'complex 5 big:medium plain:-' > "$AGY_CONF"
cat > "$T/bin/agy" <<'A'
#!/usr/bin/env bash
if [ "$1" = models ]; then printf '%s\tx\n' light-medium light-high big-medium plain; exit; fi
while [ $# -gt 0 ]; do [ "$1" = --model ] && M="$2"; shift; done
echo "$M" >> "$CALLS"
case " ${FAIL:-} " in *" $M "*) exit 9 ;; esac
echo "$M" >> out.css
echo '{"event":"result","result":{"status":"SUCCESS","response":"done"}}'
A
chmod +x "$T/bin/agy"; export PATH="$T/bin:$PATH"
cd "$T/repo" && git init -q && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m x
printf '## Files/folders allowed to edit/create\n- `out.css`\n' > spec.md
fail=0
t() { # name, expected exit, models called, command...
  local n="$1" rc="$2" want="$3" got r; shift 3; : > "$CALLS"
  "$@" > "$T/out" 2>&1; r=$?; got="$(xargs < "$CALLS")"
  if [ "$r" = "$rc" ] && [ "$got" = "$want" ]; then echo "ok   $n"; else echo "FAIL $n (exit=$r models=[$got])"; tail -3 "$T/out"; fail=1; fi
}
t "default = standard" 0 "light-medium" bash "$R" spec.md a
t "standard" 0 "light-medium" bash "$R" spec.md a standard
t "advanced" 0 "light-high" bash "$R" spec.md a advanced
t "complex" 0 "big-medium" bash "$R" spec.md a complex
t "standard fallback" 0 "light-medium big-medium" env FAIL=light-medium bash "$R" spec.md a
t "effort '-' = slug without suffix" 0 "big-medium plain" env FAIL=big-medium bash "$R" spec.md a complex
t "all fail" 3 "light-high big-medium" env FAIL="light-high big-medium" bash "$R" spec.md a advanced
t "unknown level" 1 "" bash "$R" spec.md a hard
t "claude is not a coding level" 1 "" bash "$R" spec.md a claude
t "AGY_MODELS override" 0 "foo-low" env AGY_MODELS=foo-low bash "$R" spec.md a complex
t "missing config" 1 "" env AGY_CONF=/nope bash "$R" spec.md a
t "--check valid" 0 "" bash "$R" --check
printf 'standard 5 light:medium\r\n' > "$T/crlf"; t "config CRLF" 0 "light-medium" env AGY_CONF="$T/crlf" bash "$R" spec.md a
echo 'standard 5 nope:low' > "$T/bad"; t "--check bad slug" 1 "" env AGY_CONF="$T/bad" bash "$R" --check
t "the kit's models.conf has all 3 levels" 0 "" bash -c 'for l in standard advanced complex; do grep -qE "^$l +[0-9]+ +[^ ]+:[^ ]+" "$1" || exit 1; done' _ "$(dirname "$R")/../models.conf"
exit $fail
