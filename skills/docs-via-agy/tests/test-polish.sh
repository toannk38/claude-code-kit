#!/usr/bin/env bash
# Test agy-polish.sh with a fake agy: bash tests/test-polish.sh
set -u
R="$(cd "$(dirname "$0")/.." && pwd)/scripts/agy-polish.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
unset AGY_MODELS AGY_TIMEOUT TRACE_TO_LANGFUSE
export TMPDIR="$T/tmp" CALLS="$T/calls" STDIN="$T/stdin" ARGS="$T/args" AGY_CONF="$T/models.conf"
mkdir -p "$T/bin" "$T/tmp"
# Fixed config for the tests, so changing the real models.conf does not break them.
printf '%s\n' '# note' 'polish 5 big:medium light:medium # x' > "$AGY_CONF"
# Fake agy: the answer is $FAKE_ANSWER (a file); models listed in $FAIL exit 9; models in $CUT lose the end marker.
cat > "$T/bin/agy" <<'A'
#!/usr/bin/env bash
if [ "$1" = models ]; then printf '%s\tx\n' big-medium light-medium; exit; fi
printf '%s\n' "$@" > "$ARGS"
while [ $# -gt 0 ]; do [ "$1" = --model ] && M="$2"; [ "$1" = --settings ] && cp "$2" "$ARGS.settings"; shift; done
echo "$M" >> "$CALLS"; cat > "$STDIN"
case " ${FAIL:-} " in *" $M "*) exit 9 ;; esac
END='POLISHED>>>'; case " ${CUT:-} " in *" $M "*) END='' ;; esac
{ echo "Here it is:"; echo '<<<POLISHED'; cat "$FAKE_ANSWER"; echo "$END"; } | jq -Rs '{event:"result",result:{status:"SUCCESS",response:.}}' -c
A
chmod +x "$T/bin/agy"; export PATH="$T/bin:$PATH"

cat > "$T/doc.md" <<'D'
---
title: Demo
---
# Install guide

This tool it is used for do 3 things, see [docs](https://example.com/a) and `run.sh`.

```bash
# comment 42
./run.sh --all
```

## Next step

The timeout is 30 seconds. Non-ASCII text → stays as is ✓.
D
sed -e 's/This tool it is used for do 3 things/This tool does 3 things/' "$T/doc.md" > "$T/good.md"
export FAKE_ANSWER="$T/good.md"
cp "$T/doc.md" "$T/doc.orig"
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; sed 's/^/     /' "$T/out" | head -20; fail=1; fi; }
go() { : > "$CALLS"; "$@" > "$T/out" 2>&1; RC=$?; GOT="$(xargs < "$CALLS")"; OUT="$(sed -n 's/^POLISHED: //p' "$T/out")"; }
ans() { FAKE_ANSWER="$T/ans.md"; sed "$@" "$T/good.md" > "$FAKE_ANSWER"; go bash "$R" "$T/doc.md"; FAKE_ANSWER="$T/good.md"; }

go bash "$R" "$T/doc.md"
check "first model answers: AGY_OK, only that model called" '[ $RC = 0 ] && [ "$GOT" = big-medium ] && grep -q "^AGY_OK model=big-medium" "$T/out"'
check "polished copy = exactly the text between the markers" 'cmp -s "$OUT" "$T/good.md"'
check "the document itself is not touched" 'cmp -s "$T/doc.md" "$T/doc.orig"'
check "clean answer: no warnings" '! grep -q "^WARN" "$T/out"'
check "prints the diff" 'grep -q "^+This tool does 3 things" "$T/out" && grep -q "^-This tool it is" "$T/out"'
check "agy receives the document" 'grep -qF "Non-ASCII text → stays as is ✓." "$STDIN"'
check "agy gets no tool permissions" 'jq -e ".permissions.allow == []" "$ARGS.settings" >/dev/null'
check "never skips permissions" '! grep -q dangerously "$ARGS"'

