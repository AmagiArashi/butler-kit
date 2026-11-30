#!/bin/bash
# butler-inbox-watch.sh - the manager's background watch for new reports and requests.
# Replaces the Monitor tool, which expires every 30 minutes and wakes the manager each time just to be re-armed.
# The manager starts it with Bash run_in_background (see /boot):
#   bash <kit root>/core/tools/butler-inbox-watch.sh
# It checks reports/inbox/*.md and coordination/requests/*.md every 30 s (WATCH_EVERY=<seconds> to change) and exits
# - which wakes the manager once - only when a file appears that it has never reported, printing those names.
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
