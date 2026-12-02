# The user layer's desktop half: niri's config, Dux Modular Shell and
# Quickshell, the terminal, Firefox, Nautilus and the desktop applications. Imported by
# the desktop role (../../../modules/desktop/default.nix), on top of ../core.
{ lib, pkgs, ... }:
{
  imports = [
    ./dms.nix
    ./quickshell.nix
    ./niri.nix
    ./lock.nix
    ./firefox.nix
    ./ghostty.nix
    ./apps.nix
    ./obs.nix
    ./nautilus.nix
    ./claude-desktop.nix
  ];

  # The launcher the niri config spawns, and the clipboard tools. The
  # terminal it spawns is in ./ghostty.nix; everything else installed for this
  # user is in ./apps.nix, ./obs.nix, ./claude-desktop.nix or ../core.
  #
  # These were in environment.systemPackages until now — installed machine-wide
  # purely so the compositors' default keybinds would not dead-end. They are
  # user preferences, so this is where they belong.
  #
  # kitty and wofi are gone: they existed only because Hyprland's *default*
  # config named them, back when Hyprland ran next to niri.
  home.packages = with pkgs; [
    fuzzel
    wl-clipboard

    # wev prints every Wayland key event its window receives, with the keysym.
    #
    # This is the debugger for a whole class of problem this setup keeps
    # producing, where nothing errors and a key simply does nothing:
    #
    #   - is the host compositor swallowing this key before the guest sees it?
    #     (bare Super never arrives unless scripts/vm-keys has released it,
    #     and "nothing visibly happened" proves nothing without this)
    #   - what keysym does this physical key actually produce on the current
    #     layout? (bracketleft is AltGr+8 on de, slash is Shift+7 — binding the
    #     US names produced three dead binds)
    #
    # niri's own documentation points at wev for the second question. Run it,
    # focus its window, press the key, read the sym: field in the terminal.
    wev
  ];

  # A cursor theme. Until 2026-12-02 nothing declared one: niri asks for the
  # theme "default", no such theme was installed, and its log said so on
  # every new pointer shape ("error loading xcursor default@24: no default
  # icon"). It then draws a pointer built into niri, one bitmap that it
  # cannot scale: passable while the monitor ran at scale 1.5, about twice
  # as large as it should be once ../../../hosts/t14s/laptop.nix put the
  # monitor at scale 1, which is how this was noticed.
  #
  # Adwaita, GTK's own default and already in the profile for its icons,
  # at the conventional 24. Two declarations because there are two readers:
  # niri draws the pointer for itself and for clients that only name a shape
  # (and exports XCURSOR_THEME and XCURSOR_SIZE to what it spawns), while
  # home.pointerCursor also links the theme as "default" under ~/.icons, for
  # anything that asks for that name. hosts/z690-wsl declares its own, having
  # no desktop role.
  home.pointerCursor = {
    enable = true;
    package = pkgs.adwaita-icon-theme;
    name = "Adwaita";
    size = 24;
  };
  wayland.windowManager.niri.settings.cursor = {
    xcursor-theme = "Adwaita";
    xcursor-size = 24;
  };

  # niri's Home Manager module sets xdg.portal.enable = true, a user-level
  # copy of what is already configured at the system level: programs.niri
  # wires xdg-desktop-portal-gnome there, and that is the layer that should
  # own it — a portal backend is machine-wide infrastructure, not a user
  # preference. So this turns the user-level duplicate off outright. Forced
  # since the days Hyprland's module set the same option to false and the
  # module system could not pick; kept forced so the system layer stays the
  # only owner whatever a module defaults to.
  xdg.portal.enable = lib.mkForce false;
}