go env FAIL=big-medium bash "$R" "$T/doc.md"
check "fallback to the second model" '[ $RC = 0 ] && [ "$GOT" = "big-medium light-medium" ] && grep -q "^AGY_OK model=light-medium" "$T/out"'
go env CUT=big-medium bash "$R" "$T/doc.md"
check "truncated answer (no end marker) counts as a failure" '[ $RC = 0 ] && [ "$GOT" = "big-medium light-medium" ]'
go env FAIL="big-medium light-medium" bash "$R" "$T/doc.md"
check "all fail: exit 3, both reasons, no polished copy" '[ $RC = 3 ] && grep -q "^AGY_ALL_FAILED" "$T/out" && grep -q "big-medium: exit code 9" "$T/out" && grep -q "light-medium: exit code 9" "$T/out" && [ -z "$OUT" ]'
: > "$T/empty.md"; go env FAKE_ANSWER="$T/empty.md" bash "$R" "$T/doc.md"
check "empty text between the markers counts as a failure" '[ $RC = 3 ]'
mkdir -p "$T/nobin"; for c in bash dirname; do ln -sf "$(command -v $c)" "$T/nobin/$c"; done
go env PATH="$T/nobin" bash "$R" "$T/doc.md"
check "agy not installed: exit 3 with the reason" '[ $RC = 3 ] && grep -q "agy command not found" "$T/out"'

ans 's/--all/--most/';                 check "changed code block → WARN code" 'grep -q "^WARN code" "$T/out"'
ans 's/title: Demo/title: Other/';     check "changed front matter → WARN code" 'grep -q "^WARN code" "$T/out"'
ans 's/`run.sh`/`start.sh`/';          check "changed inline code → WARN inline-code" 'grep -q "^WARN inline-code" "$T/out" && grep -qF "start.sh" "$T/out"'
ans 's#example.com/a#example.com/b#';  check "changed link → WARN link" 'grep -q "^WARN link" "$T/out"'
ans 's/30 seconds/60 seconds/';        check "changed number → WARN number" 'grep -q "^WARN number" "$T/out"'
ans 's/^## Next step/## Next steps/';  check "changed heading → WARN heading" 'grep -q "^WARN heading" "$T/out"'
for i in $(seq 40); do echo "Another plain sentence that says something useful."; done > "$T/long.txt"
cat "$T/doc.md" "$T/long.txt" > "$T/long.md"; go bash "$R" "$T/long.md"
check "much shorter answer → WARN length" 'grep -q "^WARN length" "$T/out"'

# A four-backtick fence may contain a three-backtick one; "# x" inside a block is not a heading.
printf '# A\n\n````md\n```\n# not a heading 7\n```\n````\n\nText one.\n' > "$T/nest.md"
sed 's/Text one/Text two/' "$T/nest.md" > "$T/nest2.md"
go env FAKE_ANSWER="$T/nest2.md" bash "$R" "$T/nest.md"
check "nested fences: no false warning" '[ $RC = 0 ] && ! grep -q "^WARN" "$T/out"'

sed 's/$/\r/' "$T/doc.md" > "$T/crlf.md"; sed 's/$/\r/' "$T/good.md" > "$T/crlf.want"
go bash "$R" "$T/crlf.md"
check "CRLF document stays CRLF, no warnings" 'cmp -s "$OUT" "$T/crlf.want" && ! grep -q "^WARN" "$T/out"'
cp "$T/doc.md" "$T/my doc.md"; go bash "$R" "$T/my doc.md"
check "path with a space" '[ $RC = 0 ]'
go env FAKE_ANSWER="$T/doc.md" bash "$R" "$T/doc.md"
check "nothing to improve: says so" '[ $RC = 0 ] && grep -q "no changes" "$T/out"'

go bash "$R" "$T/nope.md";  check "missing file: exit 1" '[ $RC = 1 ] && [ -z "$GOT" ]'
go bash "$R";               check "no arguments: exit 1" '[ $RC = 1 ]'
go env AGY_CONF=/nope bash "$R" "$T/doc.md"; check "missing config: exit 1" '[ $RC = 1 ] && [ -z "$GOT" ]'
go env AGY_MODELS=foo-low bash "$R" "$T/doc.md"; check "AGY_MODELS override" '[ "$GOT" = foo-low ]'
go bash "$R" --check;       check "--check valid" '[ $RC = 0 ]'
echo 'polish 5 nope:low' > "$T/bad"; go env AGY_CONF="$T/bad" bash "$R" --check; check "--check bad slug" '[ $RC = 1 ]'
check "the kit's models.conf is well formed" 'grep -qE "^polish +[0-9]+ +[^ ]+:[^ ]+ +[^ ]+:[^ ]+" "$(dirname "$R")/../models.conf"'
exit $fail
