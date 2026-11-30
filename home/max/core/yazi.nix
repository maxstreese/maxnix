# The file manager for daily use: yazi, in the terminal.
#
# In the core half, so every host has it, WSL included: it needs a terminal
# and nothing of the desktop. Added 2026-11-30; until then no file manager
# was installed at all and the launcher had no answer to "Files".
#
# Home Manager's bash integration (on by default) defines `y`: yazi, and on
# quitting the shell changes into the directory yazi was last in. Plain
# `yazi` leaves the shell where it was.
#
# The graphical counterpart, for what a terminal program cannot take part in
# (drag and drop into a browser, "Show in folder"), is Nautilus:
# ../desktop/nautilus.nix. Directories open there, not here, though yazi's
# desktop entry claims inode/directory too.
{ ... }:
{
  programs.yazi.enable = true;
}
