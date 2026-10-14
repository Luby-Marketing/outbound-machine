#!/usr/bin/env bash
# uso: rodada.sh <pasta> "<turno 1>" ["<turno 2>" ...]
set -u
pasta="$1"; shift
cd "$pasta" || exit 1
PLUG="C:/dev/Tasks/outbound_machine/plugins/outbound-campaigns"
ALLOW=(--allowedTools "mcp__supabase__execute_sql" "mcp__claude_ai_Supabase__execute_sql" "Skill" "ToolSearch" "Read" "Write" "Edit" "Glob" "Grep" "Bash" "PowerShell" "TodoWrite")
DENY=(--disallowedTools "Artifact" "mcp__claude_ai_Supabase__apply_migration" "mcp__claude_ai_Supabase__deploy_edge_function" "mcp__supabase__apply_migration" "mcp__supabase__deploy_edge_function" "WebFetch" "WebSearch")
sid=""; i=0
for t in "$@"; do
  i=$((i+1))
  if [ -z "$sid" ]; then
    claude -p "$t" --plugin-dir "$PLUG" --output-format json --max-budget-usd 6 "${ALLOW[@]}" "${DENY[@]}" > "turno$i.json" 2> "turno$i.err"
  else
    claude -p "$t" --resume "$sid" --plugin-dir "$PLUG" --output-format json --max-budget-usd 6 "${ALLOW[@]}" "${DENY[@]}" > "turno$i.json" 2> "turno$i.err"
  fi
  sid=$(node -e "try{console.log(JSON.parse(require('fs').readFileSync('turno$i.json','utf8')).session_id||'')}catch(e){console.log('')}")
  echo "turno $i fim $(date +%H:%M:%S) sid=$sid" >> rodada.log
  [ -z "$sid" ] && { echo "sem session_id no turno $i" >> rodada.log; exit 2; }
done
echo FIM >> rodada.log
