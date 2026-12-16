# The 1Password desktop app as SSH agent and commit signer, and `op`.
#
# ── SSH agent ─────────────────────────────────────────────────────────────
#
# The desktop app can act as an SSH agent: keys live in the vault, the agent
# serves them, and every use is an unlock or a confirmation in the app. No
# key file ever lands on this disk. The app exposes the agent as a Unix
# socket at ~/.1password/agent.sock once "Use the SSH agent" is switched on
# in Settings → Developer — a one-time click, not something Nix can do.
#
# IdentityAgent in ssh_config rather than SSH_AUTH_SOCK in the environment:
# ssh honours it regardless of how the shell or the compositor session was
# started, and it does not fight gnome-keyring, whose own agent socket may
# or may not end up in SSH_AUTH_SOCK depending on the session. Git goes
# through ssh, so it inherits this for free.
#
# ── op, the CLI ───────────────────────────────────────────────────────────
#
# Installed system-wide by ../../../modules/gui/onepassword.nix. With "Integrate
# with 1Password CLI" switched on in the same Developer settings, `op` unlocks
# through the app instead of prompting for the account password, and
#   op read "op://Vault/Item/field"
#   op run --env-file=.env -- some-command
# become the way to hand a secret to anything CLI-shaped without writing it
# down. Shell completion is the only declarative part.
#
# Commit signing uses the same agent, below. The rest of git is in
# ../core/git.nix; on a machine without this app commits go unsigned.
#
# ── Which keys the agent offers ──────────────────────────────────────────
#
# agent.toml selects them. Without it the agent offers every key in every
# vault of every signed-in account, and servers cap authentication attempts,
# so that stops scaling once the vault fills up. Entries are offered in the
# order written, so the auth key comes first.
#
# `account` matters here and is easy to miss: a business account gives each
# member a Private vault too, so a bare `vault = "Private"` is ambiguous
# across two signed-in accounts. Naming the sign-in address settles it. The
# work key's entry does without, for the reason given beside it below.
#
# What agent.toml cannot do is choose a key per host — every listed key is
# offered to every server. If that ever matters, ssh_config does it, with an
# IdentityFile naming the public key plus IdentitiesOnly. Not done here: with
# two keys there is nothing to gain, and a wrong guess breaks authentication.
#
# ── Commit signing ───────────────────────────────────────────────────
#
# SSH rather than GPG: git has supported it since 2.34, GitHub, GitLab and
# Bitbucket all verify it, and the key can live in 1Password and be used
# without ever touching disk. The private half never leaves the vault; the
# agent above serves it and op-ssh-sign asks the app to sign.
#
# Everything below is a *public* key, which is not a secret, which is the
# only reason signing can be declared in a repo at all.
#
# Three keys exist, scoped along different axes:
#
#   auth     "GitHub SSH Auth (maxstreese)"    one account on one host
#   auth     the employer's Bitbucket          one account on one host
#   signing  "Git Signing (max@streese.com)"   one identity, every host
#
# The auth keys need no configuration here: with an agent, the server
# challenges and the agent offers keys until one is recognised, so nothing
# local has to say which key belongs to which host. Signing is the opposite —
# nobody challenges, so the key has to be named.
#
# The Bitbucket key (2026-12-16) is the employer's and lives in the business
# account, to leave with the job. Commits pushed there still go out as
# max@streese.com under the signing key: one identity, every host.
#
# `allowedSigners` is what makes local verification work. Without it even
# your own commits cannot be verified on this machine and you are trusting
# the forge's badge alone; Home Manager writes the file and points
# gpg.ssh.allowedSignersFile at it. `signByDefault` covers both
# commit.gpgSign and tag.gpgSign.
#
# When a second identity appears, it gets its own line in allowedSigners
# and its own key, selected per directory by `programs.git.includes`
# (../core/git.nix).
{ osConfig, ... }:
{
  programs.ssh = {
    enable = true;
    # Home Manager's legacy defaults would otherwise be written out and warn
    # about their own deprecation. We want a minimal config: this one line.
    enableDefaultConfig = false;
    settings."*".IdentityAgent = "~/.1password/agent.sock";
  };

  # The auth keys, for reference; the agent serves them and nothing here
  # needs to name them:
  #   GitHub     ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINwdtUM7OJgowEZ1bP8EDspvnvKJucZhmqkibDZ1srpz
  #   Bitbucket  ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIkpL3b/L57Io0zqDN37ju2plw3NvetASY/5dleSHW/Z
  #
  # The Bitbucket entry names its item by ID and gives no account: the item's
  # title holds the work address and the account's sign-in address the
  # employer's name, and this repo is public. Neither is needed. An ID is
  # exact, and only the business account has a vault called Employee, so the
  # ambiguity `account` settles for Private does not arise. Second, so both
  # auth keys are offered before the signing key.
  xdg.configFile."1Password/ssh/agent.toml".text = ''
    [[ssh-keys]]
    item = "GitHub SSH Auth (maxstreese)"
    vault = "Private"
    account = "my.1password.com"

    [[ssh-keys]]
    item = "ve2s54djyqxb24mrpxxblw4ibq"
    vault = "Employee"

    [[ssh-keys]]
    item = "Git Signing (max@streese.com)"
    vault = "Private"
    account = "my.1password.com"
  '';

  programs.git.signing = {
    format = "ssh";

    # The public half, as git wants it. The `key::` prefix is the current
    # spelling; a bare "ssh-ed25519 ..." still works but git's own docs
    # call that form deprecated.
    key = "key::ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICpkKkztOSruWMC2XiaEgTxn9atTVXws50qEN1cCuMpe";

    signByDefault = true;

    # op-ssh-sign from the very package the system installs, rather than a
    # second copy resolved from pkgs or a hardcoded /opt path as on a
    # conventional distribution.
    signer = "${osConfig.programs._1password-gui.package}/bin/op-ssh-sign";

    # Who this key speaks for. `namespaces="git"` restricts it to git
    # signatures, so the same key cannot be used to verify signatures made
    # for some other purpose.
    allowedSigners = ''
      max@streese.com namespaces="git" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICpkKkztOSruWMC2XiaEgTxn9atTVXws50qEN1cCuMpe
    '';
  };
}
