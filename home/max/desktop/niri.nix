# niri configuration.
#
# Two modules, two namespaces, two jobs:
#
#   NixOS  programs.niri.enable                installs niri, registers the
#                                              .desktop session so greetd can
#                                              offer it, wires xdg-portals and
#                                              polkit. Must be system-level:
#                                              greetd reads that session list
#                                              before any user logs in.
#   here   wayland.windowManager.niri.settings generates
#                                              ~/.config/niri/config.kdl.
#
# The Home Manager option sits under wayland.windowManager, so despite both
# being "niri config", the two never collide.
{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  # ── Binds that run a command ─────────────────────────────────────────────
  #
  # `repeat` is written out on every one of them, even where it matches niri's
  # default, which is `true` (niri-config/src/binds.rs, `let mut repeat =
  # true`). The rule is: repeat a step, never a spawn or a toggle. Holding
  # Mod+T should not open a terminal eleven times (niri repeats at 25/s after
  # 600ms), and holding mute should not flap it on and off — niri's own default
  # config repeats on mute. Volume and brightness are increments and want it.
  # The helpers below are that rule: what they spawn decides whether it may
  # repeat, so no bind can leave it to the default.
  #
  # These lived in a compositor-neutral list, home/max/binds.nix, while niri
  # and Hyprland both rendered it; Hyprland defaulted repeat to false, which
  # is how the field came to be stated at all. Folded in here on 2026-10-18,
  # right after Hyprland went, with config.kdl byte-identical.
  #
  # spawn is argv, so an empty string is a real argument rather than
  # whitespace (the brightness binds pass one).

  # Runs a command, shown in the hotkey overlay under `title`. Never repeats.
  command = title: argv: {
    _props = {
      hotkey-overlay-title = title;
      repeat = false;
    };
    spawn = argv;
  };

  # A Dux Modular Shell action: a short-lived `dms ipc` call that talks to the
  # already-running shell.
  dms =
    title: words:
    command title (
      [
        "dms"
        "ipc"
      ]
      ++ words
    );

  # Media and brightness keys: no overlay title, and allowed while locked —
  # turning the volume down should not require logging in first. A step
  # repeats while held, a toggle does not.
  step = argv: {
    _props = {
      allow-when-locked = true;
      repeat = true;
    };
    spawn = argv;
  };
  lockedToggle = argv: {
    _props = {
      allow-when-locked = true;
      repeat = false;
    };
    spawn = argv;
  };

  # Mod+1…9 goes to a workspace by its position, Mod+Ctrl+1…9 sends the
  # focused column there: upstream's keys, and the same focus/Ctrl-moves
  # scheme as the arrows. Walking with Page_Up/Down means counting steps;
  # these make a workspace a place with an address (2026-11-30). Digits are
  # at the unshifted level on `de` too. niri always keeps one empty workspace
  # at the bottom, so a number past the last one lands there.
  workspaceBinds = builtins.listToAttrs (
    builtins.concatMap (n: [
      {
        name = "Mod+${toString n}";
        value.focus-workspace = n;
      }
      {
        name = "Mod+Ctrl+${toString n}";
        value.move-column-to-workspace = n;
      }
    ]) (builtins.genList (i: i + 1) 9)
  );

  # Fills a named workspace with its windows (Mod+Shift+1, Mod+Shift+2
  # below); what goes where, and why a script, is in the script.
  layout = pkgs.writeShellApplication {
    name = "niri-layout";
    runtimeInputs = [
      pkgs.jq
      pkgs.procps
    ];
    text = ''
      repo=${lib.escapeShellArg osConfig.maxnix.dev.clonePath}
      grafana_url=${lib.escapeShellArg osConfig.maxnix.observability.grafanaBrowserUrl}
    ''
    + builtins.readFile ./niri-layout.sh;
  };

  # Moves the focused monitor's workspaces to the next monitor (Mod+Ctrl+M
  # below); the script has what moves and why it is a script.
  sendWorkspaces = pkgs.writeShellApplication {
    name = "niri-send-workspaces";
    runtimeInputs = [
      pkgs.jq
      pkgs.coreutils
    ];
    text = builtins.readFile ./niri-send-workspaces.sh;
  };
in
{
  wayland.windowManager.niri = {
    enable = true;

    # package would ideally be null here, since the NixOS module already
    # installs niri — but checkConfig asserts on a non-null package (it needs a
    # niri binary to validate against). Build-time validation is worth more
    # than avoiding a duplicate profile entry, and the cost is zero bytes: this
    # is the same store path the system layer installs.
    package = pkgs.niri;

    # Validate at build time by running niri against the generated config, so a
    # typo fails the build instead of dropping you into a broken session.
    checkConfig = true;

    # The NixOS module already defines a systemd user service for niri. Leaving
    # this on would define a second one.
    systemd.enable = false;

    settings = {
      # ── Mod is Super, as upstream ──────────────────────────────────────
      #
      # For as long as this runs as a VM inside a GNOME session, Super has a
      # catch: GNOME's `overlay-key` is Super_L. While QEMU holds the keyboard
      # grab, Mutter inhibits its own shortcuts for that window — but the bare
      # overlay key is the one thing it still handles itself, and the grab is
      # only honoured once GNOME has been told to allow it. scripts/vm-keys
      # arranges both for the duration of a run, and its header explains the
      # mechanism:
      #
      #   scripts/vm-keys run -- nix run .#vm
      #
      # Without it, Super-based binds are dead in the guest. This used to be
      # worked around with Alt as the modifier; the binds are now upstream's,
      # which is also what the eventual metal install wants — none of this
      # applies once there is no host compositor in the way.
      #
      # ── Only bind keys that exist at the UNSHIFTED level of the layout ──
      #
      # niri resolves binds against the base keysym of a physical key, not the
      # character you would type: "binding shifted keys requires spelling out
      # Shift and the unshifted version of the key, according to your XKB
      # layout". Getting this wrong produces a bind that is configured, shown
      # in the hotkey overlay, and completely dead.
      #
      # niri's own defaults are US-centric, and three of them do not survive
      # the move to `de`:
      #
      #   key    us base level        de base level      de needs
      #   [      bracketleft          8                  AltGr+8
      #   ]      bracketright         9                  AltGr+9
      #   /      slash                7                  Shift+7
      #
      # So Mod+BracketLeft/Right became Mod+Comma/Period (comma and period are
      # at base level on both layouts), and Mod+Shift+Slash became Mod+Shift+7
      # — which is the same physical key combination that types "/" on a German
      # keyboard, and still resolves on US since 7 is unshifted there too.
      #
      # Rule of thumb for anything added here: letters, digits, arrows and
      # function keys are portable across layouts; punctuation is not. Check
      # with `xkbcli compile-keymap --layout de` before trusting a key name
      # taken from documentation.
      #
      # ── A click on a notification brings its window forward ────────────
      #
      # Nothing here does that any more, on purpose. An app may raise its
      # own window only with an activation token, which the notification
      # daemon hands over with the click. Quickshell 0.3.2 under DMS sent
      # none, so until 2026-12-18 this file set
      # debug.honor-xdg-activation-with-invalid-serial, at the price of
      # focus-stealing protection. Since DMS 2.2.0 the shell runs on
      # dux-qt-runtime, which sends the token: with the switch off, a click
      # on a Slack notification put ActivationToken before ActionInvoked on
      # the session bus and niri jumped to Slack (2026-12-18). If clicks go
      # dead again, look at the bus first:
      # `dbus-monitor "interface='org.freedesktop.Notifications'"`.

      binds = workspaceBinds // {
        "Mod+Q".close-window = { };

        # Focus: columns left/right, windows within a column up/down.
        "Mod+Left".focus-column-left = { };
        "Mod+Right".focus-column-right = { };
        "Mod+Up".focus-window-up = { };
        "Mod+Down".focus-window-down = { };

        # Move the focused column along the scrollable strip. Upstream's
        # scheme: Mod+key focuses, Mod+Ctrl+key moves.
        "Mod+Ctrl+Left".move-column-left = { };
        "Mod+Ctrl+Right".move-column-right = { };

        # Monitors: Shift crosses to the one in that direction, as the
        # monitors are arranged, and Ctrl on top takes the focused column
        # along. Upstream's keys, missing here until the first day with a
        # second monitor (2026-12-09), when the mouse was the only way
        # across: a `binds` section replaces every default. Each monitor
        # has its own stack of workspaces, so Mod+1…9 and Page_Up/Down stay
        # on the focused one. All four directions, since the arrangement
        # differs by desk; a direction with no monitor does nothing.
        "Mod+Shift+Left".focus-monitor-left = { };
        "Mod+Shift+Right".focus-monitor-right = { };
        "Mod+Shift+Up".focus-monitor-up = { };
        "Mod+Shift+Down".focus-monitor-down = { };
        "Mod+Shift+Ctrl+Left".move-column-to-monitor-left = { };
        "Mod+Shift+Ctrl+Right".move-column-to-monitor-right = { };
        "Mod+Shift+Ctrl+Up".move-column-to-monitor-up = { };
        "Mod+Shift+Ctrl+Down".move-column-to-monitor-down = { };

        # Workspaces are vertical in niri; the strip scrolls horizontally.
        "Mod+Page_Down".focus-workspace-down = { };
        "Mod+Page_Up".focus-workspace-up = { };
        "Mod+Ctrl+Page_Down".move-column-to-workspace-down = { };
        "Mod+Ctrl+Page_Up".move-column-to-workspace-up = { };

        # Fill a named workspace (declared below) with its windows: the
        # workspace's own number, with Shift. ./niri-layout.sh has the
        # layouts. On a key and not at login, so a session starts without
        # Firefox and Slack unless asked.
        "Mod+Shift+1" = command "Set Up the comms Workspace" [
          (lib.getExe layout)
          "comms"
        ];
        "Mod+Shift+2" = command "Set Up the maxnix Workspace" [
          (lib.getExe layout)
          "maxnix"
        ];

        # Everything on this monitor to the other one, for the moment a
        # monitor is plugged in and for every workspace the pin below does
        # not reach. Ctrl because it moves, as with the arrows and digits.
        "Mod+Ctrl+M" = command "Send All Workspaces to the Other Monitor" [
          (lib.getExe sendWorkspaces)
        ];

        # Sizing, and the two floating/tiling escape hatches.
        "Mod+R".switch-preset-column-width = { };
        # The same for a window's height within its column, and the way back
        # to the even split. niri's own default keys for both.
        "Mod+Shift+R".switch-preset-window-height = { };
        "Mod+Ctrl+R".reset-window-height = { };
        "Mod+F".maximize-column = { };
        "Mod+Shift+F".fullscreen-window = { };
        "Mod+Comma".consume-or-expel-window-left = { };
        "Mod+Period".consume-or-expel-window-right = { };
        "Mod+V".toggle-window-floating = { };
        "Mod+Shift+V".switch-focus-between-floating-and-tiling = { };

        "Mod+O".toggle-overview = { };

        "Mod+Shift+7".show-hotkey-overlay = { };
        "Mod+Shift+E".quit = { };

        # ghostty's `new-window` action over D-Bus, not `ghostty +new-window`
        # (./ghostty.nix has why, measured 2026-11-28): the CLI hands its own
        # working directory to the new window, and spawned from here that is
        # niri's, the home directory, every time. The bare action leaves the
        # choice to ghostty, which starts in the directory of its last
        # focused window. busctl starts the service if no ghostty is running,
        # as the CLI did.
        "Mod+T" = command "Open a Terminal" [
          "busctl"
          "--user"
          "call"
          "com.mitchellh.ghostty"
          "/com/mitchellh/ghostty"
          "org.gtk.Actions"
          "Activate"
          "sava{sv}"
          "new-window"
          "0"
          "0"
        ];
        "Mod+D" = command "Run an Application" [ "fuzzel" ];

        # Claude Code in ~/chat, for what belongs to no repository
        # (../core/claude.nix, `chat`). A for "ask": C, the obvious letter,
        # is the clipboard's. Shift+A opens the picker over all earlier
        # chats instead of a new one.
        #
        # `+new-window` here, unlike Mod+T: it takes a command, and the
        # directory it sends along does not matter because `chat` changes
        # into its own. The window is one of the running ghostty service's,
        # whose PATH has the user profile, and it closes when claude exits
        # (measured 2026-12-22, ghostty 1.4.0).
        "Mod+A" = command "Open a Chat with Claude" [
          "ghostty"
          "+new-window"
          "--title=chat"
          "-e"
          "chat"
        ];
        "Mod+Shift+A" = command "Resume a Chat with Claude" [
          "ghostty"
          "+new-window"
          "--title=chat"
          "-e"
          "chat"
          "--resume"
        ];

        # Dictation (./voxtype.nix): the first press starts recording, the
        # second ends it and the text is typed where the focus is. Shift+D
        # beside the launcher's D; a letter, per the rule for `de`.
        "Mod+Shift+D" = command "Start or Stop Dictation" [
          "voxtype"
          "record"
          "toggle"
        ];

        # ── Dux Modular Shell ──────────────────────────────────────────────
        #
        # Reproduced from inputs.dms.homeModules.niri, which we cannot import
        # (see ./dms.nix). Upstream's keys, except two that collide with
        # binds above:
        #
        #   upstream        here              collided with
        #   Mod+Comma       Mod+Shift+Comma   Mod+Comma  consume-or-expel-left
        #   Mod+V           Mod+C             Mod+V      toggle-window-floating
        "Mod+Space" = dms "Toggle Application Launcher" [
          "spotlight"
          "toggle"
        ];
        # The bar. Auto-hide rather than hiding outright: windows get the full
        # screen either way, but an auto-hidden bar still slides in at the top
        # edge, so the clock and tray are a mouse move away instead of a
        # keypress. Mod+Shift+B slides it in and out from the keyboard; DMS
        # ignores that one (BAR_AUTO_HIDE_DISABLED) unless auto-hide is on.
        # Both save to DMS's settings.json, so the state survives a restart.
        "Mod+B" = dms "Toggle Bar Auto-Hide" [
          "bar"
          "toggleAutoHide"
          "index"
          "0"
        ];
        "Mod+Shift+B" = dms "Reveal or Tuck the Bar" [
          "bar"
          "toggleReveal"
          "index"
          "0"
        ];
        "Mod+N" = dms "Toggle Notification Center" [
          "notifications"
          "toggle"
        ];
        "Mod+Shift+Comma" = dms "Toggle Settings" [
          "settings"
          "toggle"
        ];
        "Mod+P" = dms "Toggle Notepad" [
          "notepad"
          "toggle"
        ];
        "Mod+X" = dms "Toggle Power Menu" [
          "powermenu"
          "toggle"
        ];
        "Mod+C" = dms "Toggle Clipboard Manager" [
          "clipboard"
          "toggle"
        ];
        "Mod+M" = dms "Toggle Process List" [
          "processlist"
          "toggle"
        ];
        "Mod+Alt+N" = dms "Toggle Night Mode" [
          "night"
          "toggle"
        ];
        "Mod+Alt+L" = dms "Lock the Screen" [
          "lock"
          "lock"
        ];

        # Screen capture, through the Quick Capture plugin (./dms.nix). This
        # replaces niri's built-in Print screenshot. Print is a named keysym
        # on no layer of any layout, so it holds on `de` as everywhere. Alt is
        # avoided on purpose: Alt+Print is Sys_Req.
        #
        # `edit` opens the annotator after capturing; `float` would pin the
        # image on screen instead.
        "Print" = dms "Capture a Region" [
          "call"
          "quickCapture"
          "screenshot"
          "region"
          "edit"
        ];
        "Shift+Print" = dms "Capture the Screen" [
          "call"
          "quickCapture"
          "screenshot"
          "full"
          "edit"
        ];
        # A toggle: the first press starts a region recording, the next stops
        # it. gpu-screen-recorder on metal, wf-recorder in the VM; see
        # ./dms.nix. recordToggleMode and not recordToggle, which takes no
        # mode and records the whole screen: with "region" after it, as this
        # stood until 2026-12-02, the shell refuses the call ("Too many
        # arguments provided") and the key does nothing.
        "Mod+Print" = dms "Start or Stop Recording a Region" [
          "call"
          "quickCapture"
          "recordToggleMode"
          "region"
        ];

        # ── Media and brightness ───────────────────────────────────────────
        "XF86AudioRaiseVolume" = step [
          "dms"
          "ipc"
          "audio"
          "increment"
          "3"
        ];
        "XF86AudioLowerVolume" = step [
          "dms"
          "ipc"
          "audio"
          "decrement"
          "3"
        ];
        "XF86AudioMute" = lockedToggle [
          "dms"
          "ipc"
          "audio"
          "mute"
        ];
        "XF86AudioMicMute" = lockedToggle [
          "dms"
          "ipc"
          "audio"
          "micmute"
        ];
        "XF86MonBrightnessUp" = step [
          "dms"
          "ipc"
          "brightness"
          "increment"
          "5"
          ""
        ];
        "XF86MonBrightnessDown" = step [
          "dms"
          "ipc"
          "brightness"
          "decrement"
          "5"
          ""
        ];
      };

      # Stated explicitly, even though niri would pick this up from
      # XKB_DEFAULT_LAYOUT on its own — it leaves the field empty, so
      # libxkbcommon falls back to the environment.
      #
      # Relying on that absence is fragile: it would break silently the day
      # niri adopts a default (exactly as Hyprland had, with kb_layout = "us"),
      # or the day this Home Manager module starts emitting one. Read from the
      # one place the layout is defined, so it does not depend on an upstream
      # default staying absent.
      input.keyboard.xkb.layout = osConfig.environment.sessionVariables.XKB_DEFAULT_LAYOUT;
      input.keyboard.xkb.variant = osConfig.environment.sessionVariables.XKB_DEFAULT_VARIANT;

      # Client-side decorations off: niri draws its own focus ring, and CSD
      # title bars waste a row in a tiling layout.
      prefer-no-csd = { };

      # ── Two workspaces that are always there ───────────────────────────
      #
      # A named workspace exists from the start and stays when empty, at the
      # top and in this order, so Mod+1 is always comms and Mod+2 always
      # maxnix, whichever was filled first or not at all; unnamed ones come
      # and go below them, from Mod+3 (2026-11-30). Only what is open every
      # day gets one: each takes its slot for good. comms is mail and Slack,
      # maxnix is work on this repo. Mod+Shift+1 and Mod+Shift+2 fill them.
      #
      # Pinned to one monitor where the host names one
      # (maxnix.niri.workspaceOutput, 2026-12-09): `open-on-output` has them
      # start there and go back there when it is plugged in, and niri keeps
      # them on whatever is connected while it is away. A workspace takes
      # one such output, so a second desk's monitor cannot be named as well,
      # and an unnamed workspace cannot be pinned at all: Mod+Ctrl+M is for
      # both.
      #
      # `_children` because the nodes repeat and their order is the point.
      _children =
        map
          (name: {
            workspace = {
              _args = [ name ];
            }
            // lib.optionalAttrs (osConfig.maxnix.niri.workspaceOutput != null) {
              open-on-output = osConfig.maxnix.niri.workspaceOutput;
            };
          })
          [
            "comms"
            "maxnix"
          ];

      # ── Mod+Tab stays on the workspace, Alt+Tab goes everywhere ────────
      #
      # niri's recent-windows switcher, on both keys by default and over all
      # windows on both. With a workspace per task, the one under the left
      # hand's Mod should not throw you into another task: Mod+Tab cycles
      # the windows of this workspace, Alt+Tab all of them (2026-11-30).
      # Inside the open switcher, A, W and O still change the scope.
      #
      # Mod+Tab was `focus-window-previous` in the normal binds for a few
      # hours of that day, on the wrong belief that upstream leaves the key to
      # the previous workspace; a normal bind outranks these, so it had
      # silently replaced the switcher.
      #
      # A `binds` section replaces every default, hence Alt+Tab restated.
      # Upstream's same-application pair on Mod/Alt+grave is left out: grave
      # is not at the unshifted level on `de` (see the rule above the binds).
      recent-windows = {
        binds = {
          "Alt+Tab".next-window._props.scope = "all";
          "Alt+Shift+Tab".previous-window._props.scope = "all";
          "Mod+Tab".next-window._props.scope = "workspace";
          "Mod+Shift+Tab".previous-window._props.scope = "workspace";
        };
        # The selection's outline, rounded like the windows it surrounds;
        # its colours come with the include below.
        highlight.corner-radius = 16;
      };

      # ── The focus ring, in the shell's look ────────────────────────────
      #
      # Left alone, niri draws its default ring: 4 px, light blue (#7fc8ff),
      # square corners, around windows the shell themes in something else
      # entirely (2026-11-30). Width, gaps and corners are fixed choices and
      # stated here, at the values DMS generates for niri itself (its
      # ~/.config/niri/dms/layout.kdl: ring 2, gaps 4, radius 16); the
      # colours are not, and come from the include below.
      layout.focus-ring.width = 2;
      # niri's default is 16; 4 is what DMS generates as well, and what the
      # thin ring and the shell's own spacing look right with (2026-11-30).
      layout.gaps = 4;
      # One rule without a `match` applies to every window. Clipping makes
      # the window's own square corners follow the radius. Without the last
      # line niri paints the ring as a filled rectangle behind any window
      # that agreed to server-side decorations, which shows through a
      # translucent terminal.
      window-rule = {
        geometry-corner-radius = 16;
        clip-to-geometry = true;
        draw-border-with-background = false;
      };
    };

    # The ring's colours follow the wallpaper: DMS has matugen write them to
    # this file whenever the theme changes, and niri watches included files
    # and reloads. Only the colours are taken from DMS; its layout.kdl holds
    # the sizes stated above, from a settings file that is not in the repo.
    #
    # `optional=true` because the file is DMS's to write: it does not exist in
    # the build sandbox where the config is validated, nor on a fresh install
    # until the shell has started once, and a plain include of a missing file
    # fails the whole config (`niri validate`, 26.04). Missing, niri warns and
    # keeps its default ring, then picks the file up when it appears. An
    # absolute path, since config.kdl itself is a symlink into the store.
    # Its `border` colours switch nothing on: a border section in an included
    # file does not enable the border (niri's Include docs, "Border special
    # case").
    extraConfig = ''
      include optional=true "${config.xdg.configHome}/niri/dms/colors.kdl"
    '';
  };
}
