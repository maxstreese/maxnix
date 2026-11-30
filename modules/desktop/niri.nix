# niri — scrollable-tiling Wayland compositor.
#
# The nixpkgs module handles the whole supporting cast: the session .desktop
# entry, the systemd user service, xdg-desktop-portal-gnome, gnome-keyring.
{ ... }:
{
  programs.niri = {
    enable = true;

    # The portal's file chooser is Nautilus, upstream's default. It was the
    # GTK chooser until 2026-11-30, when pulling in Nautilus for one dialog
    # was a lot of GNOME; since then Nautilus is installed as the file
    # manager anyway (./nautilus.nix), so the picker is the same program.
    # False goes back to the GTK one.
    useNautilus = true;
  };
}
