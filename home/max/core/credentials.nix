# Logins the employer's build needs before it can fetch anything: a private
# Maven repository and private container registries.
#
# Both are sops secrets, hosts included, so the public repo shows neither the
# values nor which systems they belong to (../../../hosts/t14s/secrets.nix).
# sops rather than 1Password at the moment of use because nothing here can
# wait for a prompt: the readers are build daemons, an IDE's build server and
# Testcontainers, started from anywhere and long before anyone looks.
#
# Which of the two is on, and for which registries, is the host's choice
# (maxnix.dev.mavenCredentials, maxnix.dev.containerRegistries in
# ../../../modules/base/dev.nix).
{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  inherit (osConfig.maxnix.dev) mavenCredentials containerRegistries;

  secretPath = name: osConfig.sops.secrets.${name}.path;

  # Docker's credential-helper protocol, answered from the registries'
  # secrets: the action is the argument, `get` reads the server on stdin and
  # prints one JSON object. Docker asks for every registry it talks to, so
  # "not found" has to be the exact sentence its client recognises as "no
  # login for this one", or pulls from public registries would fail instead
  # of going anonymous.
  #
  # Read-only: `docker login` and `docker logout` are refused. A login
  # changes in 1Password and with `nix run .#secret-set`, not here.
  #
  # The values go through jq as files, never through the shell's own
  # quoting or an argument list.
  registryHelper = pkgs.writeShellApplication {
    name = "docker-credential-sops";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      # One line per registry: host file, user file, password file.
      registries=${
        lib.escapeShellArg (
          lib.concatMapStringsSep "\n" (
            name:
            lib.concatMapStringsSep " " (field: secretPath "registry-${name}-${field}") [
              "host"
              "user"
              "password"
            ]
          ) containerRegistries
        )
      }

      # Docker names a registry by host, or by URL for Docker Hub.
      hostOf() {
        local server=''${1#*://}
        printf '%s' "''${server%%/*}"
      }

      case "''${1:-}" in
        get)
          wanted=$(hostOf "$(cat)")
          while read -r host user password; do
            [ "$(hostOf "$(cat "$host")")" = "$wanted" ] || continue
            jq -n --arg server "$wanted" --rawfile user "$user" --rawfile password "$password" \
              '{ ServerURL: $server, Username: ($user | rtrimstr("\n")), Secret: ($password | rtrimstr("\n")) }'
            exit 0
          done <<< "$registries"
          echo "credentials not found in native keychain"
          exit 1
          ;;
        list)
          while read -r host user _; do
            jq -n --arg host "$(hostOf "$(cat "$host")")" --rawfile user "$user" \
              '{ ($host): ($user | rtrimstr("\n")) }'
          done <<< "$registries" | jq -s 'add // {}'
          ;;
        store | erase)
          echo "docker-credential-sops is read-only: logins are sops secrets, set with secret-set" >&2
          exit 1
          ;;
        *)
          echo "usage: docker-credential-sops get|list" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  # coursier reads this file by itself, and with it Mill, sbt, scala-cli and
  # whatever an IDE starts. Rendered by the system layer outside the store
  # and only linked from here, as Harlequin's profiles are (./harlequin.nix).
  xdg.configFile."coursier/credentials.properties" = lib.mkIf mavenCredentials.enable {
    source =
      config.lib.file.mkOutOfStoreSymlink
        osConfig.sops.templates."coursier-credentials.properties".path;
  };

  # One helper for every registry (credsStore), not one entry per registry
  # (credHelpers): those are keyed by hostname, and this file is in the
  # store. Docker's CLI, compose and Testcontainers all read it.
  home.packages = lib.mkIf (containerRegistries != [ ]) [ registryHelper ];
  home.file.".docker/config.json" = lib.mkIf (containerRegistries != [ ]) {
    text = builtins.toJSON { credsStore = "sops"; } + "\n";
  };
}
