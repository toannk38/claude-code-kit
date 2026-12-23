#!/usr/bin/env bash
# agy-allow-hint.sh <agy-stream.jsonl>
# Reads agy's stream-json output, finds blocked shell commands (no match in permissions.allow) and prints the command that grants them.
# Exit 0: some commands were blocked (AGY_DENIED + AGY_ALLOW_CMD printed) | 1: none | 2: bad arguments
# Optional variable: AGY_SETTINGS (default ~/.gemini/antigravity-cli/settings.json)
set -u
J="${1:-}"
SETTINGS="${AGY_SETTINGS:-$HOME/.gemini/antigravity-cli/settings.json}"
[ -n "$J" ] && [ -f "$J" ] || { echo "usage: agy-allow-hint.sh <stream.jsonl>" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "AGY_DENIED: (jq is needed to read the agy log)"; exit 1; }

# Prefixes currently allowed, e.g. "git status", "find".
mapfile -t ALLOWED < <(jq -r '.permissions.allow[]? | select(startswith("command(")) | sub("^command\\("; "") | sub("\\)$"; "")' "$SETTINGS" 2>/dev/null)
DENIED_N=$(jq -r 'select(.event=="result") | (.result.denied_actions // []) | length' "$J" 2>/dev/null | tail -n1)
[ "${DENIED_N:-0}" -gt 0 ] || exit 1   # agy reported nothing blocked
# Every shell command agy called (a blocked one may have state DONE or ERROR); allowed commands are filtered out below.
mapfile -t CMDS < <(jq -r 'select(.event=="step_update" and .step_update.tool_name=="run_command") | .step_update.tool_info.parameters.CommandLine // empty' "$J" 2>/dev/null | awk '!seen[$0]++')

is_allowed() { # $1 = one command segment
  local seg="$1" a
  for a in "${ALLOWED[@]}"; do
    a="${a%% }"
    [ -n "$a" ] || continue
    if [ "$seg" = "$a" ] || [[ "$seg" == "$a "* ]]; then return 0; fi
  done
  return 1
}
rule_for() { # the prefix to allow for one command segment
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
  [ "${#need[@]}" -gt 0 ] || continue   # every segment is allowed: the command failed for another reason, it was not blocked
  LINES+=("  - $c  →  needs: $(printf 'command(%s) ' "${need[@]}")")
  RULES+=("${need[@]}")
done

if [ "${#RULES[@]}" -eq 0 ]; then
  if [ "${#CMDS[@]}" -gt 0 ]; then
    echo "AGY_DENIED: agy had ${DENIED_N} action(s) blocked; the shell commands it called now all match permissions.allow (possibly just added): run agy again."
    printf '  - %s\n' "${CMDS[@]}"
    exit 0
  else
    echo "AGY_DENIED: agy had ${DENIED_N} action(s) blocked but the log does not name the command. Grant it manually:"
    echo "AGY_ALLOW_CMD: f=$SETTINGS; cp \"\$f\" \"\$f.bak-\$(date +%Y%m%d-%H%M%S)\" && jq '.permissions.allow += [\"command(<command>)\"] | .permissions.allow |= unique' \"\$f\" > \"\$f.tmp\" && mv \"\$f.tmp\" \"\$f\""
    exit 0
  fi
  exit 1
fi

mapfile -t RULES < <(printf '%s\n' "${RULES[@]}" | awk '!seen[$0]++')
echo "AGY_DENIED: agy had shell commands blocked (not in permissions.allow of $SETTINGS):"
printf '%s\n' "${LINES[@]}"
for r in "${RULES[@]}"; do
  if [[ "$r" =~ $RISKY_RE ]]; then echo "  ⚠ command($r) can modify/delete data or run arbitrary commands: think before allowing it."; fi
done
JSON="$(printf '%s\n' "${RULES[@]}" | jq -R 'select(length>0) | "command(" + . + ")"' | jq -sc .)"
echo "AGY_ALLOW_CMD (send to the user to run; it backs up settings before editing):"
echo "f=$SETTINGS; cp \"\$f\" \"\$f.bak-\$(date +%Y%m%d-%H%M%S)\" && jq '.permissions.allow += $JSON | .permissions.allow |= unique' \"\$f\" > \"\$f.tmp\" && mv \"\$f.tmp\" \"\$f\""
exit 0
