# Where the working clone is, and whether generated config should point at it.
#
# Everything else in this repo builds config into /nix/store and symlinks it
# into $HOME, which is the right trade for a machine and the wrong one for a
# design loop: the store is read-only, so changing a colour means `rebuild`,
# and ~30 s per keystroke is not a loop. These two options are the exception,
# scoped as narrowly as possible.
{ lib, ... }:
{
  options.maxnix.dev = {
    clonePath = lib.mkOption {
      type = lib.types.str;
      default = "/home/max/maxnix";
      description = ''
        Absolute path to the working clone inside this machine.

        Named after the project, not the remote (2026-11-07): the system
        itself reads this path, so it should not change if the repo moves
        off GitHub or gains a mirror. Other repos keep the
        ~/repos/<host>/<owner>/<repo> layout; this one is the exception
        because the machine depends on it.

        The guest keeps its own clone rather than sharing the host's (see
        ../../hosts/t14s/vm.nix), and two things need to agree on where it is: `rebuild`,
        which builds from it, and liveConfig below, which points generated
        config at it. Declared once here so they cannot disagree.

        Runtime overrides still win where it makes sense — the shell tools
        read MAXNIX_FLAKE first and fall back to this.
      '';
    };

    liveConfig = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Point generated Quickshell config at the clone instead of copying it
        into the store, so edits take effect on save. Neovim's Lua
        (home/max/core/neovim.nix) follows the same switch.

        Quickshell watches the files it loaded and reloads on change —
        `watchFiles` defaults to true, and quickshell-core.qmltypes carries
        the `onReload`/`ReloadPopup` machinery to match. Aimed at a store
        path that machinery is inert, because store files never change. This
        is what stops preventing it.

        Off by default, and deliberately so: it makes the running system
        depend on a mutable path that may not exist. On a fresh install,
        before the clone is made, the symlink would simply dangle. It is
        turned on for the VM in ../../hosts/t14s/vm.nix, which is where development happens
        and where the clone is guaranteed by the workflow.

        What it costs: nothing can check the live content. The suites build
        `hostModules`, never the VM variant, so they keep testing the store
        copy — which is also what metal gets. Until a design is promoted back
        into the store, "it is in git" and "it is what the machine will boot"
        are two different claims.
      '';
    };
  };

  # Declared here, with the other dev options, so every host that imports the
  # user layer's core can evaluate ../../home/max/core/harlequin.nix. Where
  # it is on, the profiles come from sops, wired per host
  # (../../hosts/t14s/secrets.nix).
  options.maxnix.harlequin.profiles.enable = lib.mkEnableOption ''
    Harlequin's connection profiles, rendered from sops into
    ~/.config/harlequin/config.toml (see home/max/core/harlequin.nix)
  '';

  # The employer's build needs two kinds of login before it can fetch
  # anything: one for a Maven repository, one per container registry. Here
  # for the same reason as Harlequin's switch above; the consumer is
  # ../../home/max/core/credentials.nix, the secrets are wired per host
  # (../../hosts/t14s/secrets.nix).
  options.maxnix.dev.mavenCredentials.enable = lib.mkEnableOption ''
    the login for a private Maven repository, rendered from sops into
    coursier's ~/.config/coursier/credentials.properties
  '';

  # The employer's AWS: ~/.aws/config, which names the sign-in portal, the
  # account and the role, and holds no credential (those come from `aws sso
  # login`). Here for the same reason again; the consumer is
  # ../../home/max/core/dev.nix, the secret is wired per host
  # (../../hosts/t14s/secrets.nix).
  options.maxnix.dev.awsConfig.enable = lib.mkEnableOption ''
    ~/.aws/config, the whole file as one sops secret
  '';

  # And the kubeconfig for the employer's clusters: endpoints, CA
  # certificates and context names, no credential either (kubectl asks `aws
  # eks get-token` each time). Same consumer, same wiring.
  options.maxnix.dev.kubeConfig.enable = lib.mkEnableOption ''
    ~/.kube/config, the whole file as one sops secret, copied into place at
    activation so kubectx and kubens can still write to it
  '';

  # The employer's Grafana as a second MCP server for Claude Code, beside
  # grafana-local. Here for the same reason again; the consumer is
  # ../../home/max/core/claude.nix, the two secrets are wired per host
  # (../../hosts/t14s/secrets.nix).
  options.maxnix.claude.grafanaWork.enable = lib.mkEnableOption ''
    `grafana-work`, mcp-grafana against the employer's Grafana, its address
    and service-account token read from sops when the server starts
  '';

  # More MCP servers for Claude Code that belong to the employer: hosted
  # ones, each no more than a name and an address, signed in to through the
  # browser. Which they are would say what the employer runs, so the whole
  # list is one sops secret, wired per host (../../hosts/t14s/secrets.nix)
  # and handed to Claude Code by ../../home/max/core/claude.nix.
  options.maxnix.claude.workMcp.enable = lib.mkEnableOption ''
    Claude Code's hosted work MCP servers, their names and addresses read
    from one sops secret, `claude-work-mcp`, when a session starts
  '';

  options.maxnix.dev.containerRegistries = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = [
      "primary"
      "secondary"
    ];
    description = ''
      Private container registries Docker logs in to, by a name of our own
      choosing. Each is three sops secrets, `registry-<name>-host`, `-user`
      and `-password`; the names say nothing about which registries they
      are, and the hosts are secrets too, so the public repo does not show
      what the employer runs. Empty leaves Docker's configuration alone.
    '';
  };
}
