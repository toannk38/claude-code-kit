#!/usr/bin/env bash
# agy-write-rules.sh <spec.md> <workdir>
# Reads the "Files/folders allowed to edit/create" section of the spec and prints one write_file(<absolute path>) rule
# per line, so agy-run.sh grants write access to exactly those files/folders (headless agy blocks any write_file without a rule).
#
# Spec convention: on each bullet line in that section, the FIRST `...` token is the path (relative to the repo).
# - A path with a glob (* ? [) → the parent directory before the first glob (agy has no glob support; a directory rule = prefix).
# - Skipped (with a warning on stderr): paths containing ".." and absolute paths outside the workdir.
# Exit 0: printed ≥1 rule | 4: section not found or no valid path | 2: bad arguments
set -u
SPEC="${1:-}"; WD="${2:-}"
[ -f "$SPEC" ] && [ -n "$WD" ] || { echo "usage: agy-write-rules.sh <spec.md> <workdir>" >&2; exit 2; }
WD="${WD%/}"

n=0
while IFS= read -r p; do
  case "$p" in
    *..*) echo "agy-write-rules: skipping '$p' (contains ..)" >&2; continue ;;
  esac
  if [[ "$p" == /* ]]; then
    if [ "$p" != "$WD" ] && [[ "$p" != "$WD/"* ]]; then echo "agy-write-rules: skipping '$p' (outside the repo)" >&2; continue; fi
    abs="$p"
  else
    abs="$WD/${p#./}"
  fi
  if [[ "$abs" == *[\*\?\[]* ]]; then
    pre="${abs%%[\*\?\[]*}"      # the part before the first glob
    abs="${pre%/*}/"             # parent directory
  fi
  [ -d "$abs" ] && abs="${abs%/}/"   # existing directory whose trailing / is missing in the spec
  echo "write_file($abs)"; n=$((n + 1))
done < <(
  tr -d '\r' < "$SPEC" | awk '
    /^#+[[:space:]]/ {
      l = tolower($0)
      insec = (l ~ /file/ && l ~ /allowed|được phép|cho phép/ && l !~ /not allowed|disallowed|không (được|cho) phép/)   # Vietnamese headings are accepted too
      next
    }
    insec && /^[[:space:]]*[-*+][[:space:]]/ {
      if (match($0, /`[^`]+`/)) print substr($0, RSTART + 1, RLENGTH - 2)
    }'
)
[ "$n" -gt 0 ] || { echo "agy-write-rules: the spec has no 'Files/folders allowed to edit/create' section with paths in \`...\`" >&2; exit 4; }
exit 0
