# sudo takes a touch of a security key in place of the login password.
#
# Key or password, not key and password (decided 2026-12-16): pam_u2f is
# `sufficient` ahead of pam_unix, so a touch lets max in and anything else
# falls through to the password prompt as before. The point is to type the
# login passphrase less often, in fewer places: it is also what opens the
# lock screen and root. As a second factor a lost key would mean no sudo;
# this way it means typing the passphrase again.
#
# sudo only. Not `security.pam.u2f.enable`: that is the default of every
# service's switch, and would put the key into login, su, polkit and the lock
# screen too. In the lock screen a key that opens the session by itself would
# undo ../../modules/base/login-limits.nix for a laptop and key taken in the
# same bag. checks.metal-auth holds this to sudo.
#
# A touch proves someone is at the key, not what they meant to approve: a
# sudo started by a script blinks the same way as one typed.
#
# With no key plugged in pam_u2f returns at once (read in pam_u2f 1.4.0's
# do_authentication, 2026-12-16: one device listing, no wait), so the password
# prompt is not delayed. With one plugged in, sudo waits for the touch before
# it offers the password. The VMs never get this far: their sudo asks for
# nothing (../../modules/vm/qemu-guest.nix).
{ lib, pkgs, ... }:
let
  # ./security-keys, one key per line: the registration, then which key it is
  # (a YubiKey's serial number), which pam_u2f's own format has no place for. Comment lines and
  # the notes stay here; the registrations go into the one line pam_u2f reads.
  registrations = map (line: builtins.head (lib.splitString " " line)) (
    builtins.filter (line: line != "" && !lib.hasPrefix "#" line) (
      lib.splitString "\n" (builtins.readFile ./security-keys)
    )
  );
in
{
  security.pam.services.sudo.u2f.enable = true;

  security.pam.u2f.settings = {
    # Which keys, in the repo: per key a handle and a public key, as
    # pamu2fcfg prints them. Not secret — the private key stays in the
    # YubiKey, and the handle is of no use without that key in hand — so in
    # the clear, like the monitor's serial. And in the store rather than
    # pam_u2f's default ~/.config/Yubico/u2f_keys, which the wiped root would
    # lose and which max can write: anything running as max could add a key
    # of its own there and have root.
    #
    # `nix run .#security-key-add` (flake.nix) registers the key that is
    # plugged in and adds its line; a key stops matching if its FIDO
    # application is reset. With no key registered the file is empty, sudo
    # asks for the password as before, and checks.metal-auth says so.
    #
    # A store path of its own, which the system then depends on. A path into
    # the flake's source would be held by nothing: after a garbage collection
    # pam_u2f would find no file and sudo would quietly be password-only
    # again (seen 2026-12-16 in checks.metal-auth, whose sandbox did not have
    # the file a bare ./u2f-keys named).
    authfile = pkgs.writeText "u2f-keys" (
      lib.optionalString (registrations != [ ]) "max:${lib.concatStringsSep ":" registrations}\n"
    );

    # Named, not pam_u2f's default pam://<hostname>: a registration is bound
    # to both, and a renamed host would otherwise stop accepting every key.
    origin = "pam://maxnix";
    appid = "pam://maxnix";

    # "Please touch the device." Without it sudo sits silent while the key
    # blinks.
    cue = true;
  };
}
