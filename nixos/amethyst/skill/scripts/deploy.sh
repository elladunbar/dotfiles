#!/usr/bin/env bash
# Sort, deploy and verify a Skyrim profile. Usage: deploy.sh [PROFILE]
set -euo pipefail
profile=${1:-vanilla-plus}
root="$HOME/Games/Amethyst/Skyrim Special Edition/profiles/$profile"
deployed="$HOME/.local/share/Steam/steamapps/compatdata/489830/pfx/drive_c/users/steamuser/AppData/Local/Skyrim Special Edition/plugins.txt"
params=$(jq -nc --arg p "$profile" '{game:"skyrim_se",profile:$p}')

[[ -d $root ]] || { echo "no such profile: $profile" >&2; exit 2; }
if pgrep -f '[S]kyrimSE\.exe' >/dev/null; then
  echo "Skyrim is running; not touching anything" >&2
  exit 3
fi
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
rpc() {
  amethyst-rpc "$@" 2>"$work/log" || { tail -n 15 "$work/log" >&2; cat "$work/out" >&2; exit 1; }
}

# a sort that thinks nothing changed doesn't write plugins.txt, so first put a
# plugin somewhere wrong
last=$(sed -n 's/^\*//p' "$root/plugins.txt" | tr -d '\r' | tail -n 1)
if [[ $last != SkyUI_SE.esp ]]; then
  jq -c --arg l "$last" '.+{plugins:["SkyUI_SE.esp"],position:{after:$l}}' <<<"$params" |
    rpc plugins.move.start - >"$work/out"
fi
rpc plugins.sort.start "$params" >"$work/out"
jq -r '.warnings[]? | "sort warning: \(.)"' "$work/out"
jq -r '.order[]' "$work/out" | tr -d '\r' >"$work/order"

rpc plugins.list.start "$params" >"$work/out"
jq -r '.plugins[] | select((.warnings | [.[]] | add | length) > 0) | "MASTER PROBLEM \(.name): \(.warnings)"' "$work/out"
jq -r '.plugins[] | .name as $n | .loot.messages[]? | select(.type != "say") | "LOOT \(.type) \($n): \(.text)"' "$work/out"

rpc deploy.start "$params" >"$work/out"
grep -E 'deploy complete|rror' "$work/log" || true

# the game's own plugins.txt leaves out the official plugins
sed -n 's/^\*//p' "$deployed" | tr -d '\r' >"$work/deployed"
if diff <(grep -Fxf "$work/deployed" "$work/order") "$work/deployed"; then
  echo "load order matches LOOT ($(wc -l <"$work/deployed") plugins)"
else
  echo "LOAD ORDER DIFFERS FROM LOOT" >&2
  exit 1
fi

python3 -I - "$root" <<'PY'
import collections, os, sys
root = sys.argv[1]
mods = os.path.join(root, "..", "..", "mods")
view = os.path.join(root, ".amethyst-vfs", "view", "Data")
def files(top):
    for folder, _, names in os.walk(top):
        for name in names:
            path = os.path.join(folder, name)
            yield os.path.relpath(path, top).lower(), os.stat(path).st_ino
live = dict(files(view))
owners = collections.defaultdict(list)
for line in open(os.path.join(root, "modlist.txt")):
    if line.startswith("+"):
        mod = line[1:].strip()
        for path, inode in files(os.path.join(mods, mod)):
            if path in live:
                owners[path].append((mod, inode))
shared = {p: v for p, v in owners.items() if len(v) > 1}
wrong = [p for p, v in shared.items() if v[0][1] != live[p]]
print(f"{len(shared)} files are in more than one mod, {len(wrong)} with an unexpected winner")
for (winner, *losers), n in collections.Counter(tuple(m for m, _ in v) for v in shared.values()).most_common(15):
    print(f"  {n}: {winner} over {', '.join(losers)}")
for path in wrong[:10]:
    print("  UNEXPECTED", path)
sys.exit(bool(wrong))
PY
