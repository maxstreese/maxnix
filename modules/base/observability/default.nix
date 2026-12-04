# The machine observing itself: metrics, logs, traces and (later)
# profiles, kept for months to years, for a person or an agent to dig into.
#
# ── Shape ────────────────────────────────────────────────────────────────
#
#   Claude Code ─OTLP─┐               ┌─ remote write ─► Prometheus  :19090
#   journald ─────────┤               │                      ▲ span metrics
#   node_exporter* ───┼─► Alloy ──────┼─ OTLP / push ─► Loki │      :13100
#   Beyla* (eBPF) ────┘   OTLP :14317 └─ OTLP ────────► Tempo ┘      :13200
#                              :14318                        ▲
#   (* built into Alloy)  UI   :12345     Grafana :13000 ────┘ ◄── mcp-grafana
#
# Everything listens on loopback only. That is the security model, not the
# firewall: ../../../tests/observability.nix turns the firewall off and checks
# that nothing is reachable from another machine anyway.
#
# ── Why these pieces (decided 2026-10-08) ────────────────────────────────
#
# The comparison is in the README's decision table; the short version:
#
#   Alloy        One binary for every input planned here: OTLP, the host's
#                metrics (node_exporter is compiled in), journald, eBPF
#                request and network telemetry (beyla.ebpf, since 2026-10-12)
#                and later profiling (pyroscope.ebpf), both GA in Alloy where
#                the OTel Collector's equivalents are not. nixpkgs builds it
#                with both.
#   Prometheus   Storage only — it scrapes nothing; Alloy pushes. Mimir would
#                add clustering, tenants and object storage, none of which one
#                machine needs, and the PromQL API is the same either way.
#   Loki         Weak at finding a record by an unindexed, high-cardinality
#                field such as Claude Code's session.id — but the cost of that
#                is the size of the streams a query selects, not of the store.
#                Claude Code's events arrive as their own stream
#                (service_name="claude-code", from service.name) at megabytes
#                a day, so a year of them scans quickly. Never make those IDs
#                labels; journald stays in separate streams.
#   Tempo        Traces: Claude Code's spans, one tree per prompt, with model
#                requests and tool calls as children (added 2026-10-09). Its
#                metrics generator also turns spans into Prometheus series
#                (traces_spanmetrics_*), so "how long do Bash calls take" is a
#                PromQL question, not a trace search.
#   Grafana      Dashboards, and the API mcp-grafana talks to, so an agent can
#                query everything above with PromQL, LogQL and TraceQL.
#
# ── Claude Code ──────────────────────────────────────────────────────────
#
# Its exporter settings are in ../../../home/max/core/claude.nix, as a wrapper around
# the `claude` binary rather than session variables: OTEL_* in the session
# would redirect every program with an OpenTelemetry SDK, not just this one.
# Its counters are set to cumulative there. Prometheus rejects OTLP deltas
# without an experimental flag, and on delta data the rate() an agent reaches
# for first gives wrong answers.
#
# ── Grafana: who can do what ─────────────────────────────────────────────
#
# Anonymous visitors are Viewers: browsing needs no login. Editing does — as
# admin, with the password from 1Password ("MaxNix Grafana Admin", one for
# every host), which `secret-set` puts into each host's sops file as
# `grafana-admin-password` (maxnix.observability.grafanaAdminPasswordFromSops,
# on for every host). Grafana applies admin_password only when it first
# creates its database, so it is also reset to that value before every
# start (grafana cli admin reset-admin-password): a value changed in
# 1Password reaches a machine whose database already exists, and a reset
# machine gets the same one back. Decrypted to /run/secrets, in memory,
# readable by grafana; nothing about it on disk.
#
# Decided 2026-11-08, reversing 2026-10-08, when the password was generated
# on the machine at first start and kept in /var/lib/grafana/admin-password,
# and kept out of sops precisely because Grafana would not apply a later
# value. The reset is what answers that. Test nodes, which hold no sops key,
# still generate one into that file, as before.
#
# enforce_domain makes Grafana answer only requests addressed to
# `grafana.localhost` and redirect everything else. Loopback stops other
# machines; this stops a web page in the local browser from reaching Grafana
# by DNS rebinding — a hostname of its own that resolves to 127.0.0.1 — and
# reading what an anonymous Viewer can, which includes Claude Code's Bash
# commands. So every URL for Grafana here names grafana.localhost, never
# 127.0.0.1.
#
# A name of its own and no port, http://grafana.localhost, since 2026-12-04:
# Caddy on loopback port 80 passes that one name on to Grafana. Until then
# it was http://localhost:13000, a port to remember, and to 1Password one
# site with everything else on localhost: it offered every local login for
# Grafana and Grafana's for every local page. Names under .localhost are
# loopback by RFC 6761, to browsers and to glibc here; the /etc/hosts line
# is for programs that resolve for themselves (Go: Alloy, mcp-grafana).
# Those and the scripts here go to Grafana's own port under the same name,
# which enforce_domain accepts (it compares the name, not the port), so
# only a person's browser depends on Caddy.
#
# ── Dashboards ───────────────────────────────────────────────────────────
#
# Plain Grafana JSON in ./dashboards, the format Grafana imports and exports,
# provisioned read-only (allowUiUpdates = false): the repo is the source of
# truth. Three ways in:
#
#   UI      log in as admin, build a dashboard, then `grafana-capture` (below)
#           writes it into the clone as JSON; review, commit, rebuild.
#   by hand edit the JSON. With maxnix.dev.liveConfig (the VM), a path unit
#           copies ./dashboards from the clone into Grafana's provisioning
#           directory on every change and Grafana rereads it within seconds —
#           no rebuild. Elsewhere the store copy is provisioned, as on metal.
#
#           Only while the clone has that directory. The guest's clone is its
#           own checkout and lags whatever the host deployed until it pulls;
#           without the directory (a fresh VM, a clone from before
#           2026-10-09) the deployed store copy is used instead, so a deploy
#           from the host never leaves Grafana empty. Once the directory is
#           there, the clone wins outright, deletions included — the same
#           rule as liveConfig for Quickshell.
#   agent   Claude Code queries real metric and label names through
#           grafana-local (read-only) and edits the JSON, same live loop.
#
# ── State ────────────────────────────────────────────────────────────────
#
# /var/lib/{prometheus2,loki,grafana}, Alloy's /var/lib/private/alloy (its
# journal read position and remote-write WAL) and Tempo's /var/lib/private/tempo
# are on /persist (../../metal/persistence.nix) and excluded from backups
# (../../metal/backup.nix): rebuildable in the sense that losing them costs
# history, not configuration.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.maxnix.observability;

  # Each program's usual port plus 10000, since 2026-12-04. On the usual
  # ones this stack, always on, held what every project's own stack asks
  # for: the employer's repositories each start grafana/otel-lgtm on 3000,
  # 9090, 4317 and 4318, and their programs send to localhost:4317. Two
  # cannot hold one port, and whatever of theirs sent to that address
  # while this stack had it was sending here. A project's files are shared
  # and this machine's are not, so this side moved, all of it by one rule
  # and not only the four. Above 10000 and below 32768, where the kernel starts
  # handing out ports for outgoing connections. Read by others as
  # config.maxnix.observability.ports; ../../../tests/observability.nix and
  # CLAUDE.md state the numbers themselves, on purpose: they are what a
  # person or an agent types.
  ports = {
    prometheus = 19090;
    loki = 13100;
    lokiGrpc = 19096;
    grafana = 13000;
    otlpGrpc = 14317;
    otlpHttp = 14318;
    tempo = 13200;
    tempoGrpc = 19095;
    # Tempo's own OTLP receiver, fed only by Alloy. Off 14317, which Alloy has.
    tempoOtlp = 14417;
    # Alloy's own UI, its default. Shows every component and what flows
    # between them — the first place to look when something does not arrive.
    # Not moved: nothing else asks for it.
    alloy = 12345;
    # Caddy, for http://grafana.localhost. The one usual port taken here,
    # which is the point of it: no port to type.
    proxy = 80;
  };

  prometheusUrl = "http://127.0.0.1:${toString ports.prometheus}";
  lokiUrl = "http://127.0.0.1:${toString ports.loki}";
  tempoUrl = "http://127.0.0.1:${toString ports.tempo}";
  # The name, not 127.0.0.1: see enforce_domain above. grafanaUrl is
  # Grafana itself, for programs; grafanaBrowserUrl goes through Caddy.
  grafanaHost = "grafana.localhost";
  grafanaUrl = "http://${grafanaHost}:${toString ports.grafana}";
  grafanaBrowserUrl = "http://${grafanaHost}";

  # Where the default route's gateway is kept for Alloy's probe, and the unit
  # that keeps it. See "The way out" in the Alloy config and the unit below.
  gatewayUnit = "default-gateway-address";
  gatewayFile = "/run/${gatewayUnit}/address";

  alloyConfig = pkgs.writeText "config.alloy" ''
    // ── Host metrics ─────────────────────────────────────────────────────
    // node_exporter, compiled into Alloy. Prometheus-shaped names
    // (node_cpu_seconds_total, …) are what dashboards and LLMs know best.
    prometheus.exporter.unix "host" {
      // On top of the defaults: per-unit state, process counts, and
      // pressure (PSI), which shows "the machine felt slow" better than
      // utilisation does.
      //
      // drm and wifi since 2026-12-02, after video calls that looked bad
      // with nothing recorded to say why: the GPU's load and memory
      // (node_drm_*, amdgpu on the ThinkPad) and the Wi-Fi link's signal,
      // bit rates and retries (node_wifi_station_*). Both read what any
      // user may read, and report nothing on a machine without such a
      // card or interface.
      enable_collectors = ["systemd", "processes", "pressure", "drm", "wifi"]
    }

    // CPU every 5 s, the rest every 15 s (2026-11-08). Load moves in seconds,
    // and 5 s shows what 15 s averages away; for the other ~1500 host series
    // it would only triple the disk over two years' retention. Two scrapes of
    // the same exporter, each keeping the other's complement, so no series is
    // written twice; up and scrape_* come from the 15 s one alone. The GPU's
    // load rides with the CPU: the kernel reports it as of the instant it is
    // read, so a sample every 15 s would miss most of a call.
    prometheus.scrape "host" {
      targets         = prometheus.exporter.unix.host.targets
      forward_to      = [prometheus.relabel.host_rest.receiver]
      scrape_interval = "15s"
    }
    prometheus.relabel "host_rest" {
      forward_to = [prometheus.remote_write.local.receiver]
      rule {
        source_labels = ["__name__"]
        regex         = "node_cpu_seconds_total|node_load(1|5|15)|node_pressure_cpu_waiting_seconds_total|node_procs_(running|blocked)|node_drm_gpu_busy_percent"
        action        = "drop"
      }
    }

    prometheus.scrape "host_cpu" {
      targets         = prometheus.exporter.unix.host.targets
      forward_to      = [prometheus.relabel.host_cpu.receiver]
      scrape_interval = "5s"
      // The default (10 s) may not exceed the interval: Alloy then refuses
      // the whole config at start, and only then (2026-11-08).
      scrape_timeout  = "4s"
    }
    prometheus.relabel "host_cpu" {
      forward_to = [prometheus.remote_write.local.receiver]
      rule {
        source_labels = ["__name__"]
        regex         = "node_cpu_seconds_total|node_load(1|5|15)|node_pressure_cpu_waiting_seconds_total|node_procs_(running|blocked)|node_drm_gpu_busy_percent"
        action        = "keep"
      }
    }

    // ── JVMs ─────────────────────────────────────────────────────────────
    // process-exporter, compiled into Alloy: CPU, memory, threads and I/O
    // of every `java` process, read from /proc, so it covers JVMs nobody set
    // up for monitoring — a build tool's daemon, the workers and tests it
    // forks, an IDE's build server. Those are what has eaten a machine
    // before, and none of them listens on a port, so Beyla below never sees
    // them. A JVM that does carry the OpenTelemetry agent reports its heap
    // and GC through the OTLP receiver further down; this is the outside
    // view, which needs nothing from the process.
    //
    // Grouped by main class, not by pid: the series then survive a restart
    // and their number stays at how many kinds of JVM there are. The main
    // class is the first argument that looks like one (dotted, last part
    // capitalised), which skips options and their values; a JVM started
    // another way (`-jar`) lands in "other".
    prometheus.exporter.process "jvm" {
      // A forked JVM is counted under its own main class, not its parent's.
      track_children = false
      // Per-thread series are named after threads, and a JVM numbers them.
      track_threads  = false
      // Resident memory is enough; smaps of a multi-gigabyte heap on every
      // scrape is not free.
      gather_smaps   = false

      matcher {
        name    = "{{.Matches.main}}"
        comm    = ["java"]
        cmdline = [" (?P<main>[a-z][A-Za-z0-9_]*(\\.[a-z_][A-Za-z0-9_]*)*\\.[A-Z][A-Za-z0-9_$]*)( |$)"]
      }
      matcher {
        name = "other"
        comm = ["java"]
      }
    }

    // Every 5 s, like the CPU: a build goes from idle to every core and back
    // within seconds. The job is "integrations/process": the exporter's
    // targets name it, as the host exporter's do ("integrations/unix"), and
    // a job_name here does not change that.
    prometheus.scrape "jvm" {
      targets         = prometheus.exporter.process.jvm.targets
      forward_to      = [prometheus.remote_write.local.receiver]
      scrape_interval = "5s"
      scrape_timeout  = "4s"
    }

    // The stack watching itself, so "why is Loki slow" has data too.
    prometheus.scrape "self" {
      targets = [
        {"__address__" = "127.0.0.1:${toString ports.alloy}",      "job" = "alloy"},
        {"__address__" = "127.0.0.1:${toString ports.prometheus}", "job" = "prometheus"},
        {"__address__" = "127.0.0.1:${toString ports.loki}",       "job" = "loki"},
        {"__address__" = "${grafanaHost}:${toString ports.grafana}", "job" = "grafana"},
        {"__address__" = "127.0.0.1:${toString ports.tempo}",      "job" = "tempo"},
      ]
      forward_to      = [prometheus.remote_write.local.receiver]
      scrape_interval = "60s"
    }
    ${lib.optionalString (cfg.scrapeTargets != { }) ''

      // Exporters a host adds for hardware only it has (scrapeTargets), every
      // 5 s like the CPU: a GPU reports utilisation as a snapshot, so a
      // burst between two scrapes is not seen at all.
      prometheus.scrape "host_extra" {
        targets = [
      ${
        lib.concatStrings (
          lib.mapAttrsToList (job: address: ''
            {"__address__" = "${address}", "job" = "${job}"},
          '') cfg.scrapeTargets
        )
      }  ]
        forward_to      = [prometheus.remote_write.local.receiver]
        scrape_interval = "5s"
        scrape_timeout  = "4s"
      }
    ''}

    // ── The way out: is the network there, and how slow ──────────────────
    // blackbox_exporter, compiled into Alloy: one ICMP echo every 5 s to
    // each address, as probe_success and probe_icmp_duration_seconds
    // (phase="rtt"), job "probe", label probe = the name here. Since
    // 2026-12-02, after video calls that looked bad: the Wi-Fi collector
    // above says how strong the link is, not whether packets get through.
    // Two hops tell the two questions apart. The router answers for the
    // link in the room; an address beyond it for the provider. Loss or
    // delay on both is the Wi-Fi, on the second alone it is further out.
    //
    // The router's address is whatever network the machine is on, so it is
    // read from a file that ${gatewayUnit}.service keeps current (below).
    // Polled: Alloy's default, fsnotify, stops seeing changes once the file
    // has been replaced by rename, which is how it is written (measured
    // with 1.22, 2026-12-02); polling also recovers when the file is
    // missing for a while.
    local.file "gateway" {
      filename       = "${gatewayFile}"
      detector       = "poll"
      poll_frequency = "5s"
    }
    prometheus.exporter.blackbox "net" {
      config = "{ modules: { icmp: { prober: icmp, timeout: 2s, icmp: { preferred_ip_protocol: ip4 } } } }"
      target {
        name    = "gateway"
        address = string.trim_space(local.file.gateway.content)
        module  = "icmp"
      }
    ${
      lib.concatStrings (
        lib.mapAttrsToList (
          name: address:
          "  target {\n    name    = \"${name}\"\n    address = \"${address}\"\n    module  = \"icmp\"\n  }\n"
        ) cfg.probes
      )
    }}
    // The exporter names each target's job integrations/blackbox/<name> and
    // its instance after the component. One job and the machine's name as
    // instance, like the host metrics, with the name as a label of its own.
    //
    // And the address pinged as a label, so that each router is a series of
    // its own. Without it they shared one, and that lost samples of every
    // kind: when the address changes, Alloy drops the old target and scrapes
    // a new one, and the old one's staleness markers follow about 10 s
    // later, stamped earlier than what the new one has written by then. In
    // one series that is an out-of-order sample; Prometheus answers the
    // whole write with 400 and Alloy drops the batch, several hundred
    // samples of anything. Found 2026-12-04: it failed the observability
    // suite about every other run (its one Claude Code metric was in such a
    // batch three times) and had cost t14s 2038 samples in two days, at
    // suspend and resume. Prometheus scraping for itself ignores such
    // markers; over remote write nothing does.
    discovery.relabel "net" {
      targets = prometheus.exporter.blackbox.net.targets
      rule {
        source_labels = ["job"]
        regex         = "integrations/blackbox/(.*)"
        target_label  = "probe"
      }
      rule {
        target_label = "job"
        replacement  = "probe"
      }
      rule {
        target_label = "instance"
        replacement  = constants.hostname
      }
      rule {
        source_labels = ["__param_target"]
        target_label  = "address"
      }
    }
    prometheus.scrape "net" {
      targets         = discovery.relabel.net.output
      forward_to      = [prometheus.remote_write.local.receiver]
      scrape_interval = "5s"
      scrape_timeout  = "4s"
    }

    prometheus.remote_write "local" {
      endpoint {
        url = "${prometheusUrl}/api/v1/write"
      }
    }

    // ── eBPF: what the servers on this machine do ────────────────────────
    // Beyla, compiled into Alloy. Request rates, errors and latency (HTTP,
    // gRPC, SQL, Redis…) for every process that listens on a port, without
    // touching it — dockerd, containers, whatever runs locally in
    // development — plus that process's CPU, memory and I/O, and byte
    // counts for the machine's network flows.
    //
    // Servers only, decided 2026-10-12 after a probe in the VM with
    // everything instrumented: short-lived clients (curl, nix, claude -p)
    // are gone before Beyla attaches, so instrumenting every process bought
    // desktop daemons, misdetections (osqueryd as a Couchbase database) and
    // uprobe errors, not the requests anyone asks about.
    //
    // Nor would it reach Claude Code. An interactive session lives long
    // enough and gets attached to, but Beyla skips its requests because it
    // exports OpenTelemetry itself; with that check off it saw only the
    // plaintext OTLP export to Alloy, never one call to the API, which is
    // encrypted inside the binary where its uprobes fail to attach. Four
    // prompts, measured in the VM, 2026-10-13. Claude Code's own telemetry
    // stays the source for Claude Code; Beyla adds nothing there.
    beyla.ebpf "servers" {
      // Meant to stop Beyla at start when a capability is missing. It did
      // not when CAP_PERFMON was removed (2026-10-12): Beyla started and
      // only logged "operation not permitted" loading its process watcher.
      // Kept for whatever it does check; what guards the capabilities is
      // ../../../tests/observability.nix, which fails on the missing metrics.
      enforce_sys_caps = true

      discovery {
        // Anything with a port open to listen on.
        instrument {
          open_ports = "1-65535"
        }
        // Not the stack itself: it would chart its own remote writes and
        // pushes, which its own metrics (scraped as "self" above) cover
        // better — and 586 of 831 Beyla series, about 70%, measured with
        // these exclusions removed in the VM, 2026-10-13. Alloy is excluded by
        // Beyla's own default. exe_path is matched against the whole command
        // line, hence the trailing *.
        exclude_instrument {
          exe_path = "*/bin/{prometheus,loki,tempo,grafana}*"
        }
        exclude_instrument {
          exe_path = "*/gpx_*"
        }
        // Nor Beyla itself. Since Alloy 1.21 it is a child listening on its
        // metrics port, run from a memfd ("/memfd:beyla (deleted)"), which
        // its default exclusion of *beyla misses. Instrumenting its own Go
        // binary ends in a failed tracefs fallback (uprobe_events is root's)
        // after up to 3.5 minutes on a slow CI runner, and discovery waits on
        // it: a server started meanwhile went unseen until then, which made
        // ../../../tests/observability.nix flaky (2026-10-25 to 10-29).
        exclude_instrument {
          exe_path = "/memfd:beyla*"
        }
      }

      metrics {
        features = ["application", "application_process", "network"]
        // What servers here plausibly speak. Not genai, which reads LLM
        // request bodies, nor dns, gpu, mqtt, memcached or couchbase.
        instrumentations = ["http", "grpc", "sql", "redis", "kafka", "mongo"]
        // Its default, stated: left empty, Beyla warns at every start.
        exemplar_filter = "always_off"
      }

      attributes {
        // Required by Alloy 1.17's decoder whenever `attributes` is present,
        // although the reference lists it as optional.
        kubernetes {
          enable = "false"
        }
        // Flows are packets, not processes: a socket filter sees addresses
        // and ports, never a PID or a hostname. By default they carry only
        // their direction. Addresses and the server's port make them
        // answerable ("how much went to 160.79.104.10:443"); the client's
        // ephemeral port would make every connection its own series.
        select {
          attr    = "beyla_network_flow_bytes"
          include = ["direction", "transport", "src.address", "dst.address", "server.port"]
        }
      }

      // osqueryd's own traffic is taken for Couchbase operations. Leaving
      // couchbase (and memcached) out of the instrumentations above does
      // not stop it: the kernel side classifies the packets regardless, and
      // the DB metrics, on for SQL, export whatever it found. Measured in
      // the VM, 2026-10-12. Nothing here speaks Couchbase.
      filters {
        application {
          attr      = "db.system.name"
          not_match = "couchbase"
        }
      }

      // Metrics only. Beyla's spans would be every request of every server
      // in Tempo; its request metrics answer the questions here, and
      // payload extraction (which can read Anthropic and OpenAI bodies)
      // stays at its default, off.
      output {}
    }

    prometheus.scrape "beyla" {
      targets         = beyla.ebpf.servers.targets
      // Beyla sets job and instance per service itself.
      honor_labels    = true
      forward_to      = [prometheus.remote_write.local.receiver]
      scrape_interval = "15s"
    }

    // ── journald ─────────────────────────────────────────────────────────
    // Its own streams, labelled by unit, so they never sit in the way of a
    // query for Claude Code's events.
    loki.relabel "journal" {
      forward_to = []

      rule {
        source_labels = ["__journal__systemd_unit"]
        target_label  = "unit"
      }
      rule {
        source_labels = ["__journal__systemd_user_unit"]
        target_label  = "user_unit"
      }
      rule {
        source_labels = ["__journal_priority_keyword"]
        target_label  = "level"
      }
      rule {
        source_labels = ["__journal_syslog_identifier"]
        target_label  = "identifier"
      }

      // Debug priority is the bulk of a busy journal and the least of its
      // value; it stays in journald itself for as long as journald keeps it.
      // Dropped here, on the label: loki.process's stage.drop only sees
      // values extracted from the line, so it could not do this.
      rule {
        source_labels = ["__journal_priority_keyword"]
        regex         = "debug"
        action        = "drop"
      }
    }

    loki.source.journal "journal" {
      forward_to    = [loki.write.local.receiver]
      relabel_rules = loki.relabel.journal.rules
      labels        = {"source" = "journald"}
      // How far back to read when there is no saved position — a first start,
      // or Alloy's state lost. Loki would refuse much older entries anyway.
      max_age       = "12h"
    }

    loki.write "local" {
      endpoint {
        url = "${lokiUrl}/loki/api/v1/push"
      }
    }

    // ── OTLP: Claude Code now, more later ────────────────────────────────
    otelcol.receiver.otlp "default" {
      grpc {
        endpoint = "127.0.0.1:${toString ports.otlpGrpc}"
      }
      http {
        endpoint = "127.0.0.1:${toString ports.otlpHttp}"
      }
      output {
        metrics = [otelcol.processor.batch.default.input]
        logs    = [otelcol.processor.batch.default.input]
        traces  = [otelcol.processor.batch.default.input]
      }
    }

    otelcol.processor.batch "default" {
      output {
        metrics = [otelcol.exporter.prometheus.local.input]
        logs    = [otelcol.exporter.otlphttp.loki.input]
        traces  = [otelcol.exporter.otlp.tempo.input]
      }
    }

    otelcol.exporter.otlp "tempo" {
      client {
        endpoint = "127.0.0.1:${toString ports.tempoOtlp}"
        tls {
          insecure = true
        }
      }
    }

    // Into the same remote write as the host metrics, with OTel names
    // translated the Prometheus way (dots to underscores, unit and _total
    // suffixes).
    otelcol.exporter.prometheus "local" {
      forward_to = [prometheus.remote_write.local.receiver]
    }

    // Loki's native OTLP endpoint rather than Alloy's Loki conversion: this
    // keeps every log attribute as structured metadata, queryable as a field
    // (`| session_id="…"`), and makes service.name the service_name label.
    otelcol.exporter.otlphttp "loki" {
      client {
        endpoint = "${lokiUrl}/otlp"
      }
    }
  '';

  # Validated at build time, the way the Loki module validates its own: a
  # typo here should fail `nix build`, not leave Alloy running its last good
  # config with a component quietly marked unhealthy.
  alloyConfigChecked =
    pkgs.runCommand "config.alloy"
      {
        nativeBuildInputs = [ pkgs.grafana-alloy ];
      }
      ''
        alloy validate ${alloyConfig}
        cp ${alloyConfig} $out
      '';

  # Tempo, single binary. WorkingDirectory is /var/lib/tempo (the module's
  # StateDirectory, DynamicUser, so /var/lib/private/tempo underneath).
  tempoDir = "/var/lib/tempo";
  tempoSettings = {
    server = {
      http_listen_address = "127.0.0.1";
      http_listen_port = ports.tempo;
      grpc_listen_address = "127.0.0.1";
      grpc_listen_port = ports.tempoGrpc;
      log_level = "warn";
    };
    # One instance gossiping with nobody, but memberlist starts anyway; on
    # loopback it listens nowhere it should not.
    memberlist = {
      bind_addr = [ "127.0.0.1" ];
      advertise_addr = "127.0.0.1";
    };
    distributor.receivers.otlp.protocols.grpc.endpoint = "127.0.0.1:${toString ports.tempoOtlp}";
    storage.trace = {
      backend = "local";
      wal.path = "${tempoDir}/wal";
      local.path = "${tempoDir}/blocks";
    };
    # Tempo 3.0's new components default to paths under /var/tempo, which
    # the module's sandbox does not let it write. Each one failed at start
    # ("mkdir /var/tempo: read-only file system") and took the OTLP receiver
    # and every query down with it (2026-10-09). All of them, from the 3.0.3
    # source, pointed into the state directory instead.
    live_store = {
      wal.path = "${tempoDir}/live-store/traces";
      shutdown_marker_dir = "${tempoDir}/live-store/shutdown-marker";
    };
    block_builder.wal.path = "${tempoDir}/block-builder/traces";
    backend_scheduler.local_work_path = "${tempoDir}/backend-scheduler";
    # The backend worker (compaction, retention) waited out a 30 s
    # finish-on-shutdown timeout at every stop, even idle — and caught in its
    # backoff, the whole 90 s until systemd killed it, which then cost a WAL
    # block on the next start (2026-10-09). Its jobs are built to be
    # interrupted; 5 s is plenty for one machine's blocks. The shorter
    # backoff ceiling keeps it from sleeping through a stop.
    backend_worker = {
      finish_on_shutdown_timeout = "5s";
      backoff.max_period = "15s";
    };

    # Span metrics into the same Prometheus. Only the span-metrics
    # processor: service graphs need more than one service to say anything.
    metrics_generator = {
      storage = {
        path = "${tempoDir}/generator/wal";
        remote_write = [ { url = "${prometheusUrl}/api/v1/write"; } ];
      };
      registry.external_labels.source = "tempo";
      # Tempo's default buckets stop at 16.384 s, sized for web requests.
      # Over 24 h on t14s, 47 % of claude_code.interaction spans and 5–7 % of
      # model requests and tool calls ran longer, so the dashboard's p95 read
      # exactly 16.384 s for four of five spans: the top bucket's edge, not a
      # measurement (2026-11-30). The same doubling carried on to ~70 min;
      # the list replaces the default, hence all of it. Eight more series per
      # span name.
      processor.span_metrics.histogram_buckets = [
        0.002
        0.004
        0.008
        0.016
        0.032
        0.064
        0.128
        0.256
        0.512
        1.024
        2.048
        4.096
        8.192
        16.384
        32.768
        65.536
        131.072
        262.144
        524.288
        1048.576
        2097.152
        4194.304
      ];
    };
    overrides.defaults = {
      metrics_generator.processors = [ "span-metrics" ];
      # Retention is an override in Tempo 3.0: the `compactor` block is gone
      # (compaction moved to the backend scheduler and worker), and the
      # default for every tenant is the one place covering both. Caught by
      # -config.verify, 2026-10-09.
      compaction.block_retention = cfg.tracesRetention;
    };
    usage_report.reporting_enabled = false;
  };
  tempoConfig = (pkgs.formats.yaml { }).generate "tempo.yaml" tempoSettings;
  # Validated at build time like Alloy's: `-config.verify` parses and checks
  # the config and exits without starting anything.
  tempoConfigChecked = pkgs.runCommand "tempo.yaml" { nativeBuildInputs = [ pkgs.tempo ]; } ''
    tempo -config.file=${tempoConfig} -config.verify=true
    cp ${tempoConfig} $out
  '';

  grafanaDir = config.services.grafana.dataDir;
  fromSops = cfg.grafanaAdminPasswordFromSops;
  adminPasswordFile =
    if fromSops then
      config.sops.secrets.grafana-admin-password.path
    else
      "${grafanaDir}/admin-password";

  # Sets the admin password to the one from sops before Grafana starts, with
  # the server's own homepath and config (read off its ExecStart, so the two
  # cannot point at different databases). On a fresh database the CLI
  # creates it first, admin_password included, and resets to the same value.
  grafanaConfigFile = lib.last (
    lib.splitString " " config.systemd.services.grafana.serviceConfig.ExecStart
  );
  resetAdminPassword = pkgs.writeShellScript "grafana-reset-admin-password" ''
    exec ${lib.getExe config.services.grafana.package} cli \
      --homepath ${grafanaDir} --config ${grafanaConfigFile} \
      admin reset-admin-password --password-from-stdin < ${adminPasswordFile}
  '';

  # See "Dashboards" above. The live copy is Grafana's own: the clone is
  # under /home/max, which the grafana user cannot read.
  dev = config.maxnix.dev;
  cloneDashboards = "${dev.clonePath}/modules/base/observability/dashboards";
  liveDashboards = "${grafanaDir}/dashboards-live";
  dashboardDir = if dev.liveConfig then liveDashboards else ./dashboards;

  # Established dashboards, alongside this repo's own (2026-11-08): taken
  # from grafana.com at a pinned revision and hash rather than copied into
  # ./dashboards, and provisioned read-only like the rest. Each uses
  # datasource and label variables of its own, so nothing in them is
  # rewritten. They replaced the repo's Host dashboard, which they cover:
  #
  #   Node Exporter Full (1860, rfmoz/grafana-dashboards, Apache-2.0): the
  #     standard view of node_exporter's metrics, CPU to filesystems, plus
  #     hardware: temperatures by chip, fans, cooling devices, power
  #     supply. Under WSL the hardware rows stay empty (no hwmon sensors
  #     reach the guest); on metal they fill. Pick job integrations/unix.
  #   Nvidia GPU Metrics (14574, utkuozdemir/nvidia_gpu_exporter, MIT): the
  #     exporter's own dashboard, for hosts with an NVIDIA GPU
  #     (../../../hosts/z690-wsl/windows.nix). Job nvidia-gpu.
  #
  # Pinned in ./upstream-dashboards.json, grafana.com id → name, revision
  # and hash. Renovate watches the revisions there (renovate.jsonc, the
  # grafana-dashboards datasource) and opens a PR when one is newer;
  # scripts/renovate-grafana-rehash then writes the new hash, by Renovate
  # or by hand.
  upstreamDashboards = pkgs.linkFarm "grafana-upstream-dashboards" (
    lib.mapAttrsToList (id: pin: {
      name = "${pin.name}.json";
      path = pkgs.fetchurl {
        url = "https://grafana.com/api/dashboards/${id}/revisions/${toString pin.revision}/download";
        inherit (pin) hash;
      };
    }) (builtins.fromJSON (builtins.readFile ./upstream-dashboards.json))
  );

  mcpTokenDir = "/var/lib/grafana-mcp";

  # grafana-capture [uid…] — write dashboards built in the UI into the clone.
  #
  # With no arguments, every dashboard that is not already provisioned from
  # the repo; with uids, exactly those. Written as ./dashboards/<slug>.json
  # minus the database's own id and version, which provisioning assigns. A
  # captured dashboard keeps its uid, so after the next rebuild provisioning
  # takes over the UI copy instead of showing it twice. Reads as admin: on a
  # dashboard built at the top level, Grafana 13's classic API
  # (/api/dashboards/uid/…) refuses a Viewer *service account* with 403,
  # "dashboards:read", although the dashboard grants Viewers View and an
  # anonymous Viewer gets it (measured 2026-10-13). mcp-grafana is not
  # affected: 1.2.0 reads dashboards through the newer Kubernetes-style API
  # (/apis/dashboard.grafana.app/…, "via k8s api" in its errors), which
  # lets the same token through, and the test checks that it does. A curl
  # with the token against the classic API is what gets the 403. The password is root-only, so it comes through sudo,
  # unless this already runs as root. Like dms-capture, it finds the clone by
  # MAXNIX_FLAKE or maxnix.dev.clonePath.
  capture = pkgs.writeShellApplication {
    name = "grafana-capture";
    runtimeInputs = [
      pkgs.curl
      pkgs.jq
      pkgs.git
    ];
    text = ''
      clone="''${MAXNIX_FLAKE:-${dev.clonePath}}"
      dest="$clone/modules/base/observability/dashboards"
      if [ ! -e "$clone/flake.nix" ]; then
        echo "grafana-capture: no flake.nix at $clone" >&2
        echo "set MAXNIX_FLAKE to where the clone is" >&2
        exit 1
      fi
      if [ -r ${adminPasswordFile} ]; then
        password=$(cat ${adminPasswordFile})
      else
        password=$(sudo cat ${adminPasswordFile})
      fi
      api() {
        curl -fsS -u "admin:$password" "${grafanaUrl}$1"
      }

      if [ $# -gt 0 ]; then
        uids=("$@")
      else
        mapfile -t uids < <(api "/api/search?type=dash-db&limit=5000" | jq -r '.[].uid')
      fi

      mkdir -p "$dest"
      captured=0
      for uid in "''${uids[@]}"; do
        d=$(api "/api/dashboards/uid/$uid")
        if [ $# -eq 0 ] && [ "$(jq -r '.meta.provisioned' <<<"$d")" = true ]; then
          continue
        fi
        slug=$(jq -r '.meta.slug' <<<"$d")
        jq '.dashboard | del(.id, .version)' <<<"$d" > "$dest/$slug.json"
        echo "captured $slug ($uid)"
        captured=$((captured + 1))
      done
      if [ "$captured" -eq 0 ]; then
        echo "grafana-capture: nothing to capture — every dashboard is already provisioned" >&2
      fi

      if [ -d "$clone/.git" ]; then
        echo
        git -C "$clone" status --short -- modules/base/observability/dashboards
        echo "review, then commit modules/base/observability/dashboards as usual" >&2
      fi
    '';
  };

  # nixpkgs links Alloy's journal reader against systemd-minimal-libs, which
  # is built without zstd — and NixOS compresses its journal with zstd. The
  # reader then opens the journal, skips every file it cannot decompress, and
  # reports itself healthy with zero lines read. Found 2026-10-08 by
  # ../../../tests/observability.nix: loki_source_journal_target_lines_total
  # stayed 0 with the probe line plainly in /var/log/journal, and
  # `strings libsystemd.so.0` in that library says "zstd support is not
  # compiled in".
  #
  # Alloy dlopen()s libsystemd through its RUNPATH, so pointing that at the
  # full systemd's libraries is the whole fix — a copy and a patchelf, not a
  # rebuild of Alloy. Listed in ../../../docs/blocked.toml.
  alloy =
    pkgs.runCommand "grafana-alloy-${pkgs.grafana-alloy.version}-journal-zstd"
      {
        nativeBuildInputs = [ pkgs.patchelf ];
        inherit (pkgs.grafana-alloy) meta;
      }
      ''
        cp -r --no-preserve=mode ${pkgs.grafana-alloy} $out
        chmod +x $out/bin/*
        patchelf --set-rpath "${lib.getLib pkgs.systemd}/lib:$(patchelf --print-rpath $out/bin/alloy)" \
          $out/bin/alloy
      '';
in
{
  options.maxnix.observability = {
    enable = lib.mkEnableOption "the local observability stack (Alloy, Prometheus, Loki, Grafana)";

    ports = lib.mkOption {
      type = lib.types.attrsOf lib.types.port;
      readOnly = true;
      default = ports;
      description = "The loopback ports the stack listens on, for whatever else has to name one. Set in this module.";
    };

    grafanaUrl = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = grafanaUrl;
      description = "Grafana itself, for programs: its name and its own port.";
    };

    grafanaBrowserUrl = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = grafanaBrowserUrl;
      description = "Grafana as a person opens it: the name alone, through Caddy.";
    };

    metricsRetention = lib.mkOption {
      type = lib.types.str;
      default = "2y";
      description = "How long Prometheus keeps metrics, as a Prometheus duration.";
    };

    logsRetention = lib.mkOption {
      type = lib.types.str;
      default = "8760h";
      description = "How long Loki keeps logs, in hours (Loki takes no `y` or `d`). 8760h is a year.";
    };

    tracesRetention = lib.mkOption {
      type = lib.types.str;
      default = "720h";
      description = "How long Tempo keeps traces, as a Go duration. 720h is 30 days.";
    };

    mcpTokenFile = lib.mkOption {
      type = lib.types.path;
      default = "${mcpTokenDir}/token";
      readOnly = true;
      description = ''
        Where the Grafana service-account token for mcp-grafana is written,
        owned by mcpTokenOwner. See home/max/core/claude.nix for the consumer.
      '';
    };

    mcpTokenOwner = lib.mkOption {
      type = lib.types.str;
      default = "max";
      description = "The user who runs Claude Code, and so mcp-grafana, and gets to read its token.";
    };

    scrapeTargets = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = {
        nvidia-gpu = "127.0.0.1:9835";
      };
      description = ''
        Further exporters on this machine for Alloy to scrape every 5 s, as
        job name → host:port. For hardware only some hosts have, such as a
        GPU (../../../hosts/z690-wsl/windows.nix); each exporter listens on
        loopback like the rest of the stack.
      '';
    };

    probes = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {
        internet = "1.1.1.1";
      };
      description = ''
        Addresses Alloy pings every 5 s, as name → address, besides the
        default route's gateway, which is always probed as `gateway`. Each
        becomes `probe_success` and `probe_icmp_duration_seconds` with
        `probe` = the name. One address beyond the router by default:
        1.1.1.1, anycast and near from anywhere, so its round trip is the
        provider's and not one distant server's.
      '';
    };

    grafanaAdminPasswordFromSops = lib.mkEnableOption ''
      Grafana's admin password from the host's sops file
      (`grafana-admin-password`, filled from 1Password with `secret-set`),
      reset to it before every Grafana start. On for every host; off on test
      nodes, which hold no sops key and generate one instead
    '';
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ capture ];

    sops.secrets = lib.mkIf fromSops {
      grafana-admin-password = {
        owner = "grafana";
        restartUnits = [ "grafana.service" ];
      };
    };
    systemd.services.grafana.serviceConfig.ExecStartPre = lib.mkIf fromSops (
      lib.mkAfter [ "${resetAdminPassword}" ]
    );

    services.alloy = {
      enable = true;
      package = alloy;
      configPath = alloyConfigChecked;
      extraFlags = [
        # Alloy otherwise reports which components are in use to Grafana Labs.
        "--disable-reporting"
        # Since 1.21, pprof on also gives the Beyla child a pprof listener of
        # its own, on every interface (BEYLA_PROFILE_PORT takes no address).
        # Nothing here profiles Alloy.
        "--server.http.enable-pprof=false"
      ];
    };

    # The default route's gateway, in a file, for Alloy's probe of the router.
    # Alloy cannot ask for it: its exporter takes a fixed address or name,
    # and the name that means "the gateway", _gateway, comes from
    # nss-myhostname, which Alloy's Go resolver does not consult (it sent the
    # name to DNS and got nothing; tried 2026-12-02). So `ip monitor` waits
    # for the routing table to change and the address is written again each
    # time, by rename so a reader never sees half a file. Written once before
    # the unit counts as started, which is what Alloy's ordering below waits
    # for. Until there has been a default route it holds 192.0.2.1, from the
    # range reserved for documentation: an address must be there, and this
    # one never answers, so the probe fails, which is the truth. When the
    # route goes away the last router stays in the file: with no route a
    # ping to it fails just the same, and a laptop that sleeps and wakes on
    # the same network then never changes the probe's target at all (until
    # 2026-12-04 it went to 192.0.2.1 and back, two changes of target per
    # sleep; see the relabelling above for what a change costs). Any event
    # looks again, and only a different address is written.
    systemd.services.${gatewayUnit} =
      let
        write = pkgs.writeShellScript "write-default-gateway" ''
          gateway=$(${pkgs.iproute2}/bin/ip -4 route show default \
            | ${pkgs.gawk}/bin/awk '{ for (i = 1; i < NF; i++) if ($i == "via") { print $(i + 1); exit } }')
          current=$(cat ${gatewayFile} 2>/dev/null)
          gateway=''${gateway:-''${current:-192.0.2.1}}
          if [ "$current" != "$gateway" ]; then
            echo "$gateway" > ${gatewayFile}.new
            mv ${gatewayFile}.new ${gatewayFile}
          fi
        '';
      in
      {
        description = "Default route's gateway, kept in ${gatewayFile}";
        wantedBy = [ "multi-user.target" ];
        before = [ "alloy.service" ];
        serviceConfig = {
          DynamicUser = true;
          RuntimeDirectory = gatewayUnit;
          # Kept across a restart of this unit, so Alloy is never without it.
          RuntimeDirectoryPreserve = true;
          ExecStartPre = write;
          ExecStart = pkgs.writeShellScript "watch-default-gateway" ''
            ${pkgs.iproute2}/bin/ip -4 monitor route | while read -r _; do
              ${write}
            done
          '';
          Restart = "always";
          RestartSec = 5;
        };
      };
    systemd.services.alloy.wants = [ "${gatewayUnit}.service" ];

    # Started after its sinks, so stopped before them. Unordered, shutdown
    # stopped all three at once, and Alloy then spent its whole one-minute
    # flush deadline trying to deliver its last samples to a Prometheus that
    # was already gone — every shutdown took a minute longer, VM and metal
    # alike ("task shutdown is taking longer than expected", 2026-10-09).
    # Ordering only: Alloy still runs if either of them does not.
    systemd.services.alloy.after = [
      "prometheus.service"
      "loki.service"
      "tempo.service"
    ];

    # What beyla.ebpf needs, as capabilities on Alloy's dynamic user rather
    # than running it as root: loading eBPF programs (BPF, PERFMON), reading
    # other users' processes and their binaries to find what to attach to
    # (SYS_PTRACE, DAC_READ_SEARCH, CHECKPOINT_RESTORE for /proc/*/map_files),
    # and the flows' socket filter (NET_RAW). Beyla's own list for application
    # observability, minus SYS_ADMIN: without it Beyla 3.9.8 reports only
    # "Go context propagation at library level disabled", which nothing
    # here uses, and request metrics arrive all the same (measured in the
    # VM, 2026-10-12). Without CAP_PERFMON, application metrics stop
    # entirely; the test catches that, enforce_sys_caps above did not.
    #
    # As a non-root user it cannot create its pin directory in the root-only
    # /sys/fs/bpf, warns, and runs without pinned maps; it uses none of the
    # features they serve. But a pin left there by anything running as root
    # (/sys/fs/bpf/otel, 0600 root) makes it stop tracing processes with
    # "load pinned map: permission denied" while flows carry on — so do not
    # run Beyla or OBI as root on this machine, or remove that directory
    # after.
    #
    # Also left without a cache directory on purpose: Beyla extracts a Java
    # agent there to inject into JVMs that listen on a port, for their TLS
    # traffic. Loading an agent into someone's JVM is a different order of
    # intrusion from watching it from the kernel, so it logs "unable to
    # inject OBI java agent" and does not.
    #
    # The bounding set is the same list, and Alloy needs it since 1.21: Beyla
    # runs as a child there, and Alloy raises as ambient for it every cap on
    # its own list that is already inheritable, without checking it is also
    # permitted. systemd leaves cap_sys_admin and cap_setpcap inheritable
    # beyond what AmbientCapabilities grants (measured in a test VM,
    # systemd 262, 2026-10-26), so raising cap_sys_admin failed with EPERM
    # and Beyla never started. Bounding the set to the six clears the extra
    # inheritable bits.
    systemd.services.alloy.serviceConfig =
      let
        caps = [
          "CAP_BPF"
          "CAP_PERFMON"
          "CAP_SYS_PTRACE"
          "CAP_DAC_READ_SEARCH"
          "CAP_CHECKPOINT_RESTORE"
          "CAP_NET_RAW"
        ];

        # Alloy does not depend on ${gatewayUnit} having worked. A file its
        # local.file cannot read when Alloy starts is not one failed
        # component: Alloy exits ("Failed to build component"), and with it
        # go the logs, the host metrics and the OTLP receiver. Seen
        # 2026-12-02 by stopping that unit from writing, which took the
        # whole suite down at its first wait for the OTLP port. So Alloy's own
        # start puts the never-answering address there if nothing is: the
        # router's probe then fails and everything else runs. As root ("+",
        # which also sets the capability lists here aside for this one
        # command), since the directory is the other unit's; that unit takes
        # it over again when it starts.
        ensureGatewayFile = pkgs.writeShellScript "ensure-default-gateway-file" ''
          if [ ! -s ${gatewayFile} ]; then
            mkdir -p "$(dirname ${gatewayFile})"
            echo 192.0.2.1 > ${gatewayFile}
          fi
        '';
      in
      {
        AmbientCapabilities = caps;
        CapabilityBoundingSet = caps;
        ExecStartPre = [ "+${ensureGatewayFile}" ];
      };

    services.tempo = {
      enable = true;
      configFile = tempoConfigChecked;
    };

    # A ceiling on stopping, as a guard rail rather than a fix. With
    # backend_worker above, Tempo stops in about 5 s — but once in roughly
    # seven stops (2026-10-12, VM shutdowns and test restarts) something
    # after the worker still hung until systemd's 90 s kill, and it would not
    # reproduce on demand. Within the first 100 ms of a stop Tempo has already
    # cut everything it holds to its WAL ("done cutting all instances to
    # WAL"); what follows is ring and scheduler teardown. So a kill at 20 s
    # costs nothing that matters, and a hang costs 20 s instead of 90.
    systemd.services.tempo.serviceConfig.TimeoutStopSec = "20s";

    services.prometheus = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = ports.prometheus;
      retentionTime = cfg.metricsRetention;
      # Alloy pushes; nothing is scraped from here.
      extraFlags = [ "--web.enable-remote-write-receiver" ];
    };

    services.loki = {
      enable = true;
      configuration = {
        auth_enabled = false;
        analytics.reporting_enabled = false;

        server = {
          http_listen_address = "127.0.0.1";
          http_listen_port = ports.loki;
          grpc_listen_address = "127.0.0.1";
          grpc_listen_port = ports.lokiGrpc;
          log_level = "warn";
        };

        # Single binary, one replica, no ring to gossip about: an in-memory
        # ring needs no memberlist port, so there is nothing more to listen.
        common = {
          path_prefix = config.services.loki.dataDir;
          replication_factor = 1;
          instance_addr = "127.0.0.1";
          ring.kvstore.store = "inmemory";
          storage.filesystem = {
            chunks_directory = "${config.services.loki.dataDir}/chunks";
            rules_directory = "${config.services.loki.dataDir}/rules";
          };
        };

        schema_config.configs = [
          {
            from = "2026-10-01";
            store = "tsdb";
            object_store = "filesystem";
            schema = "v13";
            index = {
              prefix = "index_";
              period = "24h";
            };
          }
        ];

        # Retention is off unless the compactor is told to apply it — by
        # default Loki keeps everything forever.
        compactor = {
          working_directory = "${config.services.loki.dataDir}/compactor";
          retention_enabled = true;
          delete_request_store = "filesystem";
        };

        limits_config = {
          retention_period = cfg.logsRetention;
          # Loki refuses a query spanning more than 30 d 1 h by default,
          # and the Claude Code dashboard sums cost and tokens from events
          # over whatever range is selected (2026-11-30). Everything kept
          # may be asked for; a year in one query is slow, not refused.
          max_query_length = cfg.logsRetention;
          # What the OTLP endpoint stores log attributes in.
          allow_structured_metadata = true;
          volume_enabled = true;
        };
      };
    };

    # http://grafana.localhost, for the browser; why is at the top. Only that
    # name is served: a request for any other gets Caddy's empty answer,
    # so a page that resolves a name of its own to 127.0.0.1 reaches nothing
    # here either. Plain HTTP, which browsers accept as secure on loopback.
    # No admin endpoint (one more port, and nothing reloads it: a changed
    # configuration restarts the unit), and no access log (Grafana's pages
    # poll all day).
    networking.hosts."127.0.0.1" = [ grafanaHost ];
    services.caddy = {
      enable = true;
      enableReload = false;
      globalConfig = ''
        admin off
        auto_https off
      '';
      virtualHosts."http://${grafanaHost}:${toString ports.proxy}" = {
        listenAddresses = [
          "127.0.0.1"
          "::1"
        ];
        logFormat = "output discard";
        extraConfig = "reverse_proxy 127.0.0.1:${toString ports.grafana}";
      };
    };

    services.grafana = {
      enable = true;

      # Grafana 13 no longer bundles even its core datasources: without these
      # it logs "plugin prometheus not found" and tries to download them from
      # grafana.com at every start (found 2026-10-08, in the test's offline
      # VM). Declared, they come from nixpkgs, pinned like everything else,
      # and the module turns the background installer off. The Drilldown
      # apps are Grafana's query-less browsers for metrics, logs and traces.
      declarativePlugins = with pkgs.grafanaPlugins; [
        prometheus
        loki
        tempo
        grafana-metricsdrilldown-app
        grafana-exploretraces-app
        grafana-lokiexplore-app
      ];

      settings = {
        server = {
          http_addr = "127.0.0.1";
          http_port = ports.grafana;
          domain = grafanaHost;
          # Where its own links and redirects point: the address a person
          # uses, without the port.
          root_url = "${grafanaBrowserUrl}/";
          enforce_domain = true;
        };
        "auth.anonymous" = {
          enabled = true;
          org_role = "Viewer";
        };
        security = {
          admin_user = "admin";
          admin_password = "$__file{${adminPasswordFile}}";
          # Encrypts secrets Grafana stores in its database. Generated with the
          # admin password (below): none of the datasources here has a secret,
          # so losing it costs nothing.
          secret_key = "$__file{${grafanaDir}/secret-key}";
        };
        users.allow_sign_up = false;
        analytics = {
          reporting_enabled = false;
          check_for_updates = false;
          check_for_plugin_updates = false;
          feedback_links_enabled = false;
        };
        news.news_feed_enabled = false;
        # At info it was the loudest unit in the VM's journal by far — 1881
        # lines in its first hour (2026-10-09), every request and index
        # rebuild — and all of that lands in Loki.
        log.level = "warn";
        # Otherwise it fetches plugin-signing keys from grafana.com at start.
        # Plugins come from nixpkgs here (declarativePlugins above).
        plugins.public_key_retrieval_disabled = true;
      };

      provision = {
        enable = true;
        datasources.settings = {
          apiVersion = 1;
          datasources = [
            {
              # Type `prometheus`: the type mcp-grafana's Prometheus tools
              # look for.
              name = "Prometheus";
              uid = "prometheus";
              type = "prometheus";
              url = prometheusUrl;
              isDefault = true;
              jsonData.timeInterval = "15s";
            }
            {
              name = "Loki";
              uid = "loki";
              type = "loki";
              url = lokiUrl;
            }
            {
              name = "Tempo";
              uid = "tempo";
              type = "tempo";
              url = tempoUrl;
            }
          ];
        };
        dashboards.settings.providers = [
          {
            name = "maxnix";
            folder = "maxnix";
            options.path = dashboardDir;
            # The source of truth is this repo; edits in the UI are for
            # experimenting and are not saved back.
            allowUiUpdates = false;
          }
          {
            # From grafana.com, pinned (upstreamDashboards above). Not part
            # of the live loop: they are not edited here.
            name = "upstream";
            folder = "maxnix";
            options.path = upstreamDashboards;
            allowUiUpdates = false;
          }
        ];
      };
    };

    # Grafana's admin password and secret key, made once on this machine
    # before Grafana first starts, and kept with its database. Readable by
    # grafana (which reads them through $__file{}) and root, nobody else.
    systemd.services.grafana-secrets = {
      description = "Create Grafana's admin password and secret key";
      wantedBy = [ "grafana.service" ];
      before = [ "grafana.service" ];
      path = [ pkgs.coreutils ];
      serviceConfig.Type = "oneshot";
      script = ''
        install -d -o grafana -g grafana -m 0700 ${grafanaDir}
        # The admin password comes from sops where it can; a file left by the
        # time it was generated here goes.
        ${lib.optionalString fromSops "rm -f ${grafanaDir}/admin-password"}
        for f in ${lib.optionalString (!fromSops) adminPasswordFile} ${grafanaDir}/secret-key; do
          if [ ! -s "$f" ]; then
            (umask 077; tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 32 > "$f")
            chown grafana:grafana "$f"
          fi
        done
      '';
    };

    # The live dashboard loop, VM only (see "Dashboards" above). A path unit
    # watching the clone's ./dashboards — its contents, and it appearing or
    # disappearing — and a copy into Grafana's own directory on every change:
    # from the clone while it has the directory, from the store otherwise.
    # Deletions included, so removing a file removes the dashboard.
    systemd.paths.grafana-dashboards-live = lib.mkIf dev.liveConfig {
      wantedBy = [ "multi-user.target" ];
      pathConfig = {
        PathChanged = cloneDashboards;
        Unit = "grafana-dashboards-live.service";
      };
    };
    systemd.services.grafana-dashboards-live = lib.mkIf dev.liveConfig {
      description = "Copy the clone's (or the deployed) dashboards to Grafana";
      wantedBy = [ "grafana.service" ];
      before = [ "grafana.service" ];
      after = [ "grafana-secrets.service" ];
      path = [ pkgs.coreutils ];
      serviceConfig.Type = "oneshot";
      script = ''
        if [ -d ${cloneDashboards} ]; then
          src=${cloneDashboards}
        else
          src=${./dashboards}
        fi
        echo "dashboards from $src"

        # In place, file by file. This used to replace the whole directory,
        # leaving a moment with none at all, and a deleted dashboard then
        # stayed in Grafana in one test run of two (2026-10-09) — most likely
        # Grafana scanning in that moment. In place, it has not recurred.
        install -d -o grafana -g grafana -m 0750 ${liveDashboards}
        for f in ${liveDashboards}/*.json; do
          [ -e "$f" ] || continue
          [ -e "$src/''${f##*/}" ] || rm -f "$f"
        done
        for f in "$src"/*.json; do
          [ -e "$f" ] || continue
          install -o grafana -g grafana -m 0640 "$f" ${liveDashboards}/
        done
      '';
    };

    # An Editor service account for mcp-grafana, and a token for it. Grafana
    # provisioning cannot create either, so this does, through the API, after
    # every Grafana start. The token lives in /var/lib/grafana-mcp, which is
    # NOT persisted: a fresh boot just makes a new one and removes the old,
    # so no token outlives the machine state that issued it.
    #
    # Editor, not Viewer (2026-11-08): the agent builds dashboards with you
    # in Grafana itself, you look and it changes them, and only a finished
    # one goes into the repo through grafana-capture. Editor covers
    # dashboards, folders, Explore and alerting; the dashboards provisioned
    # from ./dashboards stay read-only to it (allowUiUpdates = false), which
    # the test checks. Not Admin: this token sits where Claude Code reads it,
    # and Admin would add users, tokens, datasources and plugins, none of
    # which dashboard work needs. The role is set on every run, so an
    # account created earlier as Viewer is raised in place.
    systemd.services.grafana-mcp-token = {
      description = "Issue a Grafana service-account token for mcp-grafana";
      after = [
        "grafana.service"
        "grafana-secrets.service"
      ];
      requires = [ "grafana.service" ];
      wantedBy = [ "grafana.service" ];
      path = [
        pkgs.curl
        pkgs.jq
        pkgs.coreutils
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        Restart = "on-failure";
        RestartSec = "15s";
        StateDirectory = "grafana-mcp";
        StateDirectoryMode = "0755";
      };
      script = ''
        set -euo pipefail
        url=${grafanaUrl}
        token=${cfg.mcpTokenFile}
        auth="admin:$(cat ${adminPasswordFile})"
        api() { curl -fsS -u "$auth" -H 'Content-Type: application/json' "$@"; }

        # Grafana's unit is up long before its HTTP server answers: its first
        # start runs database migrations, measured at over a minute in a busy
        # test VM (2026-10-08). Five minutes here, and systemd retries beyond.
        for _ in $(seq 300); do
          curl -fsS "$url/api/health" >/dev/null 2>&1 && break
          sleep 1
        done

        id=$(api "$url/api/serviceaccounts/search?query=mcp-grafana" \
          | jq -r '.serviceAccounts[] | select(.name == "mcp-grafana") | .id')
        if [ -z "$id" ]; then
          id=$(api -X POST "$url/api/serviceaccounts" \
            -d '{"name":"mcp-grafana","role":"Editor"}' | jq -r .id)
        fi
        api -X PATCH "$url/api/serviceaccounts/$id" -d '{"role":"Editor"}' >/dev/null

        # A token that still works is kept. "Works" means Grafana says who it
        # is: with anonymous access on, a dead token is not refused, it is
        # quietly treated as an anonymous Viewer, so any request that merely
        # succeeds would keep a broken token forever. Caught by the test.
        if [ -s "$token" ] && curl -fsS -H "Authorization: Bearer $(cat "$token")" \
            "$url/api/user" 2>/dev/null | jq -e '.login | test("mcp-grafana")' >/dev/null; then
          exit 0
        fi

        # One live token at a time.
        for old in $(api "$url/api/serviceaccounts/$id/tokens" | jq -r '.[].id'); do
          api -X DELETE "$url/api/serviceaccounts/$id/tokens/$old" >/dev/null
        done

        key=$(api -X POST "$url/api/serviceaccounts/$id/tokens" \
          -d "{\"name\":\"mcp-grafana-$(date +%s)\"}" | jq -r .key)
        (umask 077; printf '%s' "$key" > "$token.new")
        chown ${cfg.mcpTokenOwner} "$token.new"
        mv "$token.new" "$token"
      '';
    };
  };
}
