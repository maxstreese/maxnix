# OBS Studio, and the way an agent (Claude Code in a terminal) drives it.
#
# OBS carries a WebSocket server, obs-websocket, built in since 28 and off
# until someone ticks Tools → WebSocket Server Settings. Its API covers nearly
# everything the window does: scenes, sources, recording, streaming, audio,
# screenshots of a source. `obs-cmd` is a small client for it, so with the
# server on, controlling a running OBS is a shell command. Decided 2026-12-02
# over an MCP server (none in nixpkgs, and one more process to keep running
# for what Bash already reaches) and over driving the window.
#
# Two things are declared here, and one is deliberately not:
#
#   - the server is switched on, by the activation script below;
#   - `obs-cmd` is wrapped so it finds the port and password by itself;
#   - the password is not declared. obs-websocket generates one the first
#     time it loads (Config.cpp: FirstLoad with an empty ServerPassword) and
#     writes it into the same file, 0600 in the home directory. Nothing of
#     it is in this repo or the store, and the wrapper reads it at call time.
#
# The server listens on every interface, not only loopback (it has a flag for
# IPv4 only, none for localhost). The firewall does not open 4455, so nothing
# off this machine reaches it, and the password stays required for whatever
# runs on it.
#
# What an agent cannot do: a screen or window capture source goes through the
# portal, which asks which screen to share the first time the source is made.
# That is one click by a person; OBS remembers the answer afterwards.
{
  lib,
  pkgs,
  ...
}:
let
  # Where obs-websocket keeps its settings. OBS rewrites the file whenever
  # they change in its window, so it cannot be a store symlink.
  websocketConfig = "$HOME/.config/obs-studio/plugin_config/obs-websocket/config.json";

  # obs-cmd takes the server as obsws://host:port/password, as an option or
  # from OBS_WEBSOCKET_URL, and defaults to the password "secret". The wrapper
  # fills the variable from OBS's own file, so the password never appears on
  # a command line (or in an agent's transcript). A variable set by the
  # caller wins, for an OBS somewhere else. The generated password is
  # alphanumeric, so it needs no escaping in the URL.
  obs-cmd = pkgs.writeShellApplication {
    name = "obs-cmd";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      config="${websocketConfig}"
      if [ -z "''${OBS_WEBSOCKET_URL:-}" ] && [ -r "$config" ]; then
        OBS_WEBSOCKET_URL=$(jq -r '"obsws://localhost:\(.server_port // 4455)/\(.server_password // "")"' "$config")
        export OBS_WEBSOCKET_URL
      fi
      exec ${pkgs.obs-cmd}/bin/obs-cmd "$@"
    '';
  };
in
{
  home.packages = [
    pkgs.obs-studio
    obs-cmd
  ];

  # Switch the server on. Only this one key is touched: the port, the
  # password and the rest stay whatever OBS wrote. Where the file does not
  # exist yet (OBS never started), one holding just this key is enough: every
  # other setting has a default, and first_load defaults to true, which is
  # what makes OBS generate the password on its first start.
  #
  # OBS writes the file from memory, so an OBS that is running while this
  # changes the key puts its own value back; the change holds from the
  # activation after it was closed. In practice the key only ever changes
  # once, before the first start.
  home.activation.obsWebsocketServer = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    obsWebsocketConfig="${websocketConfig}"
    if [ ! -e "$obsWebsocketConfig" ]; then
      run mkdir -p "$(dirname "$obsWebsocketConfig")"
      run install -m 0600 /dev/null "$obsWebsocketConfig"
      run sh -c 'echo "{\"server_enabled\": true}" > "$1"' sh "$obsWebsocketConfig"
    elif ! ${pkgs.jq}/bin/jq -e '.server_enabled == true' "$obsWebsocketConfig" >/dev/null 2>&1; then
      obsWebsocketTmp=$(mktemp "$obsWebsocketConfig.XXXXXX")
      if ${pkgs.jq}/bin/jq '.server_enabled = true' "$obsWebsocketConfig" > "$obsWebsocketTmp"; then
        run mv "$obsWebsocketTmp" "$obsWebsocketConfig"
      else
        rm -f "$obsWebsocketTmp"
        warnEcho "could not switch on OBS's WebSocket server in $obsWebsocketConfig"
      fi
    fi
  '';
}
