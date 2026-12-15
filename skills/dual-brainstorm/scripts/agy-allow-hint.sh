#!/usr/bin/env bash
# agy-allow-hint.sh <agy-stream.jsonl>
# Đọc output stream-json của agy, tìm lệnh shell bị chặn (không khớp permissions.allow) và in lệnh thêm quyền.
# Exit 0: có lệnh bị chặn (đã in AGY_DENIED + AGY_ALLOW_CMD) | 1: không có | 2: sai tham số
# Biến tuỳ chọn: AGY_SETTINGS (mặc định ~/.gemini/antigravity-cli/settings.json)
set -u
J="${1:-}"
SETTINGS="${AGY_SETTINGS:-$HOME/.gemini/antigravity-cli/settings.json}"
[ -n "$J" ] && [ -f "$J" ] || { echo "usage: agy-allow-hint.sh <stream.jsonl>" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "AGY_DENIED: (cần jq để đọc log agy)"; exit 1; }

# Các tiền tố đang được phép, vd "git status", "find".
mapfile -t ALLOWED < <(jq -r '.permissions.allow[]? | select(startswith("command(")) | sub("^command\\("; "") | sub("\\)$"; "")' "$SETTINGS" 2>/dev/null)
DENIED_N=$(jq -r 'select(.event=="result") | (.result.denied_actions // []) | length' "$J" 2>/dev/null | tail -n1)
[ "${DENIED_N:-0}" -gt 0 ] || exit 1   # agy không báo bị chặn gì
# Mọi lệnh shell agy đã gọi (bị chặn có thể mang state DONE hoặc ERROR); lệnh đã được phép sẽ bị lọc ra bên dưới.
mapfile -t CMDS < <(jq -r 'select(.event=="step_update" and .step_update.tool_name=="run_command") | .step_update.tool_info.parameters.CommandLine // empty' "$J" 2>/dev/null | awk '!seen[$0]++')

is_allowed() { # $1 = một đoạn lệnh
  local seg="$1" a
  for a in "${ALLOWED[@]}"; do
    a="${a%% }"
    [ -n "$a" ] || continue
    if [ "$seg" = "$a" ] || [[ "$seg" == "$a "* ]]; then return 0; fi
  done
  return 1
}
rule_for() { # tiền tố nên cho phép cho một đoạn lệnh
  local w1 w2 w3
  read -r w1 w2 w3 _ <<< "$1"
  case "$w1" in
    npm) if [ "$w2" = run ]; then echo "$w1 $w2 $w3"; else echo "$w1 $w2"; fi ;;
    git|npx|docker|yarn|pnpm|uv|cargo|go|bun) if [ "$w1 $w2" = "docker compose" ]; then echo "docker compose $w3"; else echo "$w1 $w2"; fi ;;
    *) echo "$w1" ;;
  esac
}
RISKY_RE='^(rm|mv|cp|chmod|chown|sudo|su|curl|wget|bash|sh|zsh|xargs|awk|python|python3|node|tee|dd|kill|pkill|git (push|reset|checkout|clean|stash|commit|rebase))( |$)'

RULES=(); LINES=()
for c in "${CMDS[@]}"; do
  need=()
  while IFS= read -r seg; do
    seg="$(printf '%s' "$seg" | sed -E 's/^[[:space:]]*\(?[[:space:]]*//; s/[[:space:]]*\)?[[:space:]]*$//; s/^([A-Za-z_][A-Za-z0-9_]*=[^ ]* +)+//')"
    [ -n "$seg" ] || continue
    is_allowed "$seg" && continue
    r="$(rule_for "$seg")"
    [ -n "$r" ] || continue
    need+=("$r")
  done < <(printf '%s\n' "$c" | sed -E 's/(\|\||&&|;|\|)/\n/g')
  [ "${#need[@]}" -gt 0 ] || continue   # mọi đoạn đều được phép: lệnh lỗi vì lý do khác, không phải bị chặn
  LINES+=("  - $c  →  cần: $(printf 'command(%s) ' "${need[@]}")")
  RULES+=("${need[@]}")
done

if [ "${#RULES[@]}" -eq 0 ]; then
  if [ "${#CMDS[@]}" -gt 0 ]; then
    echo "AGY_DENIED: agy bị chặn ${DENIED_N} hành động; các lệnh shell nó đã gọi nay đều khớp permissions.allow (có thể vừa được thêm): chạy lại agy."
    printf '  - %s\n' "${CMDS[@]}"
    exit 0
  else
    echo "AGY_DENIED: agy bị chặn ${DENIED_N} hành động nhưng log không ghi rõ lệnh. Thêm quyền thủ công:"
    echo "AGY_ALLOW_CMD: f=$SETTINGS; cp \"\$f\" \"\$f.bak-\$(date +%Y%m%d-%H%M%S)\" && jq '.permissions.allow += [\"command(<lệnh>)\"] | .permissions.allow |= unique' \"\$f\" > \"\$f.tmp\" && mv \"\$f.tmp\" \"\$f\""
    exit 0
  fi
  exit 1
fi

mapfile -t RULES < <(printf '%s\n' "${RULES[@]}" | awk '!seen[$0]++')
echo "AGY_DENIED: agy bị chặn lệnh shell (không có trong permissions.allow của $SETTINGS):"
printf '%s\n' "${LINES[@]}"
for r in "${RULES[@]}"; do
  if [[ "$r" =~ $RISKY_RE ]]; then echo "  ⚠ command($r) có thể sửa/xoá dữ liệu hoặc chạy lệnh tuỳ ý: cân nhắc trước khi cho phép."; fi
done
JSON="$(printf '%s\n' "${RULES[@]}" | jq -R 'select(length>0) | "command(" + . + ")"' | jq -sc .)"
echo "AGY_ALLOW_CMD (gửi user chạy; tự sao lưu settings trước khi sửa):"
echo "f=$SETTINGS; cp \"\$f\" \"\$f.bak-\$(date +%Y%m%d-%H%M%S)\" && jq '.permissions.allow += $JSON | .permissions.allow |= unique' \"\$f\" > \"\$f.tmp\" && mv \"\$f.tmp\" \"\$f\""
exit 0
