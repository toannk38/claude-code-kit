#!/usr/bin/env bash
# Test hooks/require-agy.sh: bash tests/test-hook.sh
set -u
H="$(cd "$(dirname "$0")/.." && pwd)/hooks/require-agy.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
R="$T/repo"; mkdir -p "$R/src"; git -C "$R" init -q
fail=0
run() { printf '{"tool_input":{"file_path":"%s"},"cwd":"%s"}' "$1" "$R" | bash "$H" >/dev/null 2>&1; echo $?; }
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (expected $2, got $3)"; fail=1; fi; }

check "non-FE file → allowed"              0 "$(run "$R/src/app.py")"
check "FE without a marker → blocked"      2 "$(run "$R/src/App.tsx")"
check "uppercase extension still checked"  2 "$(run "$R/src/Page.CSS")"
check "test file → allowed"                0 "$(run "$R/src/App.test.tsx")"
check "docs/ → allowed"                    0 "$(run "$R/docs/x.html")"
check "outside a git repo → allowed"       0 "$(run "$T/x.html")"
mkdir -p "$R/.claude" && touch "$R/.claude/.fe-bugfix-a"
check ".fe-bugfix marker → allowed"        0 "$(run "$R/src/App.tsx")"
rm "$R/.claude/.fe-bugfix-a"; touch "$R/.claude/.agy-ran-t1"
check ".agy-ran marker → allowed"          0 "$(run "$R/src/App.vue")"
exit $fail
