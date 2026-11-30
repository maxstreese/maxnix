# Firefox, with 1Password, Vimium and uBlock Origin preinstalled.
#
# The browser is where most logins actually happen — Google, Claude, Spotify
# all start as a web sign-in — so this is the front half of the credential
# story; ../../../modules/desktop/onepassword.nix is the back half.
#
# Enterprise policies are the declarative route to a preinstalled extension.
# Home Manager writes `policies` into the Firefox wrapper's policies.json, so
# a fresh profile already has 1Password and there is no "install the
# extension" step after a disk reset. The extension itself still has to be
# connected to the desktop app on first use, which is a click in its popup.
#
# The extension's ID is its AMO GUID, and the install_url is AMO's stable
# "latest" endpoint for the slug — Firefox fetches the current version from
# there, so nothing here pins an extension version.
#
# Each is allowed in private windows as well (private_browsing, a policy key
# since Firefox 136). Without it a policy-installed extension runs in normal
# windows only, and the switch in about:addons that would change that is
# per profile, so state: a private window on a fresh profile would have no
# password manager and no ad blocker, the two places they matter most.
#
# Nothing about the profile is managed here on purpose: bookmarks, sessions
# and logins are state, and state lives on the guest disk, not in the repo.
{ ... }:
{
  programs.firefox = {
    enable = true;

    policies = {
      ExtensionSettings = {
        # 1Password.
        "{d634138d-c276-4fc8-924b-40a0ea21d284}" = {
          installation_mode = "force_installed";
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/1password-x-password-manager/latest.xpi";
          private_browsing = true;
        };

        # Vimium: vim-style keyboard navigation. The id is the add-on's AMO
        # GUID and the URL is AMO's "latest" endpoint for its slug, so no
        # extension version is pinned here.
        "{d7742d87-e61d-4b78-b8a1-b469842139fa}" = {
          installation_mode = "force_installed";
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/vimium-ff/latest.xpi";
          private_browsing = true;
        };

        # uBlock Origin: the ad and tracker blocker, GPLv3, the full version
        # Firefox still allows (Chrome only gets the cut-down Lite). Its
        # built-in lists are left as they are; filters and settings are
        # profile state like the rest.
        "uBlock0@raymondhill.net" = {
          installation_mode = "force_installed";
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
          private_browsing = true;
        };
      };

      # Firefox's own password manager would compete with 1Password for every
      # login form. Off, so there is exactly one place credentials live.
      PasswordManagerEnabled = false;
      OfferToSaveLogins = false;
    };
  };

  # Make it the default browser, so `xdg-open` and every "log in with
  # browser" flow (Claude Code's OAuth, Spotify's login) land here rather than
  # in whatever the portal picks first.
  #
  # The entry starts the bare name `firefox`, so the default only holds for
  # callers that can find one on their PATH. For those that search system
  # directories only, ../../../modules/desktop/default.nix puts this same
  # package into the system profile too.
  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "text/html" = "firefox.desktop";
      "x-scheme-handler/http" = "firefox.desktop";
      "x-scheme-handler/https" = "firefox.desktop";
    };
  };
}
