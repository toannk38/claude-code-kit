#!/usr/bin/env bash
# Test cho scripts/agy-write-rules.sh: chạy `bash tests/test-write-rules.sh`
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
## Mục tiêu
Sửa `dashboard/static/app.js` không được lấy vì nằm ngoài mục.
## File được phép sửa/tạo
- `dashboard/static/views/kien_thuc.js`
- `dashboard/static/lib/toc.js` (mới)
- `dashboard/static/style.css` (chỉ thêm luật cho `.toc-toggle`, `.toc-sub`)
- `src/components/` (thư mục)
- `src/pages/**/*.tsx`
## Stack
- `../lib/dom.js`
S1
check "lấy đúng mục, token đầu mỗi dòng, thư mục, glob→thư mục cha" \
'write_file(/repo/dashboard/static/views/kien_thuc.js)
write_file(/repo/dashboard/static/lib/toc.js)
write_file(/repo/dashboard/static/style.css)
write_file(/repo/src/components/)
write_file(/repo/src/pages/)' "$(bash "$S" "$T/spec1.md" "$W")"

cat > "$T/spec2.md" <<'S2'
### 2. File/thư mục được phép sửa/tạo
* `web/a.ts`
* `/etc/passwd`
* `../ngoai.js`
* `web/../../x.js`
### 3. Khác
S2
check "heading biến thể, bỏ đường dẫn tuyệt đối ngoài repo và có .." 'write_file(/repo/web/a.ts)' "$(bash "$S" "$T/spec2.md" "$W" 2>/dev/null)"

cat > "$T/spec3.md" <<'S3'
## File được phép sửa/tạo
- `/repo/web/b.ts`
S3
check "đường dẫn tuyệt đối trong repo giữ nguyên" 'write_file(/repo/web/b.ts)' "$(bash "$S" "$T/spec3.md" "$W")"

printf '## Mục tiêu\nabc\n' > "$T/spec4.md"
bash "$S" "$T/spec4.md" "$W" >/dev/null 2>&1; check "không có mục → exit 4" 4 "$?"

printf 'x\r\n## File được phép sửa/tạo\r\n- `a/b.js`\r\n' > "$T/spec5.md"
check "CRLF" 'write_file(/repo/a/b.js)' "$(bash "$S" "$T/spec5.md" "$W")"

mkdir -p "$T/wd/src/shared"
printf '## File/thư mục được phép sửa/tạo\n- `src/shared`\n- `src/new/`\n' > "$T/spec6.md"
check "thư mục có sẵn thiếu / được thêm /, thư mục mới giữ nguyên" "write_file($T/wd/src/shared/)
write_file($T/wd/src/new/)" "$(bash "$S" "$T/spec6.md" "$T/wd")"

exit $fail
