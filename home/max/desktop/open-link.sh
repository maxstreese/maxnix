# open-link [url…]: open a link in the Firefox window of the workspace in
# view, the default handler for http and https (./firefox.nix).
#
# Firefox on its own opens a link from another application as a tab in the
# window it used last, wherever that is, and niri follows it there: with a
# Firefox window on several workspaces (./niri-layout.sh puts one on comms
# and one on maxnix), a link clicked in Slack would land beside Grafana.
# Firefox knows nothing of workspaces, and its preference for such links
# (browser.link.open_newwindow.override.external) is reported as ignored on
# Linux, so the choice is made here, before Firefox is asked.
#
# `firefox` (the configured package's binary) is set by the wrapper in
# ./firefox.nix.

if [ $# -eq 0 ]; then
  exec "$firefox"
fi

# The Firefox window on the focused workspace, the one focused last if there
# are several. Empty when there is none, and when niri does not answer:
# called from somewhere without NIRI_SOCKET, this is plain Firefox.
target=""
if workspace=$(niri msg --json workspaces 2>/dev/null | jq -r 'first(.[] | select(.is_focused) | .id)') &&
  [ -n "$workspace" ]; then
  target=$(niri msg --json windows | jq -r --argjson ws "$workspace" '
    [.[] | select(.app_id == "firefox" and .workspace_id == $ws)]
    | sort_by(.focus_timestamp.secs, .focus_timestamp.nanos)
    | last | .id // empty')
fi

args=()
if [ -n "$target" ]; then
  # Firefox puts a new tab into its most recent window. Focusing the window
  # first makes it that one; the request below reaches Firefox only after a
  # process start, by which time the focus has.
  niri msg action focus-window --id "$target"
  for url in "$@"; do
    args+=(--new-tab "$url")
  done
else
  # None here: a new window, which niri opens on the workspace in view.
  for url in "$@"; do
    args+=(--new-window "$url")
  done
fi

exec "$firefox" "${args[@]}"
