# niri-send-workspaces: move the focused monitor's workspaces to the next
# monitor, on Mod+Ctrl+M (./niri.nix).
#
# For the moment a monitor is plugged in: everything is on the laptop's
# panel, and niri moves nothing over by itself except workspaces pinned to
# that monitor (`open-on-output`, which only the named ones can have, and
# only for one monitor). One press sends the lot across, a second press
# brings it back. Written 2026-12-09, the first day at a desk with a second
# monitor that niri.nix knew nothing about.
#
# niri has an action for one workspace (`move-workspace-to-monitor`) and
# none for all of them, hence a script.
#
# What moves: every workspace with a name or a window. The empty one niri
# keeps at the bottom of each monitor stays. They go to the top of the
# target in the order they had, above what it already holds, so comms and
# maxnix stay Mod+1 and Mod+2. niri by itself puts a moved workspace below
# the target's active one, which turned 1 2 3 4 into 3 4 2 1 when tried.
#
# "Next" is the next enabled output by connector name, wrapping around:
# with two monitors that is the other one, with three it is at least the
# same one every time. With one monitor there is nothing to do.

workspaces() { niri msg --json workspaces; }

act() { niri msg action "$@"; }

before=$(workspaces)
from=$(jq -r '.[] | select(.is_focused) | .output' <<<"$before")
focused=$(jq -r '.[] | select(.is_focused) | .id' <<<"$before")

# A disabled output is still listed, with `logical` null.
to=$(niri msg --json outputs | jq -r --arg from "$from" '
  [to_entries[] | select(.value.logical != null) | .key] | sort
  | .[(index($from) + 1) % length]')

if [ -z "$from" ] || [ "$to" = "$from" ]; then
  exit 0
fi

ids=$(jq -r --arg from "$from" '
  [.[] | select(.output == $from and (.name != null or .active_window_id != null))]
  | sort_by(.idx)[] | .id' <<<"$before")

# wait_for <id> <field> <value>: the reply to an action does not say it is
# done; wait until the workspace reports it (at most a second) before the
# next index is read.
wait_for() {
  for _ in $(seq 20); do
    [ "$(workspaces | jq -r --argjson id "$1" --arg field "$2" '.[] | select(.id == $id) | .[$field]')" = "$3" ] && break
    sleep 0.05
  done
}

place=0
for id in $ids; do
  # The action names a workspace by its index on the focused monitor, and
  # both change with every move: the indices close up, and the focus goes
  # along with a workspace that had it. So focus the source and look the
  # index up again each time.
  act focus-monitor "$from"
  idx=$(workspaces | jq -r --argjson id "$id" --arg from "$from" \
    '.[] | select(.id == $id and .output == $from) | .idx')
  [ -n "$idx" ] || continue
  act move-workspace-to-monitor --reference "$idx" "$to"
  wait_for "$id" output "$to"

  # Then to its place at the top of the target, by the same kind of index.
  place=$((place + 1))
  act focus-monitor "$to"
  idx=$(workspaces | jq -r --argjson id "$id" '.[] | select(.id == $id) | .idx')
  if [ "$idx" != "$place" ]; then
    act move-workspace-to-index --reference "$idx" "$place"
    wait_for "$id" idx "$place"
  fi
done

# Back to the workspace that had the focus, now on the other monitor. Only
# if it is not focused already: focusing the current workspace by index can
# mean "go to the previous one".
after=$(workspaces)
if [ "$(jq -r '.[] | select(.is_focused) | .id' <<<"$after")" != "$focused" ]; then
  idx=$(jq -r --argjson id "$focused" '.[] | select(.id == $id) | .idx' <<<"$after")
  act focus-monitor "$(jq -r --argjson id "$focused" '.[] | select(.id == $id) | .output' <<<"$after")"
  act focus-workspace "$idx"
fi
