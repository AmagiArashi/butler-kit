#!/bin/bash
# butler-inbox-watch.sh - the manager's background watch for new reports and requests.
# Replaces the Monitor tool, which expires every 30 minutes and wakes the manager each time just to be re-armed.
# The manager starts it with Bash run_in_background (see /boot):
#   bash <kit root>/core/tools/butler-inbox-watch.sh
# It checks reports/inbox/*.md and coordination/requests/*.md every 30 s (WATCH_EVERY=<seconds> to change) and exits
# - which wakes the manager once - only when a file appears that it has never reported, printing those names.
# Reports are batched, requests are not (every wake makes the manager re-read its whole context):
#   - a new request (coordination/requests) exits at the next check, together with any pending reports;
#   - when only reports are new, it keeps waiting until the oldest unreported report is N minutes old (file mtime), then
#     exits and lists all of them. N = interval_min in coordination/live/mgr-wake.cfg (default 10, 1..120; the same
#     setting the console wake uses). WATCH_BATCH_SEC=<seconds> overrides N (tests).
# Every file is reported once. Reported names are kept in coordination/live/manager-notified.txt, so a manager restart
# does not report them again, and a request left in place on purpose (waiting for the user) never wakes it again.
# The very first run (no list yet) records the files already there as a baseline instead of reporting them;
# /boot reports the pending counts anyway.
# Only one watch runs per kit: a newer one takes over and the older one exits quietly (no wake-up).
# Kit root = two levels above this file.
_D=${BASH_SOURCE[0]%/*}; [[ $_D == "${BASH_SOURCE[0]}" ]] && _D=.
ROOT=$(cd "$_D/../.." && pwd)
LIVE=$ROOT/coordination/live; LIST=$LIVE/manager-notified.txt; PIDF=$LIVE/manager-watch.pid
EVERY=${WATCH_EVERY:-30}
batch_sec() {   # report batching window in seconds: WATCH_BATCH_SEC, else interval_min from mgr-wake.cfg (default 10, 1..120)
  [[ ${WATCH_BATCH_SEC:-} =~ ^[0-9]+$ ]] && { echo "$WATCH_BATCH_SEC"; return; }
  local n=10 l
  if [[ -f $LIVE/mgr-wake.cfg ]]; then
    l=$(sed -n 's/^[[:space:]]*interval_min[[:space:]]*=[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$LIVE/mgr-wake.cfg" | tail -n 1 | tr -d '\r')
    [[ $l =~ ^[0-9]+$ ]] && n=$((10#$l))
  fi
  (( n < 1 )) && n=1; (( n > 120 )) && n=120
  echo $((n * 60))
}
mkdir -p "$LIVE"
echo $$ > "$PIDF"
shopt -s nullglob

scan() {   # prints "<folder>/<name>" for every .md now in the two folders (README and archived .DONE.md excluded)
  local f n
  for f in "$ROOT"/reports/inbox/*.md "$ROOT"/coordination/requests/*.md; do
    n=${f##*/}; [[ $n == README.md || $n == *.DONE.md ]] && continue
    f=${f#"$ROOT"/}; echo "$f"
  done
}

declare -A seen
if [[ -f $LIST ]]; then
  while IFS= read -r l; do [[ -n $l ]] && seen[$l]=1; done < "$LIST"
else
  scan > "$LIST"   # first run: baseline
  while IFS= read -r l; do [[ -n $l ]] && seen[$l]=1; done < "$LIST"
fi

while :; do
  [[ $(cat "$PIDF" 2>/dev/null) == "$$" ]] || exit 0   # a newer watch took over
  new=()
  while IFS= read -r f; do [[ -z ${seen[$f]} ]] && new+=("$f"); done < <(scan)
  if (( ${#new[@]} )); then
    due=0; oldest=0
    for f in "${new[@]}"; do   # a request is never batched; reports wait until the oldest one is old enough
      if [[ $f == coordination/* ]]; then due=1; break; fi
      m=$(stat -c %Y "$ROOT/$f" 2>/dev/null) || continue
      (( oldest == 0 || m < oldest )) && oldest=$m
    done
    if (( ! due )); then
      if (( oldest == 0 )) || (( $(date +%s) - oldest >= $(batch_sec) )); then due=1; fi   # unreadable mtime: do not hold it back
    fi
  else due=0
  fi
  if (( due )); then
    # keep the list short: names whose files are gone (processed / archived) are dropped, the new ones are added
    cur=$(scan); keep=()
    for k in "${!seen[@]}"; do [[ $'\n'$cur$'\n' == *$'\n'$k$'\n'* ]] && keep+=("$k"); done
    printf '%s\n' "${keep[@]}" "${new[@]}" | sed '/^$/d' > "$LIST.tmp" && mv -f "$LIST.tmp" "$LIST"
    rm -f "$PIDF"
    echo "新檔 ${#new[@]} 份(每份只提醒這一次):"
    printf '  %s\n' "${new[@]}"
    echo "報告用 /process-reports,request 用 /reply-request。處理完再用 run_in_background 啟動一次本監看。"
    exit 0
  fi
  sleep "$EVERY"
done
