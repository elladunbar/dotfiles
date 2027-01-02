#!/usr/bin/env bash
# Report on the latest Skyrim session: plugin errors, and load if it's running.
# Read-only; takes about 20 seconds while the game is running.
docs="$HOME/.local/share/Steam/steamapps/compatdata/489830/pfx/drive_c/users/steamuser/Documents/My Games/Skyrim Special Edition"
cd "$docs/SKSE" || exit 1

echo "== plugins ($(date -r skse64.log '+session log from %F %T'))"
grep -m1 -i 'runtime' skse64.log # in hex: 01070680 is 1.7.104
echo "$(grep -c 'loaded correctly' skse64.log) loaded correctly"
grep -E "couldn't|disabled|fatal|incompatible" skse64.log
grep -HiE '\[(critical|error|E|C)\]|fatal' -- *.log | cut -c1-220 | head -n 20
echo "== crashes and stalls"
find . -iname 'crash-*' -newermt '-1 day' | sort | tail -n 5
grep -i 'thread stalled' CrashLogger.log | cut -c1-180
echo "== display"
grep -a 'iSize' "$docs/SkyrimPrefs.ini" | tr -d '\r'
echo "streaming-mode: $(systemctl is-active streaming-mode.service)"

pid=$(pgrep -f '[S]kyrimSE\.exe' | while read -r p; do
  echo "$(awk '/VmRSS/{print $2}' "/proc/$p/status") $p"
done | sort -n | tail -n 1 | cut -d' ' -f2)
[[ -n $pid ]] || { echo "game not running"; exit 0; }

echo "== memory"
grep -E 'VmHWM|VmRSS|VmSwap' "/proc/$pid/status"
systemctl --user list-units --plain --no-legend 'app-steam-app489830*' | cut -d' ' -f1 |
  xargs -r systemctl --user show -p MemoryPeak,MemorySwapPeak |
  awk -F= '$2 ~ /^[0-9]+$/ {printf "%s %.2f GiB\n", $1, $2 / 2^30}'
free -m
echo "== load (ignore vmstat's first line)"
timeout 17 nvidia-smi --query-gpu=memory.used,utilization.gpu,utilization.encoder,temperature.gpu --format=csv,noheader -l 4 &
vmstat 4 5
wait
exit 0
