# The graphical file manager: Nautilus ("Files" in the launcher).
#
# Second to yazi (../core/yazi.nix), and here for what a terminal program
# cannot take part in: dragging a file into a browser's upload field, and
# the "Show in folder" of Firefox, Slack and the like. Added 2026-11-30.
# Nautilus and not a lighter one because the portal niri runs is GNOME's
# (../../../modules/desktop/niri.nix), whose file chooser is Nautilus too,
# so picker and manager are one program. What it needs from the system is
# in ../../../modules/desktop/nautilus.nix.
{ pkgs, ... }:
{
  home.packages = [
    pkgs.nautilus

    # The icons Nautilus draws files and folders with. Nothing else on this
    # machine installs an icon theme (only hicolor, the fallback, was
    # there), and without one every folder is a grey outline and "Starred"
    # a broken-image placeholder (seen on t14s 2026-11-30, gone with this
    # on XDG_DATA_DIRS).
    pkgs.adwaita-icon-theme
  ];

  # Stated, not left to the order of the desktop entries: yazi's entry
  # claims inode/directory as well, and it is a terminal program, so a
  # "Show in folder" resolved to it opens nothing where no terminal is
  # attached. xdg.mimeApps itself is switched on in ./firefox.nix.
  xdg.mimeApps.defaultApplications."inode/directory" = "org.gnome.Nautilus.desktop";
}
