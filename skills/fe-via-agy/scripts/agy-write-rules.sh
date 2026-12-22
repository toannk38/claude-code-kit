#!/usr/bin/env bash
# agy-write-rules.sh <spec.md> <workdir>
# Đọc mục "File ... được phép sửa/tạo" trong spec, in mỗi dòng một rule write_file(<đường dẫn tuyệt đối>)
# để agy-run.sh cấp quyền ghi cho đúng các file/thư mục đó (agy headless chặn mọi write_file không có rule).
#
# Quy ước spec: mỗi dòng gạch đầu dòng trong mục đó, token `...` ĐẦU TIÊN là đường dẫn (tương đối với repo).
# - Đường dẫn có glob (* ? [) → lấy thư mục cha trước glob đầu tiên (agy không hỗ trợ glob; rule thư mục = tiền tố).
# - Bỏ (kèm cảnh báo stderr) đường dẫn chứa ".." hoặc tuyệt đối nằm ngoài workdir.
# Exit 0: in ≥1 rule | 4: không tìm thấy mục hoặc không có đường dẫn hợp lệ | 2: sai tham số
set -u
SPEC="${1:-}"; WD="${2:-}"
[ -f "$SPEC" ] && [ -n "$WD" ] || { echo "usage: agy-write-rules.sh <spec.md> <workdir>" >&2; exit 2; }
WD="${WD%/}"

n=0
while IFS= read -r p; do
  case "$p" in
    *..*) echo "agy-write-rules: bỏ '$p' (chứa ..)" >&2; continue ;;
  esac
  if [[ "$p" == /* ]]; then
    if [ "$p" != "$WD" ] && [[ "$p" != "$WD/"* ]]; then echo "agy-write-rules: bỏ '$p' (ngoài repo)" >&2; continue; fi
    abs="$p"
  else
    abs="$WD/${p#./}"
  fi
  if [[ "$abs" == *[\*\?\[]* ]]; then
    pre="${abs%%[\*\?\[]*}"      # phần trước glob đầu tiên
    abs="${pre%/*}/"             # thư mục cha
  fi
  [ -d "$abs" ] && abs="${abs%/}/"   # thư mục có sẵn nhưng spec quên dấu /
  echo "write_file($abs)"; n=$((n + 1))
done < <(
  tr -d '\r' < "$SPEC" | awk '
    /^#+[[:space:]]/ {
      l = tolower($0)
      insec = (l ~ /file/ && (l ~ /được phép/ || l ~ /cho phép/))
      next
    }
    insec && /^[[:space:]]*[-*+][[:space:]]/ {
      if (match($0, /`[^`]+`/)) print substr($0, RSTART + 1, RLENGTH - 2)
    }'
)
[ "$n" -gt 0 ] || { echo "agy-write-rules: spec không có mục 'File được phép sửa/tạo' với đường dẫn trong \`...\`" >&2; exit 4; }
exit 0
