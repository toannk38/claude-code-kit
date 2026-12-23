#!/usr/bin/env bash
# Test scripts/agy-write-rules.sh: run `bash tests/test-write-rules.sh`
set -u
S="$(cd "$(dirname "$0")/.." && pwd)/scripts/agy-write-rules.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
W=/repo
fail=0
check() { # name expected actual
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1"; echo "  expected: $2"; echo "  actual:   $3"; fail=1; fi
}

cat > "$T/spec1.md" <<'S1'
# Task
## Goal
Editing `dashboard/static/app.js` must not be picked up because it is outside the section.
## Files/folders allowed to edit/create
- `dashboard/static/views/knowledge.js`
- `dashboard/static/lib/toc.js` (new)
- `dashboard/static/style.css` (only add rules for `.toc-toggle`, `.toc-sub`)
- `src/components/` (directory)
- `src/pages/**/*.tsx`
## Stack
- `../lib/dom.js`
S1
check "right section, first token per line, directory, glob→parent directory" \
'write_file(/repo/dashboard/static/views/knowledge.js)
write_file(/repo/dashboard/static/lib/toc.js)
write_file(/repo/dashboard/static/style.css)
write_file(/repo/src/components/)
write_file(/repo/src/pages/)' "$(bash "$S" "$T/spec1.md" "$W")"

cat > "$T/spec2.md" <<'S2'
### 2. Files allowed to create
* `web/a.ts`
* `/etc/passwd`
* `../outside.js`
* `web/../../x.js`
### 3. Files not allowed to edit
S2
check "heading variants, skips absolute paths outside the repo, .. and 'not allowed' sections" 'write_file(/repo/web/a.ts)' "$(bash "$S" "$T/spec2.md" "$W" 2>/dev/null)"

cat > "$T/spec3.md" <<'S3'
## File được phép sửa/tạo
- `/repo/web/b.ts`
S3
check "absolute path inside the repo kept as is; Vietnamese heading still accepted" 'write_file(/repo/web/b.ts)' "$(bash "$S" "$T/spec3.md" "$W")"

printf '## Goal\nabc\n' > "$T/spec4.md"
bash "$S" "$T/spec4.md" "$W" >/dev/null 2>&1; check "no section → exit 4" 4 "$?"

printf 'x\r\n## Files/folders allowed to edit/create\r\n- `a/b.js`\r\n' > "$T/spec5.md"
check "CRLF" 'write_file(/repo/a/b.js)' "$(bash "$S" "$T/spec5.md" "$W")"

mkdir -p "$T/wd/src/shared"
printf '## Files/folders allowed to edit/create\n- `src/shared`\n- `src/new/`\n' > "$T/spec6.md"
check "existing directory without / gets one, new directory kept as is" "write_file($T/wd/src/shared/)
write_file($T/wd/src/new/)" "$(bash "$S" "$T/spec6.md" "$T/wd")"

exit $fail
