# Does the observability stack in ../modules/base/observability collect,
# store and serve — and is none of it reachable from where it should not be?
#
# Small nodes that import only that module (and ../modules/base/dev.nix for
# its options), like ./fleet.nix: the desktop suites boot the whole machine
# already, and nothing here needs a desktop.
#
#   machine  the stack as metal runs it: dashboards from the store. Data goes
#            in the ways it does on the machine — node_exporter scraped by
#            Alloy, a line through journald, OTLP shaped like Claude Code's —
#            and is read back the way an agent would: PromQL, LogQL, TraceQL,
#            Grafana's API, mcp-grafana over stdio. Also Grafana's access rules, and
#            grafana-capture writing a UI-built dashboard into a clone.
#   devbox   the same with maxnix.dev.liveConfig, as the VM runs it: the
#            deployed dashboards while the clone has none, then the clone's —
#            a file appearing and vanishing — with no rebuild, and back to
#            the deployed ones when the clone's directory goes.
#   outside  a second machine, probing every port.
#
# The exposure check runs with machine's firewall OFF. Loopback binding is
# the security model in that module, and with the firewall on a service
# listening everywhere would pass unnoticed. A deliberately exposed listener
# is the control that shows the probe can see an open port at all. The one
# exception, the Beyla child's metrics port (Alloy 1.21), is checked on
# devbox instead, whose firewall is on as the machine's is.
#
# HOW TO RUN:
#   nix build .#checks.x86_64-linux.observability
{ sops-nix, ... }:
{ hostPkgs, ... }:
let
  # Grafana's admin password as the hosts get it: from a sops file. A key
  # and a file made for the test, as ./secrets.nix makes its own.
  grafanaSops =
    hostPkgs.runCommand "grafana-sops-fixture"
      {
        nativeBuildInputs = [
          hostPkgs.age
          hostPkgs.sops
        ];
      }
      ''
        export HOME=$TMPDIR
        mkdir $out
        age-keygen -pq -o $out/key.txt 2>/dev/null
        echo 'grafana-admin-password: from-sops-fixture' > plain.yaml
        sops encrypt --age "$(age-keygen -y $out/key.txt)" plain.yaml > $out/secrets.yaml
      '';

  stack =
    { pkgs, ... }:
    {
      imports = [
        ../modules/base/observability
        ../modules/base/dev.nix
        ../modules/base/generation-log.nix
        # Declared by the module whether its sops path is on or not.
        sops-nix.nixosModules.sops
      ];
      maxnix.observability.enable = true;

      # The token's owner, as on the machine.
      users.users.max.isNormalUser = true;

      networking.firewall.enable = false;
      environment.systemPackages = [
        pkgs.jq
        pkgs.netcat
        pkgs.mcp-grafana
        # A server Beyla has never heard of, for the eBPF subtest.
        pkgs.python3
      ];
      virtualisation.memorySize = 4096;
    };
