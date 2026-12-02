# Dux Modular Shell — a Quickshell-based desktop shell.
#
# This fills the gap the compositor leaves: niri draws windows and nothing
# else, so out of the box there is no bar, no launcher, no notification
# centre and no power menu. DMS provides all of it, built on Quickshell — which
# means running it is also a way to evaluate Quickshell as a platform before
# writing any QML ourselves.
#
# ── Why NOT inputs.dms.homeModules.niri ──────────────────────────────────────
#
# DMS ships a niri integration module and we deliberately do not use it, for
# two independent reasons:
#
#   1. It writes to `programs.niri.settings` and uses `config.lib.niri.actions`
#      — that is *niri-flake's* API. We use Home Manager's
#      wayland.windowManager.niri instead. Its own `includes.enable` option is
#      documented as "includes for niri-flake".
#   2. Two of its binds collide with ours: Mod+Comma with consume-or-expel
#      and Mod+V with toggle-window-floating.
#
# Nothing in it is hard to reproduce: every binding is `dms ipc <thing>
# <action>`. So the binds live in ./niri.nix.
#
# The main module below is compositor-agnostic: it does not mention niri.
{
  inputs,
  osConfig,
  pkgs,
  ...
}:
let
  # ── Theming is live, and lives outside git ───────────────────────────────
  #
  # `programs.dank-material-shell.settings` exists and is deliberately unset
  # below, which is what makes theming instant: the module only generates
  # ~/.config/dms/settings.json when that option is non-empty, so today the
  # file is plain mutable state DMS owns and its settings UI can write.
  # Setting the option would put it in the store, and DMS would lose the
  # ability to save — the fast loop traded away for version control.
  #
  # ~/.config/dms since DMS 2.0 (2026-10-20); before, DankMaterialShell. DMS
  # moves the old config, state and cache dirs to the new names on first start
  # and leaves symlinks behind, so the old paths still resolve, but nothing
  # here should rely on that.
  #
  # These two keep both. Theme in the UI as now, then `dms-capture` to record
  # the result in the clone, where git sees it like any other change. Explicit
  # rather than a directory symlinked out of the store: DMS also writes
  # plugins/ and assorted state into that directory, and a capture step gets to
  # choose what is worth keeping instead of finding out afterwards.
  #
  # What is captured is the settings, not the palette: with
  # enableDynamicTheming the colours are generated from the wallpaper by
  # matugen, so the wallpaper and the choices around it are the inputs worth
  # keeping and the generated palette is not.
  stateDir = "home/max/dms-state";

  # settings.json  the main one, everything the settings UI writes
  # clsettings.json  clipboard
  # plugin_settings.json  per-plugin, and small
  #
  # plugins/ is excluded on purpose: that is third-party code, not
  # configuration. It is declared instead — see `plugins` below — so its
  # entries are store symlinks and there is nothing in it to capture.
  files = [
    "settings.json"
    "clsettings.json"
    "plugin_settings.json"
  ];

  # Literal shell, not Nix: the scripts expand MAXNIX_FLAKE at runtime and fall
  # back to the declared path, matching `rebuild` in ../../../hosts/t14s/vm.nix.
  clone = "\${MAXNIX_FLAKE:-${osConfig.maxnix.dev.clonePath}}";

  capture = pkgs.writeShellApplication {
    name = "dms-capture";
    runtimeInputs = [ pkgs.git ];
    text = ''
      clone="${clone}"
      src="$HOME/.config/dms"
      dest="$clone/${stateDir}"

      if [ ! -d "$src" ]; then
        echo "dms-capture: nothing at $src — has DMS ever run?" >&2
        exit 1
      fi
      if [ ! -e "$clone/flake.nix" ]; then
        echo "dms-capture: no flake.nix at $clone" >&2
        echo "set MAXNIX_FLAKE to where the clone is" >&2
        exit 1
      fi

      mkdir -p "$dest"
      for f in ${toString files}; do
        if [ -f "$src/$f" ]; then
          cp -L -- "$src/$f" "$dest/$f"
          echo "captured $f"
        fi
      done

      # Custom themes, if any were made. Replaced wholesale rather than
      # merged, so deleting one in the UI is also captured.
      if [ -d "$src/themes" ]; then
        rm -rf "$dest/themes"
        cp -rL -- "$src/themes" "$dest/themes"
        echo "captured themes/"
      fi

      echo
      git -C "$clone" status --short -- "${stateDir}"
      echo "review, then commit ${stateDir} as usual" >&2
    '';
  };

  restore = pkgs.writeShellApplication {
    name = "dms-restore";
    text = ''
      clone="${clone}"
      src="$clone/${stateDir}"
      dest="$HOME/.config/dms"

      if [ ! -d "$src" ]; then
        echo "dms-restore: nothing captured yet at $src" >&2
        exit 1
      fi

      mkdir -p "$dest"
      for f in ${toString files}; do
        if [ -f "$src/$f" ]; then
          cp -- "$src/$f" "$dest/$f"
          echo "restored $f"
        fi
      done
      if [ -d "$src/themes" ]; then
        rm -rf "$dest/themes"
        cp -r -- "$src/themes" "$dest/themes"
        echo "restored themes/"
      fi

      # DMS reads these at startup and writes them back on change, so a
      # restore into a running shell would be overwritten by the next save.
      # Restart it if it is up; say so rather than doing it silently.
      if systemctl --user is-active --quiet dms; then
        echo "restarting dms to pick them up" >&2
        systemctl --user restart dms
      fi
    '';
  };
