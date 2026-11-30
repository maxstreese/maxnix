# What Nautilus needs from the system. The program itself is a user
# package: ../../home/max/desktop/nautilus.nix.
{ ... }:
{
  # Nautilus does its file operations through GVfs and has no fallback for
  # the parts that are GVfs backends: without the daemon there is no trash
  # (Delete offers only "delete permanently"), no removable drives in the
  # sidebar and no network locations.
  services.gvfs.enable = true;
}
