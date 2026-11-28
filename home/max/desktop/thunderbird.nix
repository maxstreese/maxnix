# Thunderbird, for mail, with its accounts declared and their addresses kept
# out of the repo.
#
# Home Manager knows which preferences make an account (identity, IMAP and
# SMTP server, their ids and order) and writes them into the profile's
# user.js, which Thunderbird reads at every start. That would put the
# addresses into this public repo and the world-readable store. So each
# account is declared with a sops *placeholder* for an address, Home Manager
# builds its user.js text around the placeholders, and the system layer has
# sops render that text with the real values at activation, into
# /run/secrets/rendered (../../../hosts/t14s/secrets.nix). The file in the
# profile is a link to the rendered one. Same idea as Harlequin's profiles
# (../core/harlequin.nix), with Home Manager writing the template.
#
# All four accounts are Google's (the company's Workspace, a domain of my
# own on Google, two Gmail), so `flavor = "gmail.com"` is the whole server
# side: imap.gmail.com, smtp.gmail.com, OAuth2. Thunderbird ships its own
# Google OAuth client, so unlike the calendar accounts (README, "Calendar
# accounts are added by hand") no Cloud project is needed.
#
# What stays by hand, once per machine: signing in. The first start asks for
# each account's consent in a browser window; the tokens land in the profile
# (~/.thunderbird, on /home, so they survive the wiped root). Whether the
# company Workspace lets a third-party client in is IT's setting, not ours.
#
# user.js wins over anything changed in the UI at the next start, for the
# preferences it names: change an account here, not in Account Settings.
{
  config,
  lib,
  osConfig,
  ...
}:
let
  mail = osConfig.maxnix.mail.accounts;
in
{
  programs.thunderbird = {
    enable = true;

    profiles.${mail.profile} = {
      isDefault = true;
      accountsOrder = lib.mkIf mail.enable mail.names;
    };

    settings = {
      # No usage data to Mozilla, and no start page fetched from the web at
      # every launch.
      "datareporting.healthreport.uploadEnabled" = false;
      "datareporting.policy.dataSubmissionEnabled" = false;
      "mailnews.start_page.enabled" = false;
    };
  };

  accounts.email.accounts = lib.mkIf mail.enable (
    lib.genAttrs mail.names (name: {
      # The placeholder sops replaces, plus the marker that gets it past Home
      # Manager's "an address has an @" and is cut out again before
      # rendering (../../../modules/desktop/mail.nix).
      address = osConfig.sops.placeholder."mail-${name}-address" + mail.addressMarker;
      # The same name the commits carry (../core/git.nix).
      realName = "Max Streese";
      flavor = "gmail.com";
      primary = name == builtins.head mail.names;
      thunderbird.enable = true;
    })
  );

  # The rendered file in place of the one Home Manager would build: its text
  # is still what sops renders from, it just never becomes a store path.
  home.file.".thunderbird/${mail.profile}/user.js" = lib.mkIf mail.enable {
    source = config.lib.file.mkOutOfStoreSymlink osConfig.sops.templates."thunderbird-user.js".path;
  };

  # mailto: links, from the browser and everything else that asks xdg-open.
  xdg.mimeApps.defaultApplications."x-scheme-handler/mailto" = "thunderbird.desktop";
}
