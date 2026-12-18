# Our own Quickshell config — the scratchpad, not the desktop.
#
# Dux Modular Shell is the shell this machine actually runs (../max/dms.nix),
# and it is a Quickshell program. Writing our own was the original reason
# Quickshell was on the list; this is where that starts, with DMS still doing
# the real work and this running only when asked.
#
# Enabled here since 2026-12-18. Until DMS 2.2.0 its home module set
# `programs.quickshell.enable` and `package` for its own sake and this file
# rode on that; 2.2.0 embeds its own fork of Quickshell (dux-qt-runtime) in the
# `dms` binary and dropped both, which left `configs` below deploying nothing,
# silently: the option still existed, only its `mkIf enable` was false.
#
# So the scratchpad runs on nixpkgs' Quickshell and DMS on Dux's fork of it.
# QML written here against upstream's API is what is being learned; what the
# fork adds is not available to it.
#
# Enabling places the package and the config and starts nothing: `activeConfig`
# is null and `systemd.enable` is false.
{
  config,
  osConfig,
  pkgs,
  ...
}:
let
  dev = osConfig.maxnix.dev;
  configDir = "${dev.clonePath}/home/max/quickshell";
in
{
  programs.quickshell.enable = true;

  programs.quickshell.configs.maxnix =
    if dev.liveConfig then
      # The whole point of the option: a store path that is *itself* a symlink
      # to the clone, so ~/.config/quickshell/maxnix resolves to files you can
      # edit and Quickshell's watcher has something that can change.
      config.lib.file.mkOutOfStoreSymlink configDir
    else
      # The normal path, and the only one metal or a test ever sees: the
      # directory copied into the store, immutable like every other generated
      # config here.
      ../quickshell;

  # `qs-dev` — run the scratchpad against the clone, whatever liveConfig says.
  #
  # Deliberately independent of that option. `--path` (QS_CONFIG_PATH) takes a
  # directory directly, so this does not care how ~/.config/quickshell/maxnix
  # was wired and cannot be quietly running a store copy while you edit a file
  # that nothing reads — which is exactly the confusion the option could
  # otherwise create.
  #
  # MAXNIX_FLAKE first, matching `rebuild` in ../../../hosts/t14s/vm.nix, so a
  # clone in an unusual place needs no rebuild to work with.
  home.packages = [
    (pkgs.writeShellApplication {
      name = "qs-dev";
      runtimeInputs = [ config.programs.quickshell.package ];
      text = ''
        dir="''${MAXNIX_FLAKE:-${dev.clonePath}}/home/max/quickshell"
        if [ ! -f "$dir/shell.qml" ]; then
          echo "qs-dev: no shell.qml under $dir" >&2
          echo "set MAXNIX_FLAKE if the clone is somewhere else" >&2
          exit 1
        fi
        echo "running $dir — edit and save to reload" >&2
        exec quickshell --path "$dir" "$@"
      '';
    })
  ];

  # Not asserted anywhere, so worth saying: nothing validates the QML. There is
  # no equivalent of `niri validate` — quickshell
  # needs a Wayland session to load a config at all, so a syntax error surfaces
  # when you run it and not before. The store copy is at least built, which
  # catches a missing file; it does not catch a broken one.
}