in
{
  name = "maxnix-observability";

  nodes.machine =
    { pkgs, ... }:
    {
      imports = [ stack ];
      # A second system to switch to, one package apart, for the generation
      # log's subtest: a real switch, by the real switch-to-configuration.
      specialisation.with-hello.configuration.environment.systemPackages = [ pkgs.hello ];
    };

  nodes.devbox =
    { lib, ... }:
    {
      imports = [ stack ];
      # On, unlike machine: the one listener beyond loopback (the Beyla
      # child's) is checked unreachable here, behind the firewall the
      # machine has.
      networking.firewall.enable = lib.mkForce true;
      maxnix.dev = {
        liveConfig = true;
        clonePath = "/var/lib/test-clone";
      };
      # A clone without a dashboards directory, as a guest clone from before
      # they existed is.
      systemd.tmpfiles.rules = [ "d /var/lib/test-clone/modules/base/observability 0755 root root -" ];

      # Grafana's admin password from sops, as on every host; machine keeps
      # the generated one test nodes elsewhere use. The key is copied into
      # place before sops-nix decrypts, as in ./secrets.nix.
      maxnix.observability.grafanaAdminPasswordFromSops = true;
      sops.defaultSopsFile = "${grafanaSops}/secrets.yaml";
      sops.validateSopsFiles = false;
      sops.age.keyFile = "/var/lib/sops-test/key.txt";
      sops.age.sshKeyPaths = [ ];
      system.activationScripts.sops-test-key = "install -D -m 600 ${grafanaSops}/key.txt /var/lib/sops-test/key.txt";
      system.activationScripts.setupSecrets.deps = [ "sops-test-key" ];
    };

  nodes.outside = { pkgs, ... }: { environment.systemPackages = [ pkgs.netcat ]; };

  testScript = ''
    import json, re, time, urllib.parse

    grafana = "http://grafana.localhost:13000"

    def get(node, url, auth=None):
        a = f"-u {auth} " if auth else ""
        return json.loads(node.succeed(f"curl -fsS {a}'{url}'"))

    def promql(q):
        return get(machine, "http://127.0.0.1:19090/api/v1/query?query=" + urllib.parse.quote(q))["data"]["result"]

    def logql(q):
        now = int(time.time())
        url = ("http://127.0.0.1:13100/loki/api/v1/query_range?limit=100"
               f"&start={now - 3600}000000000&end={now + 60}000000000"
               "&query=" + urllib.parse.quote(q))
        return get(machine, url)["data"]["result"]

    def otlp(path, body):
        machine.succeed(
            f"curl -fsS -H 'Content-Type: application/json' "
            f"-d '{json.dumps(body)}' http://127.0.0.1:14318/v1/{path}"
        )

    def wait(cmd, what, node=machine, timeout=120):
        # A short timeout and the evidence on failure, instead of the
        # driver's 15 silent minutes.
        try:
            node.wait_until_succeeds(cmd, timeout=timeout)
        except Exception:
            print(node.execute("curl -fsS http://127.0.0.1:12345/api/v0/web/components | jq -c '.[] | {id: .localID, health: .health}'")[1])
            # Whether the host scrapes get their samples at all, and how long
            # one takes: node_load1 never arrived in two CI runs on the
            # slowest runners (2026-11-08, 11-10) with every component
            # healthy and nothing logged, which a scrape running past its
            # timeout would look like. Alloy's view of the two targets, then
            # what Prometheus has from the 15 s scrape.
            for scrape in ["host_cpu", "host"]:
                print(node.execute(f"curl -fsS http://127.0.0.1:12345/api/v0/web/components/prometheus.scrape.{scrape} | jq -c '.debugInfo'")[1])
            print(node.execute("curl -fsS 'http://127.0.0.1:19090/api/v1/query' --data-urlencode 'query={__name__=~\"up|scrape_duration_seconds|scrape_samples_scraped\"}' | jq -c '.data.result'")[1])
            print(node.execute("journalctl -u alloy -n 40 --no-pager | grep -v collector")[1])
            print(node.execute("journalctl -u loki -u grafana-dashboards-live -n 30 --no-pager")[1])
            print(node.execute("curl -fsS 'http://grafana.localhost:13000/api/search?tag=maxnix' | jq -c '[.[] | {uid, title}]'; ls -la /var/lib/grafana/dashboards-live")[1])
            print(node.execute("journalctl -u grafana -n 20 --no-pager | grep -i provision")[1])
            raise AssertionError(f"timed out waiting for {what}")

    def mcp(tool, arguments):
        # One tool call to mcp-grafana over stdio, as max, with the issued
        # token: the way Claude Code runs it, write tools included.
        requests = [
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
                "protocolVersion": "2025-06-18", "capabilities": {},
                "clientInfo": {"name": "test", "version": "0"}}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/call",
             "params": {"name": tool, "arguments": arguments}},
        ]
        machine.succeed("cat > /tmp/mcp.in <<'EOF'\n" + "\n".join(map(json.dumps, requests)) + "\nEOF")
        # stdin stays open until the answer is out: mcp-grafana stops at
        # EOF, and a fixed sleep before it lost the answer on a slow runner
        # (2026-10-29).
        out = machine.succeed(
            "rm -f /tmp/mcp.out; (cat /tmp/mcp.in; for i in $(seq 60); do"
            " grep -q '\"id\": *2[,}]' /tmp/mcp.out 2>/dev/null && break; sleep 1; done)"
            " | runuser -u max -- env"
            f" GRAFANA_URL={grafana}"
            " GRAFANA_SERVICE_ACCOUNT_TOKEN_FILE=/var/lib/grafana-mcp/token"
            " timeout 70 mcp-grafana > /tmp/mcp.out || true; cat /tmp/mcp.out")
        answers = [json.loads(l) for l in out.splitlines() if '"id":2' in l.replace(" ", "")]
        assert answers, f"no answer from mcp-grafana to {tool}: {out}"
        return answers[0]

    def titles(node, auth=None):
        return sorted(d["title"] for d in get(node, f"{grafana}/api/search?tag=maxnix", auth))

    claude = {"attributes": [{"key": "service.name", "value": {"stringValue": "claude-code"}}]}

    start_all()
    for unit in ["alloy", "prometheus", "loki", "tempo", "grafana"]:
        machine.wait_for_unit(f"{unit}.service")
    machine.wait_for_open_port(14318)
    machine.wait_for_open_port(13100)

    with subtest("host metrics reach Prometheus, pressure included"):
        wait("curl -fsS 'http://127.0.0.1:19090/api/v1/query?query=node_load1' | jq -e '.data.result | length > 0'",
             "node_load1 in Prometheus")
        # Waited for, not asserted: node_load1 comes from the 5 s CPU scrape,
        # pressure from the 15 s one, so the first can land well before the
        # second (failed that way once, 2026-11-08).
        wait("curl -fsS 'http://127.0.0.1:19090/api/v1/query?query=node_pressure_memory_waiting_seconds_total'"
             " | jq -e '.data.result | length > 0'", "PSI metrics in Prometheus")

    with subtest("the router and an address beyond it are pinged, and the router is whoever the default route says"):
        machine.wait_for_unit("default-gateway-address.service")
        # Whether anything answers is the network's business, and the sandbox
        # has none beyond these nodes: first, that both probes are made and
        # arrive with the labels the Calls dashboard selects on.
        for probe in ["gateway", "internet"]:
            wait("curl -fsS -G http://127.0.0.1:19090/api/v1/query"
                 f" --data-urlencode 'query=probe_success{{job=\"probe\",probe=\"{probe}\",instance=\"machine\"}}'"
                 " | jq -e '.data.result | length == 1'", f"probe_success for {probe} in Prometheus")
        # Then the chain behind "gateway": a route change, the unit writing
        # the new address, Alloy reading it, and the ping going there. The
        # other node is made the default route, and it answers pings.
        outside.wait_for_unit("multi-user.target")
        # IPv4, which is what the unit follows and the probe prefers.
        router = machine.succeed("getent ahostsv4 outside").split()[0]
        machine.succeed(f"ip route replace default via {router}")
        wait(f"test \"$(cat /run/default-gateway-address/address)\" = {router}",
             "the new default route's gateway in the file")
        # Under the router's address: each router is a series of its own,
        # which is what keeps a change of router from costing samples (see
        # the last subtest).
        wait("curl -fsS -G http://127.0.0.1:19090/api/v1/query"
             f" --data-urlencode 'query=probe_success{{job=\"probe\",probe=\"gateway\",address=\"{router}\"}} == 1'"
             " | jq -e '.data.result | length == 1'", "a ping answered by the new gateway")
        # A route that goes away leaves the last router in the file, so that
        # coming back to the same network is no change of target.
        # Every default route, that is: QEMU's own network is one too, and
        # would simply be the next router.
        routes = machine.succeed("ip -4 route show default").strip().splitlines()
        machine.succeed("ip -4 route flush exact 0.0.0.0/0")
        machine.sleep(3)  # nothing to wait for: the file is to stay as it is
        machine.succeed(f"test \"$(cat /run/default-gateway-address/address)\" = {router}")
        # Back in the order listed, the router first: the other way round
        # QEMU's would be the only default route for a moment, and the
        # target would change twice.
        for route in routes:
            machine.succeed(f"ip route add {route}")
        machine.sleep(3)
        machine.succeed(f"test \"$(cat /run/default-gateway-address/address)\" = {router}")

    with subtest("a java process is counted under its main class, in the job the JVMs dashboard asks for"):
        # A script named `java` is a process whose comm is "java", which is
        # all the exporter goes by; its argument is the main class. sleep by
        # its full path, a unit having no PATH to find it on, and not as the
        # script's last command, which a shell may exec into. The job
        # is in the query because the dashboard filters on it, and showed
        # nothing while it asked for another (2026-11-29).
        machine.succeed("printf '#!/bin/sh\\n/run/current-system/sw/bin/sleep 600\\n:\\n' > /tmp/java && chmod +x /tmp/java")
        machine.succeed("systemd-run --unit=probe-jvm /tmp/java -Xmx1g com.example.app.Main serve")
        wait("curl -fsS 'http://127.0.0.1:19090/api/v1/query' --data-urlencode"
             " 'query=namedprocess_namegroup_num_procs{job=\"integrations/process\",groupname=\"com.example.app.Main\"} == 1'"
             " | jq -e '.data.result | length == 1'", "the probe JVM in Prometheus, by main class")
        machine.succeed("systemctl stop probe-jvm")

    with subtest("a journald line reaches Loki, in its own stream"):
        machine.succeed("logger -t obs-probe probe-line-8152")
        wait("curl -fsS -G http://127.0.0.1:13100/loki/api/v1/query_range"
             " --data-urlencode 'query={source=\"journald\", identifier=\"obs-probe\"}'"
             " | grep -q probe-line-8152", "the journald line in Loki")

    with subtest("a Claude Code event over OTLP is findable by session id"):
        now = time.time_ns()
        otlp("logs", {"resourceLogs": [{"resource": claude, "scopeLogs": [{
            "scope": {"name": "com.anthropic.claude_code.events"},
            "logRecords": [{
                "timeUnixNano": str(now),
                "body": {"stringValue": "claude_code.tool_result"},
                "attributes": [
                    {"key": "event.name", "value": {"stringValue": "tool_result"}},
                    {"key": "session.id", "value": {"stringValue": "test-session-4711"}},
                    {"key": "tool_name", "value": {"stringValue": "Bash"}},
                ]}]}]}]})
        # By the field, not a label: session.id becomes structured metadata
        # session_id, inside the service_name stream.
        query = '{service_name="claude-code"} | session_id="test-session-4711"'
        for _ in range(60):
            if logql(query):
                break
            time.sleep(1)
        assert logql(query), f"nothing for {query}"
        # And it must not have become an index label, the one way a session
        # id would hurt Loki.
        labels = get(machine, "http://127.0.0.1:13100/loki/api/v1/labels")["data"]
        assert "session_id" not in labels, f"session_id became a label: {labels}"

    with subtest("a Claude Code metric over OTLP reaches Prometheus"):
        now = time.time_ns()
        otlp("metrics", {"resourceMetrics": [{"resource": claude, "scopeMetrics": [{
            "metrics": [{
                "name": "claude_code.cost.usage", "unit": "USD",
                "sum": {"aggregationTemporality": 2, "isMonotonic": True, "dataPoints": [{
                    "asDouble": 0.42,
                    "startTimeUnixNano": str(now - 10**9), "timeUnixNano": str(now),
                    "attributes": [{"key": "model", "value": {"stringValue": "test-model"}}]}]}}]}]}]})
        # Matched by stem, the same way the dashboard does; logged so the
        # translated name is on record.
        wait("curl -fsS 'http://127.0.0.1:19090/api/v1/query' --data-urlencode"
             " 'query={__name__=~\"claude_code_cost_usage.*\"}' | jq -e '.data.result | length > 0'",
             "the Claude Code metric in Prometheus")
        print(promql('{__name__=~"claude_code_cost_usage.*"}'))

    with subtest("a Claude Code trace over OTLP reaches Tempo, and its span metrics Prometheus"):
        machine.wait_for_open_port(13200)
        trace_id = "5b8efff798038103d269b633813fc60c"
        now = time.time_ns()
        def span(span_id, name, parent=None, ms=100):
            s = {"traceId": trace_id, "spanId": span_id, "name": name, "kind": 1,
                 "startTimeUnixNano": str(now - ms * 10**6), "endTimeUnixNano": str(now),
                 "attributes": [{"key": "session.id", "value": {"stringValue": "test-session-4711"}}]}
            if parent:
                s["parentSpanId"] = parent
            return s
        otlp("traces", {"resourceSpans": [{"resource": claude, "scopeSpans": [{
            "scope": {"name": "com.anthropic.claude_code"},
            "spans": [span("eee19b7ec3c1b174", "claude_code.interaction", ms=900),
                      span("eee19b7ec3c1b175", "claude_code.tool", "eee19b7ec3c1b174", ms=300)]}]}]})
        wait(f"curl -fsS http://127.0.0.1:13200/api/v2/traces/{trace_id} | jq -e '[.. | .name? | strings] | index(\"claude_code.tool\")'",
             "the trace in Tempo by id")
        # TraceQL, as an agent would search: by service and span name.
        wait("curl -fsS -G http://127.0.0.1:13200/api/search --data-urlencode"
             " 'q={resource.service.name=\"claude-code\" && name=\"claude_code.interaction\"}'"
             f" | jq -e '[.traces[].traceID] | index(\"{trace_id}\")'",
             "the trace through a TraceQL search")
        # The metrics generator turns spans into series; logged for the names.
        wait("curl -fsS 'http://127.0.0.1:19090/api/v1/query' --data-urlencode"
             " 'query=traces_spanmetrics_calls_total{service=\"claude-code\"}' | jq -e '.data.result | length > 0'",
             "span metrics in Prometheus")
        print(promql('{__name__=~"traces_spanmetrics_.*", service="claude-code"}')[:3])

    # Its unit is up well before its HTTP server: migrations run first.
    machine.wait_for_open_port(13000)
    password = machine.succeed("cat /var/lib/grafana/admin-password")
    admin = f"admin:{password}"

    with subtest("eBPF: a server's requests are counted without touching it, the stack's are not"):
        # An unmodified server on a port: Beyla has to find it by its open
        # port and see its requests from the kernel. Traffic goes on every
        # attempt, since it attaches a few seconds after the process starts
        # and only counts what it sees after that.
        machine.succeed("systemd-run --unit=probe-server python3 -m http.server 8090"
                        " --bind 127.0.0.1 --directory /tmp")
        machine.wait_for_open_port(8090)
        # Attaching is Beyla's own pace (a minute and more on a slow runner,
        # with dhcpcd ahead in the queue); the requests are counted after.
        wait("journalctl -u alloy --no-pager | grep 'instrumenting process' | grep -q python3",
             "Beyla to attach to the python server", timeout=300)
        # Not to itself: that stalled discovery for minutes (see the module).
        out = machine.execute("journalctl -u alloy --no-pager | grep 'instrumenting process' | grep memfd:beyla")[1]
        assert not out, f"Beyla instruments itself: {out}"
        found = ("curl -fsS -G http://127.0.0.1:19090/api/v1/query --data-urlencode "
                 "'query=http_server_request_duration_seconds_count"
                 "{service_name=~\"python.*\",http_response_status_code=\"404\"}'"
                 " | jq -e '.data.result | length > 0'")
        wait("for i in 1 2 3 4 5; do curl -s -o /dev/null http://127.0.0.1:8090/;"
             " curl -s -o /dev/null http://127.0.0.1:8090/nope; done; " + found,
             "the python server's requests, by status code, in Prometheus")
        # By now the stack has served hundreds of requests of its own.
        stack = promql('http_server_request_duration_seconds_count'
                       '{service_name=~"prometheus|loki|tempo|grafana"}')
        assert not stack, f"the stack is instrumented: {stack}"

        # Flows: the machine's traffic off loopback, labelled by address and
        # the server's port, never the client's ephemeral one.
        machine.execute("curl -s --max-time 3 http://outside:80")
        wait("curl -fsS 'http://127.0.0.1:19090/api/v1/query?query=beyla_network_flow_bytes_total'"
             " | jq -e '.data.result | length > 0'", "network flows in Prometheus")
        for f in promql("beyla_network_flow_bytes_total"):
            labels = set(f["metric"])
            assert {"src_address", "dst_address", "server_port", "transport"} <= labels, labels
            assert not labels & {"client_port", "src_port", "dst_port"}, labels

        # Capabilities, not root.
        pid = machine.succeed("systemctl show alloy -p MainPID --value").strip()
        assert machine.succeed(f"stat -c %u /proc/{pid}").strip() != "0", "alloy runs as root"


        assert len(password) == 32 and password.isalnum(), repr(password)
        mode = machine.succeed("stat -c '%a %U' /var/lib/grafana/admin-password").strip()
        assert mode == "600 grafana", mode
        machine.fail("runuser -u max -- cat /var/lib/grafana/admin-password")

    with subtest("Grafana: every datasource healthy, all dashboards there"):
        for uid in ["prometheus", "loki", "tempo"]:
            health = get(machine, f"{grafana}/api/datasources/uid/{uid}/health", admin)
            assert health["status"] == "OK", (uid, health)
        assert titles(machine, admin) == ["Calls", "Claude Code", "JVMs", "Services"], titles(machine, admin)
        # And the established ones, pinned from grafana.com.
        for uid, title in [("rYdddlPWk", "Node Exporter Full"), ("vlvPlrgnk", "Nvidia GPU Metrics")]:
            d = get(machine, f"{grafana}/api/dashboards/uid/{uid}", admin)
            assert d["dashboard"]["title"] == title and d["meta"]["provisioned"], (uid, d["meta"])

    with subtest("anonymous visitors can look, not change"):
        assert titles(machine) == ["Calls", "Claude Code", "JVMs", "Services"], titles(machine)
        code = machine.succeed(
            f"curl -s -o /dev/null -w '%{{http_code}}' -H 'Content-Type: application/json'"
            f" -d '{{\"dashboard\":{{\"title\":\"nope\"}}}}' {grafana}/api/dashboards/db").strip()
        assert code in ("401", "403"), f"anonymous save answered {code}"

    with subtest("Grafana's admin password comes from sops, and is reapplied at every start"):
        def login(node, password):
            return node.execute(f"curl -fsS -u admin:{password} {grafana}/api/user | jq -e '.login == \"admin\"'")[0] == 0
        devbox.wait_until_succeeds(f"curl -fsS -u admin:from-sops-fixture {grafana}/api/user")
        devbox.fail("test -e /var/lib/grafana/admin-password")
        mode = devbox.succeed("stat -L -c '%a %U' /run/secrets/grafana-admin-password").strip()
        assert mode == "400 grafana", mode
        # A changed value, as a new one from 1Password arrives through sops.
        # The database exists by now, so only the reset at start applies it.
        devbox.succeed("printf changed-in-1password > /run/secrets/grafana-admin-password")
        devbox.succeed("systemctl restart grafana")
        devbox.wait_until_succeeds(f"curl -fsS -u admin:changed-in-1password {grafana}/api/user")
        assert not login(devbox, "from-sops-fixture"), "the old password still works"

    with subtest("only requests for grafana.localhost are answered (DNS rebinding)"):
        out = machine.succeed(
            "curl -s -o /dev/null -w '%{http_code} %{redirect_url}'"
            " -H 'Host: rebind.example' http://127.0.0.1:13000/api/search").split()
        assert out[0].startswith("30") and out[1].startswith("http://grafana.localhost/"), out

    with subtest("http://grafana.localhost, no port, is Grafana, and no other name is"):
        machine.wait_for_unit("caddy.service")
        machine.wait_for_open_port(80)
        health = get(machine, "http://grafana.localhost/api/health")
        assert health["database"] == "ok", health
        # Signed in through it too, which is what the browser does.
        user = get(machine, "http://grafana.localhost/api/user", admin)
        assert user["login"] == "admin", user
        # Any other name on that port gets nothing of Grafana's: plain
        # localhost, and a name a page could point at 127.0.0.1.
        for host in ["localhost", "rebind.example"]:
            body = machine.succeed(f"curl -s -H 'Host: {host}' http://127.0.0.1:80/api/health")
            assert "database" not in body, (host, body)

    with subtest("mcp-grafana answers over stdio, as max, with the issued token"):
        machine.wait_for_unit("grafana-mcp-token.service")
        mode = machine.succeed("stat -c '%a %U' /var/lib/grafana-mcp/token").strip()
        assert mode == "600 max", mode
        text = json.dumps(mcp("list_datasources", {}))
        assert all(ds in text for ds in ["prometheus", "loki", "tempo"]), text

    with subtest("mcp-grafana builds dashboards, and cannot touch the repo's"):
        # Editor: the agent makes a dashboard to iterate on in Grafana...
        reply = mcp("update_dashboard", {"dashboard": {"uid": "agent-made", "title": "Agent Made", "panels": []}})
        assert not reply.get("result", {}).get("isError"), reply
        # Anonymous, the way you browse, and by uid: search lists a new
        # dashboard only seconds later (its index lags, measured 2026-11-08),
        # while the dashboard itself is readable at once.
        machine.succeed(f"curl -fsS {grafana}/api/dashboards/uid/agent-made | jq -e '.dashboard.title == \"Agent Made\"'")
        # ...but a provisioned one stays the repo's (allowUiUpdates = false).
        reply = mcp("update_dashboard", {"dashboard": {"uid": "maxnix-services", "title": "Overwritten", "panels": []}, "overwrite": True})
        assert reply.get("result", {}).get("isError") or "error" in reply, reply
        title = machine.succeed(f"curl -fsS {grafana}/api/dashboards/uid/maxnix-services | jq -r .dashboard.title").strip()
        assert title and title != "Overwritten", title
        machine.succeed(f"curl -fsS -u {admin} -X DELETE {grafana}/api/dashboards/uid/agent-made")

    with subtest("a token that stopped working is replaced"):
        machine.succeed("echo garbage > /var/lib/grafana-mcp/token")
        machine.succeed("systemctl restart grafana-mcp-token.service")
        token = machine.succeed("cat /var/lib/grafana-mcp/token")
        assert token != "garbage\n" and token.startswith("glsa_"), token
        # Authenticated as the service account, not passed as anonymous.
        machine.succeed(f"curl -fsS -H 'Authorization: Bearer {token}' {grafana}/api/user"
                        " | jq -e '.login | test(\"mcp-grafana\")'")

    with subtest("grafana-capture writes a UI-built dashboard into the clone"):
        machine.succeed(
            f"curl -fsS -u {admin} -H 'Content-Type: application/json' {grafana}/api/dashboards/db"
            " -d '{\"dashboard\":{\"uid\":\"ui-made\",\"title\":\"UI Made\",\"panels\":[]}}'")
        # The agent sees it before it is captured. At the top level, Grafana's
        # classic API refuses mcp-grafana's token with 403; mcp-grafana itself
        # gets through, and this keeps it that way across its updates.
        reply = mcp("get_dashboard_by_uid", {"uid": "ui-made"})
        assert "UI Made" in json.dumps(reply) and not reply.get("result", {}).get("isError"), reply
        # As root, which reads the admin password directly; as max it would
        # go through sudo, which this node does not give max.
        machine.succeed("mkdir -p /tmp/clone && touch /tmp/clone/flake.nix")
        print(machine.succeed("MAXNIX_FLAKE=/tmp/clone grafana-capture 2>&1"))
        captured = json.loads(machine.succeed("cat /tmp/clone/modules/base/observability/dashboards/ui-made.json"))
        assert captured["uid"] == "ui-made" and "id" not in captured and "version" not in captured, captured
        # The provisioned ones are the repo's already, so they are left out.
        files = machine.succeed("ls /tmp/clone/modules/base/observability/dashboards").split()
        assert files == ["ui-made.json"], files

    with subtest("data survives a restart of the stores"):
        machine.succeed("systemctl restart prometheus loki")
        # Tempo on its own, timed: it used to wait out a 30 s worker timeout
        # at every stop, or sit until systemd killed it at 90 s and lose its
        # newest WAL block. Both are asserted gone.
        t0 = time.time()
        machine.succeed("systemctl restart tempo")
        took = time.time() - t0
        assert took < 20, f"restarting tempo took {took:.0f} s"
        machine.wait_for_open_port(13100)
        # Over a range, not as an instant query: the metric is one sample,
        # written when the subtest above sent it, and an instant query looks
        # back five minutes and no further. On a slow runner the restart
        # comes later than that, and the sample is then stored and never
        # found: three CI runs waited out the full limit here with 322 to
        # 438 s between sample and restart, while the passing ones had 135
        # to 205 s and found it in a second (2026-11-08 to 11-10). No
        # timeout fixes that.
        wait("curl -fsS 'http://127.0.0.1:19090/api/v1/query' --data-urlencode"
             " 'query=last_over_time({__name__=~\"claude_code_cost_usage.*\"}[1h])' | jq -e '.data.result | length > 0'",
             "the metric after a restart")
        wait("curl -fsS -G http://127.0.0.1:13100/loki/api/v1/query_range"
             " --data-urlencode 'query={service_name=\"claude-code\"} | session_id=\"test-session-4711\"'"
             " | jq -e '.data.result | length > 0'", "the event after a restart")
        wait(f"curl -fsS http://127.0.0.1:13200/api/v2/traces/{trace_id} >/dev/null", "the trace after a restart")
        # No WAL block lost to the restart. One kind of "failed to replay
        # block" is expected at every start and is not a loss: the empty head
        # block Tempo opens at shutdown has no meta.json, because a WAL block
        # writes it only once it holds a trace (walBlock.Flush returns early
        # on an empty one, vparquet4/wal_block.go in 3.0.3). Anything else is.
        machine.fail("journalctl -u tempo | grep 'failed to replay block'"
                     " | grep -v 'meta.json: no such file or directory'")

    with subtest("live dashboards: the deployed ones while the clone has none"):
        devbox.wait_for_open_port(13000)
        wait(f"curl -fsS '{grafana}/api/search?tag=maxnix' | jq -e 'length == 4'",
             "the deployed dashboards, with no directory in the clone", devbox)

    with subtest("live dashboards: the clone's, as soon as it has them, with no rebuild"):
        clone = "/var/lib/test-clone/modules/base/observability/dashboards"
        probe = {"uid": "live-probe", "title": "Live Probe", "tags": ["maxnix"], "panels": []}
        devbox.succeed(f"mkdir {clone} && cat > {clone}/live-probe.json <<'EOF'\n"
                       + json.dumps(probe) + "\nEOF")
        # The clone wins outright: its one file, not the deployed four.
        wait(f"curl -fsS '{grafana}/api/search?tag=maxnix' | jq -e '[.[].uid] == [\"live-probe\"]'",
             "the clone's directory to replace the deployed dashboards", devbox)
        devbox.succeed(f"cp ${../modules/base/observability/dashboards}/services.json {clone}/")
        wait(f"curl -fsS '{grafana}/api/search?tag=maxnix' | jq -e 'length == 2'",
             "a new file in the clone to appear in Grafana", devbox)
        devbox.succeed(f"rm {clone}/live-probe.json")
        wait(f"curl -fsS '{grafana}/api/search?tag=maxnix' | jq -e '[.[].uid] == [\"maxnix-services\"]'",
             "a deleted file in the clone to vanish from Grafana", devbox)

    with subtest("live dashboards: back to the deployed ones when the clone's directory goes"):
        devbox.succeed(f"rm -r {clone}")
        wait(f"curl -fsS '{grafana}/api/search?tag=maxnix' | jq -e 'length == 4'",
             "the deployed dashboards again", devbox)

    def beyond_loopback(node):
        # Listeners beyond loopback, split into the Beyla child's and the
        # rest. Matched by parent, not name: it runs from a memfd.
        alloy = node.succeed("systemctl show alloy -p MainPID --value").strip()
        exposed, beyla = [], []
        for line in node.succeed("ss -Htlnp").splitlines():
            local = line.split()[3]
            if local.startswith("127.0.0.1:") or local.startswith("[::1]:"):
                continue
            pids = re.findall(r"pid=(\d+)", line)
            parents = {node.succeed(f"awk '/^PPid:/ {{print $2}}' /proc/{p}/status").strip() for p in pids}
            (beyla if parents == {alloy} else exposed).append(local)
        return exposed, beyla

    with subtest("everything listens on loopback only"):
        # One exception: since Alloy 1.21, Beyla runs as Alloy's child and
        # serves the metrics Alloy scrapes from it on a random port of every
        # interface; Beyla's prometheus_export takes a port and no address.
        # The firewall is what keeps that one in, checked on devbox in the
        # next subtest. docs/blocked.toml `beyla-metrics-loopback`.
        exposed, beyla = beyond_loopback(machine)
        assert not exposed, f"listening beyond loopback: {exposed}"
        assert len(beyla) <= 1, f"more than the Beyla child's metrics beyond loopback: {beyla}"
        outside.wait_for_unit("multi-user.target")
        for port in [80, 13000, 13100, 13200, 14317, 14318, 14417, 7946, 19090, 19095, 19096, 12345]:
            outside.fail(f"nc -z -w 3 machine {port}")

    with subtest("and the Beyla child's port is behind the firewall"):
        # devbox has its firewall on, as the machine does. Its Beyla child is
        # listening beyond loopback (asserted, so this cannot pass on a port
        # that is simply closed) and outside still cannot reach it.
        exposed, beyla = beyond_loopback(devbox)
        assert not exposed, f"devbox listening beyond loopback: {exposed}"
        assert len(beyla) == 1, f"expected the Beyla child's one listener on devbox: {beyla}"
        outside.fail(f"nc -z -w 3 devbox {beyla[0].rsplit(':', 1)[1]}")

    with subtest("and the probe does see a port that is open"):
        # The control: with the firewall off, a listener on every interface
        # is reachable, so the failures above mean "not listening", not
        # "probe broken".
        machine.succeed("systemd-run --unit exposed-probe nc -lk 9999")
        machine.wait_for_open_port(9999)
        outside.succeed("nc -z -w 3 machine 9999")

    with subtest("a change of the running system is logged with what changed, and reaches Loki"):
        # ../modules/base/generation-log.nix. Last, since it switches the
        # machine to another system.
        changes = "journalctl -b -u generation-log --no-pager"
        # The boot: nothing to compare with on a new machine.
        machine.wait_until_succeeds(changes + " | grep -q 'generation recorded: '", timeout=120)
        machine.fail(changes + " | grep -q 'generation changed'")

        machine.succeed(
            "/run/current-system/specialisation/with-hello/bin/switch-to-configuration test")
        machine.wait_until_succeeds(changes + " | grep -q 'generation changed: '", timeout=120)
        report = machine.succeed(changes)
        # The heading, then nvd's own lines. No version moves between these
        # two: a system's closure holds its specialisations, so the one the
        # machine switches to was in it all along, hello included, and what
        # differs is only which paths are still needed. The heading has to
        # say so and not count nvd's "changed" rows, which it did at first.
        assert re.search(
            r"generation changed: machine-test \(\w{8}\) -> machine-test \(\w{8}\):"
            r" 0 version changes, 0 added, 0 removed", report), report
        assert "Closure size:" in report, report
        wait("curl -fsS -G http://127.0.0.1:13100/loki/api/v1/query_range"
             " --data-urlencode 'query={unit=\"generation-log.service\"} |= \"generation changed\"'"
             " | grep -q 'generation changed'", "the generation change in Loki")

        # The same system again says nothing: a restart of the unit with
        # nothing changed must not put a line on every dashboard.
        before = machine.succeed(changes + " | grep -c 'generation changed'").strip()
        machine.succeed("systemctl start generation-log")
        after = machine.succeed(changes + " | grep -c 'generation changed'").strip()
        assert before == after == "1", (before, after)

    with subtest("Prometheus refused nothing Alloy sent"):
        # One refused sample costs its whole batch, several hundred samples
        # of anything. The change of router above did that about every
        # other run while both routers were one series (2026-12-04): the old
        # target's staleness markers arrive some 10 s after the change,
        # which is long past by now.
        failed = promql('sum(prometheus_remote_storage_samples_failed_total{job="alloy"})')
        assert failed and float(failed[0]["value"][1]) == 0, (
            failed, machine.execute("journalctl -b -u alloy -u prometheus --no-pager | grep -E 'non-recoverable|Out of order'")[1])
  '';
}
