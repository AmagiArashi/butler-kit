#!/bin/bash
# butler-statusline.sh - Claude Code statusLine for PM manager/worker windows.
# PURE BASH BUILTINS ONLY: on this machine every fork costs 0.6-1.4 s (MSYS + AV), so no grep/sed/date/mv.
# Reads the statusLine JSON on stdin, prints ONE line, and writes the heartbeat file
#   {PM}/coordination/live/<session_id>.usage   ({PM} = kit root, derived below)
# settings.json (Git Bash runs the command, so `source` avoids a second bash process):
#   "statusLine": {"type":"command","command":". /c/<kit root>/core/tools/butler-statusline.sh","refreshInterval":30}
# Kit root = two levels above this file (<root>/core/tools/butler-statusline.sh), taken from BASH_SOURCE so the hook works
# wherever the kit is copied (settings.json sources it: ". <root>/core/tools/butler-statusline.sh"). Pure bash, no fork.
_PMD=${BASH_SOURCE[0]%/*}; [[ $_PMD == "${BASH_SOURCE[0]}" ]] && _PMD=.
case $_PMD in */core/tools) PM=${_PMD%/core/tools} ;; core/tools) PM=. ;; *) PM=$_PMD/../.. ;; esac
PMW=$PM; [[ $PMW =~ ^/([a-zA-Z])/(.*)$ ]] && PMW="${BASH_REMATCH[1]^^}:/${BASH_REMATCH[2]}"   # C:/... form for messages / powershell
[[ $1 == --print-root ]] && { printf '%s\n%s\n' "$PM" "$PMW"; exit 0; }
LIVE=$PM/coordination/live
IFS= read -r -d '' IN; IN=${IN//$'\n'/ }; IN=${IN//$'\r'/}

# jstr KEY VAR: first "KEY":"value" (pattern kept in a variable so [^"] has no backslash)
jstr() { local re='"'"$1"'":"([^"]*)"'; if [[ $IN =~ $re ]]; then printf -v "$2" '%s' "${BASH_REMATCH[1]}"; else printf -v "$2" ''; fi; }
# jnum MARKER KEY VAR: numeric "KEY":N inside the "MARKER":{...} object only ( a fresh session has
#   "context_window":{"used_percentage":null}, and searching past the object picked up the 5h rate-limit figure as ctx)
# Claude Code 2.1.33x puts a nested "current_usage":{...} object BEFORE "used_percentage" inside "context_window"; cutting at
#   the first } lost the figure and ctx_pct stayed empty in every window. jobj walks brace to brace (depth count) to the object's own end.
jobj() { local rest=${IN#*\"$1\":} d=0 seg ch; OBJ=''; [[ $rest == "$IN" || ${rest:0:1} != '{' ]] && return 0
  while [[ -n $rest ]]; do
    seg=${rest%%[\{\}]*}; OBJ+=$seg; rest=${rest:${#seg}}; [[ -z $rest ]] && break
    ch=${rest:0:1}; OBJ+=$ch; rest=${rest:1}
    if [[ $ch == '{' ]]; then ((d++)); else ((d--)); ((d == 0)) && break; fi
  done; return 0; }
jnum() { local re='"'"$2"'":([0-9.]+)'; printf -v "$3" ''; jobj "$1"; [[ -n $OBJ && $OBJ =~ $re ]] && printf -v "$3" '%s' "${BASH_REMATCH[1]}"; return 0; }

jstr session_id SID; [[ -z $SID ]] && { echo "PM statusline: no session_id"; exit 0; }
jstr session_name NAME
jstr display_name MODEL
jstr current_dir CWD; [[ -z $CWD ]] && jstr cwd CWD
jnum context_window used_percentage CTX; CTX=${CTX%%.*}
jnum cost total_cost_usd COST
jnum five_hour used_percentage RL5; RL5=${RL5%%.*}
jnum seven_day used_percentage RL7; RL7=${RL7%%.*}
# reset epochs if the JSON carries them (resets_at); empty otherwise
jnum five_hour resets_at RL5R; RL5R=${RL5R%%.*}
jnum seven_day resets_at RL7R; RL7R=${RL7R%%.*}

# project from cwd (JSON has doubled backslashes): the kit folder = PM; else a dir listed in personal/projects.csv
# (project,name,dir); else the last path segment.
PROJECT='?'
CWDN=${CWD//\\\\//}; CWDN=${CWDN//\\//}; CWDN=${CWDN%/}
if [[ -n $CWDN && ( ${CWDN,,} == "${PMW,,}" || ${CWDN,,} == "${PMW,,}/"* ) ]]; then PROJECT=PM
elif [[ -f $PM/personal/projects.csv ]]; then
  while IFS=, read -r P_ID P_NAME P_DIR || [[ -n $P_ID ]]; do P_DIR=${P_DIR%$'\r'}; P_DIR=${P_DIR//\\//}; P_DIR=${P_DIR%/}
    [[ -z $P_DIR || -z $P_ID ]] && continue
    if [[ ${CWDN,,} == "${P_DIR,,}" || ${CWDN,,} == "${P_DIR,,}/"* ]]; then PROJECT=$P_ID; break; fi
  done < "$PM/personal/projects.csv"
fi
if [[ $PROJECT == '?' ]]; then re='([^/"]+)/*$'; [[ $CWDN =~ $re ]] && PROJECT=${BASH_REMATCH[1]}; fi
# task from session name; the manager window's task id = manager_name in personal/butler.cfg (pure bash, no fork)
MGRNAME='管家'
if [[ -f $PM/personal/butler.cfg ]]; then
  while IFS='=' read -r CK CV || [[ -n $CK ]]; do CK=${CK//[[:space:]]/}; CV=${CV%$'\r'}; [[ $CK == manager_name && -n $CV ]] && MGRNAME=$CV; done < "$PM/personal/butler.cfg"
fi
if [[ $NAME =~ ^T-[A-Za-z0-9]+ ]]; then TASK=${BASH_REMATCH[0]}
elif [[ $PROJECT == PM ]]; then TASK=$MGRNAME
elif [[ -n $NAME ]]; then TASK=$NAME
else TASK=${SID:0:8}; fi

# heartbeat file
[[ -d $LIVE ]] || mkdir -p "$LIVE"
NOW=$EPOCHSECONDS
# cfg = this window's config dir (CLAUDE_CONFIG_DIR; empty = default folder). The rl_* figures belong to the login of THAT dir, so
#   butler-usage / butler-live tell a protected single-window login (<special_root>/<name>) by it, not by task name.
printf 'name=%s\ntask=%s\nproject=%s\nmodel=%s\nctx_pct=%s\ncost_usd=%s\nrl_5h=%s\nrl_7d=%s\nrl_5h_reset=%s\nrl_7d_reset=%s\ncwd=%s\nupdated_at=%s\ncfg=%s\n' \
  "$NAME" "$TASK" "$PROJECT" "$MODEL" "$CTX" "$COST" "$RL5" "$RL7" "$RL5R" "$RL7R" "$CWD" "$NOW" "$CLAUDE_CONFIG_DIR" > "$LIVE/$SID.usage"

# state written by butler-hook.sh
STATE='?'
if [[ -f $LIVE/$SID.state ]]; then while IFS== read -r k v; do [[ $k == state ]] && STATE=$v; done < "$LIVE/$SID.state"; fi
# last codex result from events
CODEX=''
if [[ -f $LIVE/$SID.events ]]; then
  while IFS= read -r l; do [[ $l == *'|mcp|'*'|codex|'* ]] && CODEX=$l; done < "$LIVE/$SID.events"
  if [[ -n $CODEX ]]; then
    ce=${CODEX%%|*}; rest=${CODEX#*|mcp|}; cr=${rest%%|*}
    printf -v ct '%(%H:%M)T' "$ce"; CODEX="codex $cr $ct"
  fi
fi
# worker beacon: last line of coordination/status/<task>.status.md
BEACON=''
if [[ $TASK =~ ^T-[0-9]+$ && -f $PM/coordination/status/$TASK.status.md ]]; then
  while IFS= read -r l || [[ -n $l ]]; do [[ -n $l ]] && BEACON=$l; done < "$PM/coordination/status/$TASK.status.md"
  BEACON=${BEACON#- }; re='^[0-9-]+ [0-9:]+ *(.*)$'; [[ $BEACON =~ $re ]] && BEACON=${BASH_REMATCH[1]}
  BEACON=${BEACON:0:60}
fi
# pending notes from the control panel (delivered to the model on the next prompt by butler-hook.sh)
NOTES=0
if [[ -s $LIVE/$SID.note ]]; then while IFS= read -r l || [[ -n $l ]]; do [[ -n $l ]] && NOTES=$((NOTES+1)); done < "$LIVE/$SID.note"; fi

# colors
R=$'\e[0m'; DIM=$'\e[2m'; ORANGE=$'\e[33m'; GREEN=$'\e[32m'; YEL=$'\e[93m'; RED=$'\e[91m'; BLUE=$'\e[94m'
col() { local v=$1; C=''; [[ -z $v ]] && return; if (( v >= 85 )); then C=$RED; elif (( v >= 60 )); then C=$YEL; else C=$GREEN; fi; }
case $STATE in busy) SC=$BLUE;; waiting) SC=$YEL;; closed) SC=$RED;; *) SC=$DIM;; esac
SEP="${DIM} │ ${R}"

OUT="${ORANGE}${TASK}${R}${SEP}${PROJECT}${SEP}${MODEL:-?}"
(( NOTES > 0 )) && OUT="$OUT${SEP}${YEL}📨 控制台留言 ${NOTES}(送出下一句即帶入)${R}"
if [[ -n $CTX ]]; then col "$CTX"; OUT="$OUT${SEP}ctx ${C}${CTX}%${R}"; fi
if [[ -n $COST ]]; then printf -v cs '%.2f' "$COST" 2>/dev/null || cs=$COST; OUT="$OUT${SEP}\$$cs"; fi
if [[ -n $RL5 || -n $RL7 ]]; then col "$RL5"; c5=$C; col "$RL7"; c7=$C; OUT="$OUT${SEP}5h ${c5}${RL5:-?}%${R} 7d ${c7}${RL7:-?}%${R}"; fi
[[ -n $CODEX ]] && OUT="$OUT${SEP}${CODEX}"
OUT="$OUT${SEP}${SC}${STATE}${R}"
[[ -n $BEACON ]] && OUT="$OUT${SEP}${DIM}${BEACON}${R}"
printf '%s\n' "$OUT"
