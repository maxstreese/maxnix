# Mail: the switch and the names behind the Thunderbird accounts.
#
# Thunderbird itself is user layer (../../home/max/desktop/thunderbird.nix);
# its accounts' addresses are sops secrets, wired per host
# (../../hosts/t14s/secrets.nix). Both need the same three facts, and a Home
# Manager module cannot declare NixOS options, so they are here.
{ lib, ... }:
{
  options.maxnix.mail.accounts = {
    enable = lib.mkEnableOption ''
      the Thunderbird mail accounts, their addresses from sops and rendered
      into the profile's user.js at activation. Off on the test nodes, which
      hold no key; Thunderbird is installed either way, with no accounts
    '';

    names = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "work"
        "personal"
        "gmail"
        "gmail-second"
      ];
      description = ''
        The accounts, by role and in the order Thunderbird lists them; the
        first is the default. Each is the sops secret `mail-<name>-address`,
        and the name is also what Thunderbird's folder pane shows, so no
        address appears there either.
      '';
    };

    profile = lib.mkOption {
      type = lib.types.str;
      default = "max";
      readOnly = true;
      description = "Thunderbird's one profile, a directory under ~/.thunderbird.";
    };

    addressMarker = lib.mkOption {
      type = lib.types.str;
      default = "@sops.invalid";
      readOnly = true;
      description = ''
        Appended to each address's sops placeholder where the account is
        declared and removed again before sops renders the file: Home
        Manager only takes an address that contains an @, and a placeholder
        has none.
      '';
    };
  };
}
