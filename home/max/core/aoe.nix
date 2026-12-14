# Agent of Empires (`aoe`), a tmux-based session manager for coding agents.
#
# From upstream's release binary, not built from source. nixpkgs does not
# carry aoe, and the first attempt here took it from upstream's own flake
# (2026-10-01 to 10-06). A flake like that is a build recipe, a Rust build in
# this case, and nothing serves its result: cache.nixos.org holds what
# nixpkgs builds, and upstream runs no cache. A GitHub runner starts with an
# empty store, so CI compiled aoe on every run, about 35 minutes of each
# (54 and 59 minutes with it, 20 and 21 without; README "Findings worth
# keeping").
#
# Every release ships a tarball per platform with its SHA-256 beside it, and
# that is what this unpacks. The binary is an ordinary glibc one needing
# zlib and libgcc, which autoPatchelfHook points at the store. A download and
# a patch, seconds either way.
#
# What that gives up: this runs what upstream's release pipeline built, not
# what these machines would build from the tagged source. The same footing
# as the other prebuilt programs here (1Password, Slack, Claude Code), and it
# runs as max, never as root. Pinned by hash, so it is the same bytes until
# the pin moves.
#
# The version and hash are in ./aoe.json so Renovate can maintain them: a
# regex manager bumps the version from upstream's GitHub releases, then
# ../../../scripts/renovate-aoe-rehash rewrites the hash (renovate.jsonc).
#
# aoe runs its sessions inside tmux, which ./tmux.nix installs and configures.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  pin = builtins.fromJSON (builtins.readFile ./aoe.json);

  aoe = pkgs.stdenv.mkDerivation {
    pname = "aoe";
    inherit (pin) version;

    src = pkgs.fetchurl {
      url = "https://github.com/agent-of-empires/agent-of-empires/releases/download/v${pin.version}/aoe-linux-amd64.tar.gz";
      inherit (pin) hash;
    };
    # The tarball has no top-level directory.
    sourceRoot = ".";

    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = [
      pkgs.zlib
      pkgs.stdenv.cc.cc.lib
    ];

    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      install -Dm755 aoe-linux-amd64 $out/bin/aoe
      install -Dm644 LICENSE THIRD_PARTY_NOTICES.md -t $out/share/doc/aoe
      cp -r licenses $out/share/doc/aoe/
      runHook postInstall
    '';

    # That the patched binary starts at all, and is the release the pin
    # names: a missing library would otherwise show only when aoe is run.
    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      $out/bin/aoe --version | grep -F ${lib.escapeShellArg pin.version}
      runHook postInstallCheck
    '';

    meta = {
      description = "Session manager for coding agents, on tmux";
      homepage = "https://github.com/agent-of-empires/agent-of-empires";
      license = lib.licenses.mit;
      sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
      platforms = [ "x86_64-linux" ];
      mainProgram = "aoe";
    };
  };

  # Tab completion, which the tarball does not carry: aoe prints it
  # (`aoe completion bash`), so it is generated once per build and
  # bash-completion loads the file on the first Tab, as ./shell.nix has it
  # for every program and ./dev.nix does for restish. The script is static:
  # subcommands and flags at every level, no session or profile names.
  #
  # A derivation beside the package and not a step in it: the binary cannot
  # run until autoPatchelfHook has patched it, and that hook runs after
  # everything the package's own phases could say, postFixup included (tried
  # there first, 2026-12-07: "cannot execute: required file not found").
  # aoe needs a HOME to start, and writes nothing into it for this.
  completions =
    pkgs.runCommand "aoe-completions" { nativeBuildInputs = [ pkgs.installShellFiles ]; }
      ''
        export HOME=$TMPDIR
        installShellCompletion --cmd aoe \
          --bash <(${lib.getExe aoe} completion bash)
      '';

  # What "delete" means. aoe's defaults (1.27.0) keep nearly everything: a
  # deleted session goes to a trash for 30 days
  # (`session.trash_retention_minutes`), its worktree into a sibling
  # `.aoe-trash` folder, and even a real delete leaves the git branch. A
  # session deleted here is meant to be gone, its branch with it.
  settings = {
    session.delete_to_trash = false;
    worktree.delete_branch_on_cleanup = true;
    # With no trash behind it a delete cannot be taken back, so it asks.
    # This had been switched off by hand while the trash still caught
    # mistakes.
    session.confirm_delete = true;

    # The two other values set by hand in aoe's settings screen, which until
    # 2026-12-07 existed only in this machine's config.toml.
    session.confirm_before_quit = false;
    acp.default_agent = "claude-code";

    # The binary is pinned in ./aoe.json and Renovate raises it; aoe cannot
    # replace a store path, so its own notice has nothing to offer.
    updates.update_check_mode = "off";

    # What a new session starts as. Of the 32 sessions on this machine on
    # 2026-12-07, 22 had a worktree and 22 ran in yolo mode, each switched
    # on by hand against a default of off.
    worktree.enabled = true;
    session.yolo_mode_default = true;

    # Enter on a session attaches its tmux, the whole terminal. That was
    # aoe's default until 1.28.0 made it live mode, where Enter stays on
    # the overview and Tab attaches; its migration (v074, on the first
    # start, 2026-12-14) rewrote the `tmux` every config.toml holds, a
    # deliberate one included, since aoe writes all keys and cannot tell
    # them apart. Declared so that the next such rewrite lasts only until
    # the next activation: a migration runs when aoe starts, after this is
    # merged, so it is put back, not prevented.
    session.default_attach_mode = "tmux";
  };

  # ~/.config/agent-of-empires/config.toml is aoe's own file: it rewrites it
  # whole (its settings screen, and any start that finds keys missing), so a
  # read-only store symlink would not do. The keys above are merged into the
  # writable file on activation instead, as ./claude.nix does for
  # settings.json: a declared key wins, everything else stays as aoe or the
  # user left it. A file holding only these keys is enough for aoe, which
  # reports them as "user value" (`aoe settings explain <key>`), measured
  # 2026-12-07.
  mergeSettings =
    pkgs.writers.writePython3 "aoe-merge-settings"
      {
        libraries = [ pkgs.python3Packages.tomlkit ];
      }
      ''
        import json
        import os
        import sys

        import tomlkit

        declared = json.loads(sys.argv[1])
        path = sys.argv[2]


        def merge(into, new):
            for key, value in new.items():
                if isinstance(value, dict):
                    if not isinstance(into.get(key), dict):
                        into[key] = tomlkit.table()
                    merge(into[key], value)
                else:
                    into[key] = value


        try:
            with open(path) as f:
                before = f.read()
        except FileNotFoundError:
            before = ""

        doc = tomlkit.parse(before)
        merge(doc, declared)
        after = tomlkit.dumps(doc)

        if after != before:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            tmp = path + ".hm-tmp"
            with open(tmp, "w") as f:
                f.write(after)
            os.replace(tmp, path)
      '';
in
{
  home.packages = [
    aoe
    completions
  ];

  home.activation.aoeSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${mergeSettings} ${lib.escapeShellArg (builtins.toJSON settings)} \
      "${config.xdg.configHome}/agent-of-empires/config.toml"
  '';
}