in
{
  imports = [ inputs.dms.homeModules.dank-material-shell ];

  home.packages = [
    capture
    restore
  ]
  # What Quick Capture shells out to, from grepping its QML rather than
  # trusting plugin.json alone (the registry entry has missed some before).
  # DMS runs as a user service and inherits the user manager's PATH, which
  # includes this profile, so nothing needs wrapping.
  ++ (with pkgs; [
    # The CPU recording backend. gpu-screen-recorder is the preferred one and
    # comes from the system layer, metal only — see
    # ../../../modules/desktop/screen-recording.nix. The plugin's "auto" backend
    # probes for it with `command -v` and falls back to this, so the VM records
    # through wf-recorder and metal through the GPU, with no setting to change.
    wf-recorder
    ffmpeg # video thumbnails
    imagemagick # WebP/JPEG export, OCR/QR crops
    img2pdf # PDF export
    tesseract # OCR
    zbar # QR scanning (zbarimg)
  ])
  # `dcal`, for the calendar's accounts; its daemon is the service below.
  ++ [ pkgs.dux-calendar ];

  programs.dank-material-shell = {
    enable = true;

    # Start DMS from the session target rather than a spawn-at-startup line in
    # each compositor's config. Upstream warns not to enable both systemd
    # startup and niri.enableSpawn — you get two shells. We use neither spawn
    # mechanism, so there is nothing to collide.
    systemd.enable = true;

    # Material You palette generation from the wallpaper. This is DMS's
    # signature feature and the main reason to look at it at all; it pulls in
    # matugen.
    enableDynamicTheming = true;

    # The CPU/memory/network widgets in the bar.
    enableSystemMonitoring = true;

    # Plugins are declared rather than installed with `dms plugins install`:
    # the module links each `src` into ~/.config/dms/plugins/
    # under its attribute name, which must be the plugin's `id` from its
    # plugin.json. The code is pinned by flake.lock and read-only.
    #
    # `settings` is deliberately unset on every plugin, for the same reason as
    # programs.dank-material-shell.settings above: any non-empty one turns on
    # managePluginSettings, which puts plugin_settings.json in the store and
    # stops the UI saving. Enable and configure a plugin in the settings UI,
    # then `dms-capture` — whether it is enabled lives in plugin_settings.json
    # and where its bar widget sits in settings.json, both captured.
    plugins = {
      # Screenshot annotation, screen recording, OCR and QR scanning. A
      # subpath of the monorepo, which works because quickCapture/ is
      # self-contained: its own shared/, no symlinks or imports out of it.
      quickCapture.src = "${inputs.dms-plugins-hthienloc}/quickCapture";
    };

    # The three features the module turns on by default, each stated. Until
    # 2026-10-15 a comment here called them off for the VM, but nothing set
    # them, so all three were on everywhere.
    #
    # No VPN widget: it manages NetworkManager's VPN connections, and none
    # are in use. Twingate has its own client, which the widget would not
    # show.
    enableVPN = false;
    # The audio visualiser, through cava. In the VMs it has no sound to show.
    enableAudioWavelength = true;
    # Not khal: the calendar comes from Dux Calendar (below), which DMS
    # prefers whenever it is running, and which syncs Google itself — khal
    # would need a separate sync to have anything to read.
    enableCalendarEvents = false;
  };

  # Quick Capture in the launcher, beside its keys. The plugin's actions are
  # functions of the running shell, not programs, so nothing listed them
  # under Mod+Space: the keys in ./niri.nix (Print, Shift+Print, Mod+Print)
  # were the only way in. One entry per key, making the same `dms ipc` call
  # after a moment's wait (below), so a capture started from the launcher
  # behaves as one started from the key: the screenshots open the annotator,
  # and the third entry is a toggle like its key, starting a recording or
  # stopping the one that runs. `dms` by name, as the binds have it. Icons
  # from the icon theme, by their standard names. Added 2026-12-02.
  #
  # Like the keys, they do nothing until the plugin is enabled, which is the
  # shell's own state (plugin_settings.json, see `plugins` above) and not
  # declared: `dms ipc call plugins enable quickCapture`, or its switch in
  # the settings. On the ThinkPad it had never been enabled, and the first
  # entry started from the launcher answered "Target not found" to nobody.
  xdg.desktopEntries =
    let
      # Not at once: the launcher is still fading out when it starts the
      # entry, and a capture taken then has its outline in the picture
      # (seen on the first try, 2026-12-02). Its fade is the shell's modal
      # animation, 150 to 250 ms at the default settings, so 0.4 s is past
      # it with room; slower animations set in the shell need more. The keys
      # have nothing to wait for.
      afterLauncher = pkgs.writeShellScript "quick-capture-from-launcher" ''
        sleep 0.4
        exec dms ipc call quickCapture "$@"
      '';
      quickCapture = name: icon: action: {
        inherit name icon;
        exec = "${afterLauncher} ${action}";
        categories = [ "Utility" ];
        # Also found by what one would type for it.
        settings.Keywords = "screenshot;screen;capture;record;";
      };
    in
    {
      capture-region = quickCapture "Capture Region" "applets-screenshooter" "screenshot region edit";
      capture-screen = quickCapture "Capture Screen" "camera-photo" "screenshot full edit";
      record-region = quickCapture "Record Region" "media-record" "recordToggleMode region";
    };

  # Dux Calendar, the calendar DMS reads: Google accounts synced through
  # Google's own API, events in DMS's calendar card, and new ones created
  # from it. Its daemon runs with the graphical session, like the unit it
  # ships — declared here rather than system-wide so it starts for max alone,
  # not in the greeter's session too.
  #
  # Accounts are runtime state, not configuration: each is added once with
  # `dcal account add google`, its tokens kept in the keyring (GNOME Keyring,
  # unlocked at login; ../../../modules/desktop/default.nix) and its data in
  # ~/.local/share, both on /home. Each with its own OAuth client, kept in
  # 1Password (README, "Decisions, and why").
  systemd.user.services.dcal = {
    Unit = {
      Description = "Dux Calendar";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${pkgs.dux-calendar}/bin/dcal run --session --hidden";
      Restart = "on-failure";
      RestartSec = 2;
      Slice = "app.slice";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
