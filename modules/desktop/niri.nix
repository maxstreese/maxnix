# niri — scrollable-tiling Wayland compositor.
#
# The nixpkgs module handles the whole supporting cast: the session .desktop
# entry, the systemd user service, xdg-desktop-portal-gnome, gnome-keyring.
{ lib, ... }:
{
  # The monitor the named workspaces live on while it is connected; which
  # monitor that is belongs to a host, the workspaces to the user layer
  # (home/max/desktop/niri.nix, which has what the pin does and does not do).
  options.maxnix.niri.workspaceOutput = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "Eizo Nanao Corporation EV2450 38601087";
    description = ''
      Output that niri's named workspaces open on and return to, as niri
      names it: make, model and serial as the monitor reports them, or a
      connector. Null leaves them wherever niri puts them.
    '';
  };

  config.programs.niri = {
    enable = true;

    # The portal's file chooser is Nautilus, upstream's default. It was the
    # GTK chooser until 2026-11-30, when pulling in Nautilus for one dialog
    # was a lot of GNOME; since then Nautilus is installed as the file
    # manager anyway (./nautilus.nix), so the picker is the same program.
    # False goes back to the GTK one.
    useNautilus = true;
  };
}
