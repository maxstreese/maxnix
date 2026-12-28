# Claude Code, and what ties it to this machine: telemetry into the local
# observability stack, its MCP servers, grafana-local, grafana-work and
# nixos, the employer's hosted ones from a sops secret, and my own
# rule, skill, status line and settings (./claude).
#
# Unfree: the allow-list entry is in ../../../modules/base/default.nix, next to
# where this layer is imported. Home Manager cannot declare it itself — with
# useGlobalPkgs it borrows the system's nixpkgs config.
{
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  observability = osConfig.maxnix.observability;

  # Claude Code's OpenTelemetry export, to the local Alloy in
  # ../../../modules/base/observability. A wrapper rather than session
  # variables, for two reasons: home.sessionVariables never reaches a
  # terminal here (see modules/base/default.nix), and system-wide
  # OTEL_* would redirect every program with an OpenTelemetry SDK, not just
  # this one. --set-default, so a single run can still override any of them.
  #
  # What is sent: metrics (cost, tokens, sessions, lines, edit decisions) and
  # events (each prompt, tool call, API request and error), with Bash
  # commands and file paths (OTEL_LOG_TOOL_DETAILS). Not the text of prompts
  # or responses — decided 2026-10-08; OTEL_LOG_USER_PROMPTS=1 would add it.
  #
  # Traces (beta, since 2026-10-09), into Tempo: interactive sessions root
  # each prompt in a claude_code.interaction span, with model requests and
  # tool calls under it and a tool's wait on a permission prompt as its own
  # span. `claude -p` has no interaction span; measured 2026-10-12, its
  # trace's root is the claude_code.llm_request itself.
  claudeWithTelemetry = pkgs.symlinkJoin {
    # claude-code's own pname, so the unfree allow-list entry for it (in
    # modules/base/default.nix, matched on pname) covers the wrapper.
    pname = "claude-code";
    inherit (pkgs.claude-code) version;
    paths = [ pkgs.claude-code ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/claude \
        --set-default CLAUDE_CODE_ENABLE_TELEMETRY 1 \
        --set-default OTEL_METRICS_EXPORTER otlp \
        --set-default OTEL_LOGS_EXPORTER otlp \
        --set-default OTEL_TRACES_EXPORTER otlp \
        --set-default CLAUDE_CODE_ENHANCED_TELEMETRY_BETA 1 \
        --set-default OTEL_EXPORTER_OTLP_PROTOCOL grpc \
        --set-default OTEL_EXPORTER_OTLP_ENDPOINT http://127.0.0.1:${toString observability.ports.otlpGrpc} \
        --set-default OTEL_EXPORTER_OTLP_METRICS_TEMPORALITY_PREFERENCE cumulative \
        --set-default OTEL_METRIC_EXPORT_INTERVAL 10000 \
        --set-default OTEL_LOG_TOOL_DETAILS 1
    '';
    inherit (pkgs.claude-code) meta;
  };

  # Wrapped to send telemetry when the observability stack is on.
  claude = if observability.enable then claudeWithTelemetry else pkgs.claude-code;

  # mcp-grafana against the local Grafana, with its write tools: the token
  # is an Editor's, so the agent can build dashboards to iterate on before
  # grafana-capture puts them in the repo (modules/base/observability,
  # grafana-mcp-token, for why Editor and not more). A separate server from
  # the employer's Grafana below, hence the name grafana-local
  # (plugin:hm:grafana-local in Claude Code, see below). Its token is issued
  # by the machine and readable only by this user; see grafana-mcp-token in
  # modules/base/observability.
  grafanaLocalMcp = pkgs.writeShellApplication {
    name = "grafana-local-mcp";
    runtimeInputs = [ pkgs.mcp-grafana ];
    text = ''
      # Its name, not 127.0.0.1: Grafana enforces its domain (see
      # modules/base/observability).
      export GRAFANA_URL=${observability.grafanaUrl}
      export GRAFANA_SERVICE_ACCOUNT_TOKEN_FILE=${observability.mcpTokenFile}
      exec mcp-grafana "$@"
    '';
  };

  # The same mcp-grafana against the employer's Grafana, as it was set up by
  # hand on the Ubuntu host. Where that Grafana is and the service account's
  # token are sops secrets (../../../hosts/t14s/secrets.nix), read from
  # /run/secrets when the server starts: only their paths are in the store,
  # and the repo, which is public, does not say whose Grafana it is.
  #
  # Write tools on, unlike a cautious default would have it: the service
  # account is an Admin there, by choice (2026-11-30), so an agent can change
  # dashboards, alert rules and silences that other people rely on. Told
  # apart from the local one by name, grafana-work.
  #
  # It answers only where the employer's network is reachable; without it
  # the server starts and every call fails.
  grafanaWorkMcp = pkgs.writeShellApplication {
    name = "grafana-work-mcp";
    runtimeInputs = [ pkgs.mcp-grafana ];
    text = ''
      GRAFANA_URL=$(cat ${osConfig.sops.secrets.grafana-work-url.path})
      export GRAFANA_URL
      export GRAFANA_SERVICE_ACCOUNT_TOKEN_FILE=${osConfig.sops.secrets.grafana-work-token.path}
      exec mcp-grafana "$@"
    '';
  };

  # The employer's hosted MCP servers (maxnix.claude.workMcp, on for t14s).
  # Each is a name and an https address, signed in to once through the
  # browser from /mcp, with the token kept by Claude Code in ~/.claude; no
  # credential is declared anywhere. They are not in mcpServers below
  # because that is written to the store and this repo, which is public and
  # does not say what the employer runs. So the list is one sops secret, a
  # JSON file in the shape `claude --mcp-config` reads
  # (../../../hosts/t14s/secrets.nix), and this second wrapper puts that
  # flag in front of every invocation.
  #
  # Measured 2026-12-28 with Claude Code 2.1.358: the flag is accepted
  # ahead of a subcommand (`claude --mcp-config=… mcp list`) and of a
  # prompt, and a session then lists the servers as needs-auth until signed
  # in. With `=`, because the option takes several values and, given a
  # space, would take the prompt that follows as another file. Such servers
  # go by their bare names, mcp__<name>__*, not plugin:hm:<name>, and
  # `claude mcp list` does not show them.
  #
  # Only where the file can be read, so a session still starts when the
  # secret is not there, a boot without the key for one.
  claudeWithWorkMcp =
    let
      servers = osConfig.sops.secrets.claude-work-mcp.path;
    in
    pkgs.symlinkJoin {
      pname = "claude-code";
      inherit (pkgs.claude-code) version;
      paths = [ claude ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/claude \
          --run 'if [ -r ${servers} ]; then set -- --mcp-config=${servers} "$@"; fi'
      '';
      inherit (pkgs.claude-code) meta;
    };

  # nixpkgs' mcp-nixos, with its fastmcp built without running fastmcp's
  # test suite. mcp-nixos builds its own fastmcp against the MCP SDK's 1.x
  # line (2.x breaks fastmcp-slim). SDK 1.30.0 gave a registered OAuth
  # client an `issuer` field, and fastmcp 3.4.7 compares what its OAuth
  # proxy stores with a snapshot taken before that
  # (test_storage_data_structure: `Left contains 1 more item: {'issuer':
  # None}`). Since the lock refresh of 2026-12-25 (PR #125) that failed the
  # build of the machine, and nixpkgs' build farm with it, so there is
  # nothing to download.
  #
  # The whole suite and not that one test, because once fastmcp is built
  # here its 5,800 tests run in every build that has not built it before,
  # and they do not hold still. On 2026-12-28, with the snapshot test
  # skipped, test_stateless_proxy failed one of three local builds
  # (`DID NOT RAISE ToolError`) and passed when the same derivation was
  # built again; with that one skipped too,
  # test_ping_middleware_registers_session failed in CI
  # (`anyio.BrokenResourceError`) on a derivation that had built locally.
  # What this gives up: nothing has run fastmcp's tests against this set of
  # dependencies. mcp-nixos uses a small part of it, a server over stdio,
  # and its own tests and import check still run against this fastmcp.
  #
  # Passed in as python3Packages because mcp-nixos derives its own set from
  # that argument. Listed in docs/blocked.toml (mcp-nixos-fastmcp-snapshot).
  mcpNixos = pkgs.mcp-nixos.override {
    python3Packages = pkgs.python3Packages.overrideScope (
      _: prev: {
        fastmcp = prev.fastmcp.overridePythonAttrs { doCheck = false; };
      }
    );
  };

  # The status line: model and context used, the 5-hour and 7-day limits,
  # cost and session time. The script is the one from the Ubuntu host; here
  # it is built with jq on its PATH and named by store path in the settings,
  # so it does not depend on what the profile happens to hold.
  statusLine = pkgs.writeShellApplication {
    name = "claude-statusline";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = builtins.readFile ./claude/statusline.sh;
  };

  # A session with some of my rules left out, and the probe that says
  # whether a rule is still needed; each script has its own account.
  # `claude` comes from the PATH on purpose: what is probed is the Claude
  # Code that is installed, wrapper and all.
  claudeWithout = pkgs.writeShellApplication {
    name = "claude-without";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnused
      pkgs.jq
    ];
    text = builtins.readFile ./claude/claude-without.sh;
  };
  claudeProbe = pkgs.writeShellApplication {
    name = "claude-probe";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.git
      pkgs.jq
    ];
    text = ''
      probes=${./claude/probes}
    ''
    + builtins.readFile ./claude/claude-probe.sh;
  };

  # `chat`: Claude Code for what belongs to no repository, in ~/chat
  # (2026-12-22). That work went to claude.ai or the desktop app's Chat
  # until then, whose web fetch and code execution run at Anthropic: they
  # reach nothing behind a login or the VPN and are refused by sites that
  # block Anthropic's addresses. Here the tools are this machine's.
  #
  # One directory because Claude Code keys transcripts and memory by the
  # directory a session starts in: every chat is then in one history,
  # `chat -r` to search and resume, `chat -c` for the last one, and none of
  # them among a repository's sessions. `claude` from the PATH, as above, so
  # it is the wrapper with telemetry. Outside aoe, whose sessions start as
  # git worktrees (./aoe.nix).
  #
  # **Gives up** what claude.ai keeps: the history on the phone, Projects,
  # voice, Research. /remote-control would bring back the first.
  chat = pkgs.writeShellApplication {
    name = "chat";
    text = ''
      mkdir -p "$HOME/chat/scratch"
      cd "$HOME/chat"
      exec claude "$@"
    '';
  };
in
{
  # Through Home Manager's programs.claude-code since 2026-11-10, so MCP
  # servers, settings, skills and the rest of ~/.claude can be declared here.
  programs.claude-code = {
    enable = true;

    # Claude Code, the `claude` CLI. First run: `claude` opens the browser
    # for OAuth against the same Claude account as the web app. The resulting
    # token is kept in ~/.claude, since Linux gets no keychain integration.
    # An API key via `op read` works too, if that is ever preferred.
    # Wrapped to send telemetry when the observability stack is on, and
    # again to load the employer's hosted MCP servers where those are on
    # (both above).
    package = if osConfig.maxnix.claude.workMcp.enable then claudeWithWorkMcp else claude;

    # ~/.claude/settings.json stays a writable file that `settings` (below)
    # is merged into on activation, rather than a read-only
    # store symlink: /config and "always allow" on a permission prompt write
    # there. Declared keys win, arrays whole (a declared permissions.allow
    # drops what Claude added since); a key no longer declared stays in the
    # file until deleted by hand.
    mutableSettings = true;

    # What I had set by hand on the Ubuntu host, declared 2026-11-16 so a
    # new machine has it from the first session and not from memory.
    #
    # Left out on purpose:
    #   hooks        aoe writes its own two (SessionStart, UserPromptSubmit)
    #                into the file. A declared `hooks` would replace them at
    #                every activation, since a declared key wins whole.
    #   skipDangerousModePermissionPrompt
    #                the host has it; it is a choice to make per machine, by
    #                hand, not one to publish for every host.
    #   env.MCP_PROTOCOL_NEGOTIATION = "legacy"
    #                on the host for a reason nobody remembers. Back only if
    #                an MCP server turns out to need it, with the reason.
    #   what the account brings (the Slack plugin, synced skills, the
    #   organisation's remote settings) and the login itself.
    settings = {
      # The trailer on commits Claude makes; the commit skill below refers
      # to it.
      attribution.commit = "Co-Authored-By: Claude <noreply@anthropic.com>";

      statusLine = {
        type = "command";
        command = lib.getExe statusLine;
      };

      tui = "fullscreen";
      idleCompaction = false;
      feedbackDrafts = "off";

      # Claude Code deletes a session's transcript 30 days after its last
      # use and it is then gone from /resume. Ten years instead: the
      # conversations are the state I rely on most, /home is backed up, and
      # they are text. 0 is not "never"; it fails validation.
      cleanupPeriodDays = 3650;

      # From Anthropic's own marketplace, which Claude Code knows without
      # being told. It downloads the plugin itself, so this one is not
      # pinned by the lock. marimo-pair, which the host also had, is not
      # carried over.
      enabledPlugins."duckdb-skills@claude-plugins-official" = true;
    };

    # ~/.claude/rules/git.md: never touch git history unless asked, and the
    # Jira id in commit subjects. Loaded in every project.
    rules.git = ./claude/git.md;

    # ~/.claude/rules/questions.md: a question gets an answer, not an edit
    # (2026-12-09). One rule per file and per behaviour, so each can be
    # left out by itself: `claude-without questions` for one session,
    # `claude-probe questions` to measure whether the current model still
    # needs it (./claude/claude-probe.sh has the numbers it was added on).
    # A rule that a probe shows to be unneeded goes, with its probe.
    rules.questions = ./claude/questions.md;

    # /commit: proposes messages as a choice list and commits the chosen
    # one. A directory, so the skill can grow files beside its SKILL.md.
    #
    # It tells Claude which git commands to run for context; until
    # 2026-12-07 the skill ran them itself (`!` lines, executed before
    # Claude reads anything), and a command that exits non-zero there
    # aborts the whole invocation. So /commit could not start in a
    # directory that only holds repositories, where `git status` exits 128.
    # The repository is now Claude's to find, from the argument, the
    # working directory or the conversation, and addressed with `git -C`.
    skills.commit = ./claude/commit;

    # Not in ~/.claude.json, which Claude Code rewrites constantly: the
    # module writes these into a plugin of its own, named `hm`, in the store
    # and linked into ~/.claude/skills. So a server shows up as
    # plugin:hm:<name> and its tools as mcp__plugin_hm_<name>__*, in every
    # project, and a rebuild changes or removes it.
    mcpServers = lib.mkMerge [
      (lib.mkIf observability.enable {
        grafana-local.command = lib.getExe grafanaLocalMcp;
      })
      (lib.mkIf osConfig.maxnix.claude.grafanaWork.enable {
        grafana-work.command = lib.getExe grafanaWorkMcp;
      })

      # mcp-nixos: NixOS options, nixpkgs packages and versions, Home Manager
      # options and the like, looked up instead of recalled. Most of what
      # Claude is asked to do on this machine is this repo, where a wrong
      # option name costs an evaluation to find out.
      #
      # It answers from the public indexes (search.nixos.org and others), not
      # from this flake: what it says an option is called is true of current
      # nixpkgs, not necessarily of the revision in flake.lock, and it knows
      # nothing of maxnix.* options. Each lookup is a request to those
      # services carrying the name searched for, and nothing else of the
      # session. On every host: it needs no service here.
      {
        nixos.command = lib.getExe mcpNixos;
      }
    ];
  };

  home.packages = [
    claudeWithout
    claudeProbe
    chat
  ];

  # What Claude is told in ~/chat, and what it may do there without asking.
  # Both are store symlinks: "always allow" on a prompt writes
  # settings.local.json beside this one, which stays the machine's own.
  home.file."chat/CLAUDE.md".source = ./claude/chat.md;

  # Looking things up is what a chat is for, so the web and the reading half
  # of the account's connectors do not prompt. Everything that changes
  # something still does: Bash (curl included), file edits, and the
  # connectors' sending and writing tools. Named one by one because a
  # connector's read and write tools share a prefix; one that is renamed
  # upstream goes back to prompting, nothing worse.
  home.file."chat/.claude/settings.json".text = builtins.toJSON {
    permissions.allow = [
      "WebSearch"
      "WebFetch"
      "mcp__claude_ai_Gmail__search_threads"
      "mcp__claude_ai_Gmail__get_thread"
      "mcp__claude_ai_Gmail__get_message"
      "mcp__claude_ai_Google_Calendar__list_calendars"
      "mcp__claude_ai_Google_Calendar__list_events"
      "mcp__claude_ai_Google_Calendar__search_events"
      "mcp__claude_ai_Google_Calendar__get_event"
      "mcp__claude_ai_Google_Drive__search_files"
      "mcp__claude_ai_Google_Drive__list_recent_files"
      "mcp__claude_ai_Google_Drive__get_file_metadata"
      "mcp__claude_ai_Google_Drive__read_file_content"
      "mcp__claude_ai_Slack__slack_search_public_and_private"
      "mcp__claude_ai_Slack__slack_search_channels"
      "mcp__claude_ai_Slack__slack_search_users"
      "mcp__claude_ai_Slack__slack_read_channel"
      "mcp__claude_ai_Slack__slack_read_thread"
    ];
  };

  # Until 2026-11-10 the server was registered once through `claude mcp add
  # --scope user`, which left an entry in ~/.claude.json pointing at
  # ~/.nix-profile/bin/grafana-local-mcp. That path is gone now, so the entry
  # would show as a second, failing grafana-local. Removed here, once; delete
  # this block when the VM and z690-wsl have both activated past it.
  home.activation.grafanaLocalMcpLegacy = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    # Checked by reading ~/.claude.json, not by asking `claude mcp get`:
    # starting claude takes seconds, and this runs in home-manager-max,
    # which login waits for — it put 2.5 s on every boot (2026-10-09).
    # claude itself only runs when the entry is actually there, bounded so
    # one that tries the network offline cannot hang it.
    if ${pkgs.jq}/bin/jq -e '.mcpServers["grafana-local"]' "$HOME/.claude.json" >/dev/null 2>&1; then
      run ${pkgs.coreutils}/bin/timeout 30 ${pkgs.claude-code}/bin/claude mcp remove --scope user grafana-local \
        || warnEcho "could not remove the old grafana-local MCP server from ~/.claude.json"
    fi
  '';
}
