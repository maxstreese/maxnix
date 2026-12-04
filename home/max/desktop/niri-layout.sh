# niri-layout <comms|maxnix>: fill a named workspace with its windows.
#
# The workspaces themselves are declared in ./niri.nix and always exist; this
# puts the windows on one, on Mod+Shift+<its number>. A script and not window
# rules, because a rule places by application, and Firefox and ghostty have
# windows on other workspaces too: nothing about "the Gmail window" or "the
# terminal with Claude in it" is visible to a rule when the window opens.
#
# Everything goes through `niri msg`. `repo` (the clone) and `grafana_port`
# are set by the wrapper in ./niri.nix.

usage() {
  echo "usage: niri-layout <comms|maxnix>" >&2
  exit 64
}

windows() { niri msg --json windows; }

act() { niri msg action "$@"; }

workspace_id() {
  niri msg --json workspaces | jq -r --arg name "$1" '.[] | select(.name == $name) | .id'
}

# open <app-id> <command…>: run the command and print the id of the window
# it brings up. An application takes its time to map a window (20 ms for a
# ghostty window from the running service, tens of seconds for a cold
# Slack), and until it has there is nothing to place: so note which windows
# exist, spawn, and wait for one of that application that was not there.
#
# Spawned through niri and not from here, so the window lands in its own
# scope like everything else niri starts (see ./niri.nix).
#
# A cold Firefox restores its last session and may map several windows; the
# first one seen is taken, which can then be a restored one and not the one
# asked for. Not handled: with Firefox running, as it nearly always is, the
# new window is the only new one.
open() {
  local app=$1 before new
  shift
  before=$(windows | jq -c '[.[].id]')
  act spawn -- "$@"
  for _ in $(seq 1 120); do
    new=$(windows | jq -r --arg app "$app" --argjson before "$before" \
      '[.[] | select(.app_id == $app and (.id as $id | $before | index($id) | not))][0].id // empty')
    if [ -n "$new" ]; then
      echo "$new"
      return
    fi
    sleep 0.5
  done
  echo "niri-layout: no $app window within 60 s of: $*" >&2
  exit 1
}

# Go to the workspace; if it already holds windows, that is all. Pressing
# the key a second time must not stack a second set on top of the first.
enter() {
  local id
  id=$(workspace_id "$1")
  if [ -z "$id" ]; then
    echo "niri-layout: niri has no workspace named $1" >&2
    exit 1
  fi
  act focus-workspace "$1"
  if windows | jq -e --argjson ws "$id" 'any(.[]; .workspace_id == $ws)' >/dev/null; then
    exit 0
  fi
}

place() {
  local workspace=$1 id
  shift
  for id in "$@"; do
    act move-window-to-workspace --window-id "$id" --focus false "$workspace"
  done
}

# Gmail on the left, Slack on the right, half the screen each.
comms() {
  local mail slack
  enter comms

  mail=$(open firefox firefox --new-window https://mail.google.com)

  # Slack is one instance with one window: move it if it is up, start it if
  # not.
  slack=$(windows | jq -r '[.[] | select(.app_id == "slack")][0].id // empty')
  if [ -z "$slack" ]; then
    slack=$(open slack slack)
  fi

  place comms "$mail" "$slack"

  # Where a new column lands depends on what had focus, so the order is
  # stated, not assumed.
  act focus-window --id "$mail"
  act move-column-to-first
  act set-window-width --id "$mail" "50%"
  act set-window-width --id "$slack" "50%"
}

# Left half: a terminal in the clone, resuming Claude Code. Right half: a
# plain terminal in the clone on top (a third of the height) and the local
# Grafana below it.
maxnix() {
  local claude terminal grafana transcripts resume pid
  enter maxnix

  # --continue picks up the newest conversation in the directory. Not when
  # there is none yet (a fresh machine): it would exit instead of starting.
  # And not while a Claude Code is already running in the clone, which is
  # most likely that very conversation: two processes would then append to
  # one transcript. A fresh session in both cases. Claude Code names a
  # project's directory by its path with the slashes turned into dashes.
  transcripts=("$HOME/.claude/projects/${repo//\//-}"/*.jsonl)
  resume="--continue"
  if [ ! -e "${transcripts[0]}" ]; then
    resume=""
  fi
  for pid in $(pgrep -f 'claude-code-[^/]*/bin/' || true); do
    if [ "$(readlink "/proc/$pid/cwd" 2>/dev/null)" = "$repo" ]; then
      resume=""
    fi
  done

  # `exec bash` afterwards, so leaving Claude leaves a shell and not a
  # closed window.
  claude=$(open com.mitchellh.ghostty ghostty +new-window \
    --working-directory="$repo" -e bash -lc "claude $resume; exec bash")
  terminal=$(open com.mitchellh.ghostty ghostty +new-window --working-directory="$repo")
  # localhost, never 127.0.0.1: Grafana enforces its domain.
  grafana=$(open firefox firefox --new-window "http://localhost:$grafana_port")

  place maxnix "$claude" "$terminal" "$grafana"

  # Three columns in a stated order, then the third (Grafana) is taken
  # into the second, under the terminal.
  act focus-window --id "$claude"
  act move-column-to-first
  act focus-window --id "$terminal"
  act move-column-to-index 2
  act consume-window-into-column
  act set-window-width --id "$claude" "50%"
  act set-window-width --id "$terminal" "50%"
  # The terminal a third; Grafana, left on automatic, takes the rest.
  act set-window-height --id "$terminal" "33.333%"
  act focus-window --id "$claude"
}

case "${1-}" in
comms) comms ;;
maxnix) maxnix ;;
*) usage ;;
esac
