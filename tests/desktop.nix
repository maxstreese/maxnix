# Compositor-agnostic checks: the machine boots, the greeter is up, niri is
# installed and the only session offered, and the guest GPU works.
#
# Deliberately has NO autologin, so this exercises the configuration exactly as
# committed. The niri session itself is tested in ./niri.nix.
#
# HOW TO RUN:
#
#   nix run .#test-desktop                    every subtest, needs a GPU
#   nix build .#checks.x86_64-linux.desktop   the portable subtests, sandboxed
#
# The two differ only in the `gpu` argument; see the gate further down.
#
# Why the split, and why the full suite is not a `nix build`:
#
#   KVM      a sandboxed build CAN use it, but only because /dev/kvm is mode
#            0666 on this host. Group membership does not work: the Nix
#            sandbox denies setgroups, so a build's supplementary groups are
#            dropped and only the `other` bits are reachable. That is also
#            why every CI recipe ships a udev rule rather than a group.
#   GPU      a sandboxed build CANNOT use it, at any permission. The sandbox
#            does not mount /sys, so Mesa cannot resolve the render node's
#            driver and eglInitialize fails even with the device world
#            readable. Measured 2026-09-21.
#
# So the GPU tier needs the interactive driver, which runs as you, outside the
# sandbox — that is what the app in flake.nix wraps. The portable tier has no
# such need and is an ordinary check.
{
  hostModules,
  gpu,
  ...
}:
{
  hostPkgs,
  lib,
  ...
}:
let
  # A stand-in for what mise downloads: a binary whose loader is the FHS path
  # and which carries no RPATH, so it finds neither its loader nor its
  # libraries unless nix-ld supplies both. Made from pigz because pigz needs
  # zlib, which only nix-ld's library list provides, and built locally so the
  # check needs no network. runCommand has no fixup phase, so nothing
  # re-patches it on the way into the store.
  foreignBinary = hostPkgs.runCommand "foreign-pigz" { } ''
    install -D -m 755 ${hostPkgs.pigz}/bin/pigz $out/bin/pigz
    ${lib.getExe hostPkgs.patchelf} --set-interpreter /lib64/ld-linux-x86-64.so.2 --remove-rpath $out/bin/pigz
  '';
in
{
  name = "maxnix-desktop";

  # The framework hands every node a prebuilt, read-only pkgs, and then any
  # module touching nixpkgs.* fails with "defined multiple times". This
  # machine's modules do touch it — modules/gui/onepassword.nix adds to
  # nixpkgs.config.allowUnfreePackages — so let the node build its own pkgs
  # from those options instead, exactly as `nix run .#vm` does. Costs one
  # extra nixpkgs evaluation per test; buys a node that cannot diverge from
  # the real machine in what it is allowed to install.
  node.pkgsReadOnly = false;

  nodes.machine =
    { lib, pkgs, ... }:
    {
      # The real machine, plus the virtual hardware. hostModules comes from
      # flake.nix so this node is the same definition `nix run .#vm` builds.
      imports = hostModules ++ [ ../modules/vm/qemu-guest.nix ];

      # Which virtio device the guest gets; see that module.
      maxnix.vm.gpu = gpu;

      # To drive a PAM service directly, as the lockout subtest does.
      environment.systemPackages = [ pkgs.pamtester ];

      # In the guest's store, but deliberately not on PATH.
      virtualisation.additionalPaths = [ foreignBinary ];

      # The driver appends -nographic when it finds no DISPLAY in its own
      # environment, which would leave virtio-vga-gl without a GL-capable
      # backend and silently kill acceleration.
      # egl-headless keeps GL alive while leaving the framebuffer readable, and
      # -vnc is the only way to capture it: screendump (which backs the
      # driver's machine.screenshot() and get_screen_text()) fails with "Error:
      # no surface" on a GL scanout. These two flags go together — a gtk window
      # instead of egl-headless would make QEMU refuse -vnc entirely.
      #
      # Both are pointless without GL, so with gpu = false the framework's own
      # -nographic is left alone.
      virtualisation.qemu.options = lib.optionals gpu [
        "-display egl-headless"
        "-vnc 127.0.0.1:9"
      ];

      # See the note in ./niri.nix.
      users.users.root.initialPassword = lib.mkForce null;

      # What uses the machine's sops secrets, off: a test node holds no key,
      # and sops-nix would fail to decrypt them at activation. The wiring is
      # tested where a key exists, in ./secrets.nix.
      maxnix.fleet.enable = lib.mkForce false;
      maxnix.harlequin.profiles.enable = lib.mkForce false;
      maxnix.dev.mavenCredentials.enable = lib.mkForce false;
      maxnix.dev.containerRegistries = lib.mkForce [ ];
      maxnix.dev.awsConfig.enable = lib.mkForce false;
      maxnix.dev.kubeConfig.enable = lib.mkForce false;
      maxnix.claude.grafanaWork.enable = lib.mkForce false;
      maxnix.claude.workMcp.enable = lib.mkForce false;
      maxnix.backup.enable = lib.mkForce false;
      # No sops key on a test node: Grafana generates its password here.
      maxnix.observability.grafanaAdminPasswordFromSops = lib.mkForce false;
    };

  testScript =
    { nodes, ... }:
    lib.optionalString gpu (import ./vnc.nix { inherit hostPkgs; })
    + ''
      start_all()

      with subtest("the system boots and the greeter is running"):
          machine.wait_for_unit("multi-user.target")
          machine.wait_for_unit("greetd.service")

      with subtest("niri is installed"):
          machine.succeed("niri --version")

      with subtest("niri is the one session the greeter offers"):
          # Exactly one: Hyprland's two entries went with it on 2026-10-18,
          # and a session that reappears here (a module enabling a compositor
          # as a side effect) would be offered at login unconfigured.
          desktops = "${nodes.machine.services.displayManager.sessionData.desktops}/share/wayland-sessions"
          sessions = machine.succeed(f"ls {desktops}").split()
          assert sessions == ["niri.desktop"], sessions

      with subtest("the store is kept from growing without bound"):
          # Timers rather than the options that create them: an option set to
          # true that produced no unit would pass an option check and change
          # nothing on the machine.
          machine.succeed("systemctl is-enabled nix-gc.timer")
          # Deduplication is inline since 2026-11-30 (the weekly optimiser
          # relinked binaries in use), so it is a setting, and what counts is
          # that it reached the file the daemon reads.
          machine.succeed("grep -x 'auto-optimise-store = true' /etc/nix/nix.conf")
          machine.fail("systemctl is-enabled nix-optimise.timer")
          # The collection is near-pointless without this flag — it would
          # remove build leftovers and never a generation, which is where the
          # space is. So assert the flag reached the thing that actually runs.
          #
          # That is NOT the unit file: NixOS compiles `script =` into its own
          # derivation and the unit only carries
          # `ExecStart=…/unit-script-nix-gc-start`. Asserting against
          # `systemctl cat` therefore fails even when the flag is set
          # correctly, which is how this was first written.
          unit = machine.succeed("systemctl cat nix-gc.service")
          start = [
              line.split("=", 1)[1]
              for line in unit.splitlines()
              if line.startswith("ExecStart=")
          ][0]
          gc = machine.succeed(f"cat {start}")
          assert "--delete-older-than 30d" in gc, gc

          # And the mid-build safety net, which is VM-shaped: the root image
          # is 16 GiB and one closure is 12.5 GiB.
          conf = machine.succeed("cat /etc/nix/nix.conf")
          assert "min-free = 1073741824" in conf, conf
          assert "max-free = 3221225472" in conf, conf

      with subtest("the machine upgrades itself from main, for the next boot"):
          # ../modules/metal/auto-upgrade.nix. The timer is what the
          # employer's Fleet policy looks for; that the service it starts
          # builds main from GitHub and only for the next boot is what makes
          # it safe to leave on, so both are read off what actually runs
          # (the unit's script, as for the collector above).
          machine.succeed("systemctl is-enabled nixos-upgrade.timer")
          unit = machine.succeed("systemctl cat nixos-upgrade.service")
          start = [
              line.split("=", 1)[1]
              for line in unit.splitlines()
              if line.startswith("ExecStart=")
          ][0]
          upgrade = machine.succeed(f"cat {start}")
          assert "github:maxstreese/maxnix" in upgrade, upgrade
          assert "nixos-rebuild boot" in upgrade, upgrade
          assert "nixos-rebuild switch" not in upgrade, upgrade

      with subtest("the daily-driver software is installed and wired up"):
          # One `command -v` per name, in a loop that exits on the first
          # miss. NOT `command -v a b c`: that reports only the first name it
          # resolves and returns 0, so such a check passes while every other
          # name is missing — which is how three of these assertions here sat
          # green while asserting almost nothing.
          def installed(progs, user):
              names = " ".join(progs)
              cmd = f"for b in {names}; do command -v $b || exit 1; done"
              # User-profile binaries are not on root's PATH, so the user's
              # own login shell has to resolve them.
              machine.succeed(f"su - max -c '{cmd}'" if user else cmd)

          # System profile: installed by NixOS modules, available before any
          # user logs in. git is here because the guest clones this repo with
          # it, before a user profile exists.
          installed(
              # nvd: both rebuild paths print a generation diff before
              # activating, so it has to be on the machine, not just in the
              # dev shell.
              # sbctl: the metal role's, for making and enrolling Secure Boot's
              # keys (../modules/metal/disk.nix).
              ["git", "nvd", "1password", "op", "twingate", "wootility", "steam", "steam-run", "sbctl"],
              user=False,
          )

          # User profile: preferences, installed by Home Manager.
          installed(
              [
                  "firefox", "spotify", "slack", "discord", "claude", "ghostty",
                  # duckdb/kubectl/scala are the dev tools; delta is git's
                  # pager and fzf backs its `cleanup` alias, so a missing one
                  # of those two breaks git itself.
                  "duckdb", "kubectl", "scala", "delta", "fzf",
                  "gh", "aws", "steampipe",
                  # Plain Python, and uv, which is what a scratch notebook
                  # runs through (`uvx marimo edit --sandbox`).
                  "python3", "uv",
                  # aoe, from upstream's release binary. On PATH proves only
                  # the link; that the patched binary runs is its own
                  # installCheck (../home/max/core/aoe.nix).
                  "aoe",
                  # What a sandbox is built from (../home/max/core/dev.nix).
                  "bwrap", "socat",
                  # `,` and nix-locate. Asserted by name because the whole
                  # point is that they are on PATH without being thought
                  # about; a silently missing `,` just looks like a typo.
                  ",", "nix-locate",
                  # direnv, which is what makes a project's own flake the
                  # source of its toolchain rather than this file.
                  "direnv",
              ],
              user=True,
          )

          # bwrap on PATH is only useful if this kernel lets max make the
          # namespaces it needs, without setuid: the smallest real sandbox,
          # the system read-only and no network.
          machine.succeed(
              "su - max -c 'bwrap --ro-bind / / --dev /dev --proc /proc --unshare-net --unshare-pid"
              " sh -c \"test ! -w /etc && ! ip route | grep -q default\"'"
          )
          # direnv being on PATH says nothing about it being hooked into the
          # shell, and a direnv that never fires is indistinguishable from an
          # absent one. Both halves are asserted: the function that makes
          # `use flake` in ../.envrc a valid directive, and the shell hook
          # that runs direnv on every prompt.
          #
          # The path is direnv/lib/hm-nix-direnv.sh, not direnvrc: direnv
          # auto-loads every .sh under its lib directory, and home-manager
          # only writes direnvrc when programs.direnv.stdlib is set, which it
          # is not here. Asserting against direnvrc failed, which is how the
          # right path was found.
          machine.succeed(
              "grep -q use_flake /home/max/.config/direnv/lib/hm-nix-direnv.sh"
          )
          machine.succeed(
              "su max -c 'HOME=/home/max grep -q \"direnv hook bash\" ~/.bashrc'"
          )
          # mise, for the work repos, the same two halves: on PATH, and
          # hooked into the shell, since an unhooked mise never puts a repo's
          # pinned tools on PATH and the repo silently gets this profile's.
          installed(["mise"], user=True)
          machine.succeed(
              "su max -c 'HOME=/home/max grep -q \"mise.* activate bash\" ~/.bashrc'"
          )
          # What mise downloads are generic-linux binaries, and they run
          # only through nix-ld (modules/base/nix-ld.nix). Run as max from a
          # login shell, where mise's downloads would run, and with a library
          # (zlib) that only nix-ld's list provides.
          machine.succeed(
              "su - max -c 'echo foreign | ${foreignBinary}/bin/pigz | ${foreignBinary}/bin/pigz -d | grep -qx foreign'"
          )

          # The udev rules are what let a normal user talk to the keyboard;
          # without them wootility finds the device and cannot open it.
          machine.succeed("grep -rq 31e3 /etc/udev/rules.d/")
          # Chromium-based apps read this to pick Wayland; it travels through
          # PAM like the keyboard layout does.
          machine.succeed("grep -q '^NIXOS_OZONE_WL' /etc/pam/environment")
          # ssh is pointed at the 1Password agent socket. The file is Home
          # Manager's, so it exists only once the user's activation has run.
          machine.wait_for_unit("home-manager-max.service")
          machine.succeed("grep -q '1password/agent.sock' /home/max/.ssh/config")
          # A guest with no git identity cannot commit. Assert what git
          # resolves, not merely that a file exists.
          machine.succeed(
              "su max -c 'HOME=/home/max git config --global user.email' | grep -qx max@streese.com"
          )
          # Commit signing: the signer must exist as a real file (it is a
          # store path, so a wrong reference is a dangling symlink rather
          # than an error), and the allowed-signers file is what makes
          # verification work locally rather than only on the forge.
          machine.succeed(
              "test -x \"$(su max -c 'HOME=/home/max git config --global gpg.ssh.program')\""
          )
          machine.succeed(
              "grep -q 'namespaces=\"git\"' "
              "\"$(su max -c 'HOME=/home/max git config --global gpg.ssh.allowedSignersFile')\""
          )
          # The 1Password agent must be told which account a vault lives in;
          # both accounts have a vault called Private.
          machine.succeed("grep -q '^account = ' /home/max/.config/1Password/ssh/agent.toml")
          # Steam is a system module, not a package: without the 32-bit
          # graphics stack it installs but cannot draw.
          machine.succeed("test -e /run/opengl-driver-32/lib")
          # Vimium and uBlock Origin alongside 1Password, all force-installed
          # by policy and all three allowed in private windows. Run as max:
          # firefox lives in the user profile, so root cannot resolve it, and
          # the policy file sits beside the binary in the store.
          machine.succeed(
              "su - max -c '"
              "p=\"$(dirname \"$(readlink -f \"$(command -v firefox)\")\")\"/../lib/firefox/distribution/policies.json; "
              "grep -q vimium-ff \"$p\" && grep -q ublock-origin \"$p\" && "
              "test \"$(grep -o private_browsing.:true \"$p\" | wc -l)\" = 3'"
          )
          # The extension only ever connects if the wrapped Firefox's real
          # executable name is on 1Password's allow-list. Asserting the file's
          # content, not merely its presence: an empty file is the failure
          # mode this guards against.
          machine.succeed("grep -qx .firefox-wrapped /etc/1password/custom_allowed_browsers")
          # Keyring unlock at login is a PAM stack detail nothing else surfaces.
          # greetd delegates to `login` via substack, and `login` carries the
          # keyring module — both halves of that chain are asserted.
          machine.succeed("grep -q pam_gnome_keyring /etc/pam.d/login")
          machine.succeed("grep -Eq '^auth[[:space:]]+substack[[:space:]]+login' /etc/pam.d/greetd")

      with subtest("tmux starts with my configuration"):
          # ../home/max/core/tmux.nix. Read back from a running server, on a
          # socket of its own: a file that is there but does not parse would
          # leave tmux on its defaults.
          t = "tmux -L suite"
          machine.succeed(f"su - max -c '{t} new-session -d sleep 60 && {t} source-file ~/.tmux.conf'")
          keys = machine.succeed(f"su - max -c '{t} show-options -gwv mode-keys'").strip()
          assert keys == "vi", keys
          clip = machine.succeed(f"su - max -c '{t} show-options -sv set-clipboard'").strip()
          assert clip == "external", clip
          machine.succeed(f"su - max -c '{t} list-keys -T root MouseDown2Pane' | grep -q wl-paste")
          machine.succeed(f"su - max -c '{t} kill-server'")

      with subtest("Claude Code has my rule, skill, status line and settings, and keeps what it writes itself"):
          # Declared in ../home/max/core/claude.nix, so a new machine has
          # them before the first session.
          claude = "/home/max/.claude"
          machine.succeed(f"grep -q 'Never Touch History Unless Asked' {claude}/rules/git.md")
          machine.succeed(f"grep -q '^name: commit$' {claude}/skills/commit/SKILL.md")

          def setting(query):
              return machine.succeed(f"su - max -c \"jq -r '{query}' {claude}/settings.json\"").strip()

          assert setting(".attribution.commit").startswith("Co-Authored-By: Claude"), setting(".")
          assert setting(".cleanupPeriodDays") == "3650", setting(".")
          assert setting('.enabledPlugins[\\"duckdb-skills@claude-plugins-official\\"]') == "true", setting(".")
          # The status line is a program that runs, not a path into a home
          # directory: with nothing to report yet it prints the placeholder.
          status_line = setting(".statusLine.command")
          assert status_line.startswith("/nix/store/"), status_line
          out = machine.succeed(f"echo '{{}}' | su - max -c {status_line}")
          assert out == "?%", repr(out)

          # The file is a writable one of max's own, and a key Claude Code
          # or aoe wrote into it survives the next activation. aoe keeps
          # its hooks there, which is why `hooks` is not declared.
          machine.succeed(f"su - max -c 'test -f {claude}/settings.json -a ! -L {claude}/settings.json -a -w {claude}/settings.json'")
          machine.succeed(
              f"su - max -c \"jq '.hooks.SessionStart = [1] | .cleanupPeriodDays = 30' {claude}/settings.json > /tmp/s.json"
              f" && cp /tmp/s.json {claude}/settings.json\""
          )
          machine.succeed("systemctl restart home-manager-max.service")
          assert setting(".hooks.SessionStart[0]") == "1", setting(".")
          # And a declared key is put back.
          assert setting(".cleanupPeriodDays") == "3650", setting(".")

      with subtest("the observability stack runs on the whole machine"):
          # ../tests/observability.nix covers what it does, on nodes without
          # this machine's persistence. That gap hid a real failure: the
          # preserved /var/lib/loki came up root-owned and Loki could not
          # start. So here, on the full machine, every store must be up and
          # its data directory owned by its service.
          for unit in ["alloy", "prometheus", "loki", "tempo", "grafana"]:
              machine.wait_for_unit(f"{unit}.service")
          for path, owner in [("/var/lib/prometheus2", "prometheus"),
                              ("/var/lib/loki", "loki"),
                              ("/var/lib/grafana", "grafana")]:
              got = machine.succeed(f"stat -c %U {path}").strip()
              assert got == owner, f"{path} owned by {got}, not {owner}"

      with subtest("NetworkManager runs alone, and max can add a connection it keeps"):
          # ../hosts/t14s/configuration.nix: NetworkManager rather than
          # the scripted networking, and no dhcpcd beside it.
          machine.wait_for_unit("NetworkManager.service")
          machine.fail("systemctl is-active dhcpcd.service")
          # Joined as max, not root: the networkmanager group is what lets
          # DMS's widget and nmcli save a network without a prompt.
          machine.succeed("runuser -u max -- nmcli connection add type dummy"
                          " ifname probe0 con-name probe")
          # Saved where ../modules/metal/persistence.nix keeps it, root-only.
          path = "/etc/NetworkManager/system-connections/probe.nmconnection"
          mode = machine.succeed(f"stat -c '%a %U' {path}").strip()
          assert mode == "600 root", f"{path} is {mode}"
          machine.succeed("runuser -u max -- nmcli connection delete probe")
          machine.fail(f"test -e {path}")

      with subtest("the laptop services answer, the way DMS's widgets ask them"):
          # ../hosts/t14s/laptop.nix, over the system bus: what Quickshell's
          # UPower service and DMS's power widget read. In a VM there is no
          # battery and only a placeholder power driver, so this checks that
          # each service answers, not what it reports.
          def bus(args):
              return machine.succeed(f"busctl --system {args}").strip()
          profile = bus("get-property org.freedesktop.UPower.PowerProfiles"
                        " /org/freedesktop/UPower/PowerProfiles"
                        " org.freedesktop.UPower.PowerProfiles ActiveProfile")
          assert profile == 's "balanced"', profile
          bus("call org.freedesktop.UPower /org/freedesktop/UPower"
              " org.freedesktop.UPower EnumerateDevices")
          bus("get-property org.freedesktop.fwupd / org.freedesktop.fwupd DaemonVersion")
          # Real-time audio: the greeter's PipeWire asks rtkit for it as it
          # starts. Granted, rather than the "RTKit error: ... ServiceUnknown"
          # every boot logged before rtkit was on.
          machine.wait_until_succeeds(
              "journalctl -b -u rtkit-daemon | grep -q 'owned by .* RT at priority'", timeout=120)
          machine.fail("journalctl -b | grep -q 'RTKit error'")

      with subtest("swap is compressed RAM, and nothing on disk"):
          # ../hosts/t14s/configuration.nix: zram with zstd, no swap
          # partition or file — hibernation is left for the hardware.
          swaps = machine.succeed("swapon --show=NAME,TYPE --noheadings").split("\n")
          swaps = [s.split() for s in swaps if s.strip()]
          assert swaps and all(n.startswith("/dev/zram") for n, _ in swaps), swaps
          algo = machine.succeed("cat /sys/block/zram0/comp_algorithm")
          assert "[zstd]" in algo, algo

      with subtest("ten wrong passwords lock the account, at the console and the lock screen"):
          # ../modules/base/login-limits.nix, through the stacks as built:
          # login (the consoles, and the greeter by substack) and dankshell
          # (DMS's lock screen). The VM's password is the plaintext one from
          # ../modules/vm/qemu-guest.nix.
          def tries(service, password):
              return machine.execute(
                  f"printf '%s\\n' '{password}' | pamtester {service} max authenticate")[0]

          for service in ["login", "dankshell"]:
              assert tries(service, "maxnix") == 0, f"{service}: the right password is refused"
          for _ in range(10):
              assert tries("login", "not-the-password") != 0
          # Locked: the right password no longer gets through either way in.
          for service in ["login", "dankshell"]:
              assert tries(service, "maxnix") != 0, f"{service}: still open after ten failures"
          # Counted where ../modules/metal/persistence.nix keeps it, not in
          # faillock's tmpfs default.
          tally = machine.succeed("faillock --user max")
          failures = machine.succeed("faillock --user max | grep -c ' V$'").strip()
          assert failures == "10", f"faillock counted {failures}:\n{tally}"
          machine.succeed("test -s /var/lib/faillock/max")
          # And the way back short of waiting.
          machine.succeed("faillock --user max --reset")
          for service in ["login", "dankshell"]:
              assert tries(service, "maxnix") == 0, f"{service}: still locked after a reset"

      with subtest("a graphical password prompt can count, and takes the right password"):
          # polkit's helper is a sandboxed system service with / read-only
          # (../modules/base/login-limits.nix), so pamtester on the polkit-1
          # stack proves nothing: it runs outside the sandbox. This speaks
          # the helper's own protocol on its socket, as an agent would: user,
          # cookie, then the answer to PAM's prompt. The cookie is made up,
          # so the helper reports FAILURE either way once polkitd rejects
          # it; what PAM made of the password is read off the tally.
          def prompt(password):
              script = (
                  "import socket; s = socket.socket(socket.AF_UNIX); "
                  "s.connect('/run/polkit/agent-helper.socket'); "
                  "s.sendall(b'max\\nno-such-cookie\\n'); "
                  "assert b'PAM_PROMPT_ECHO_OFF' in s.recv(4096); "
                  f"s.sendall(b'{password}\\n'); "
                  "print(s.recv(4096).decode())"
              )
              return machine.succeed(f'su max -c "python3 -c \\"{script}\\""')

          def counted():
              return machine.succeed("faillock --user max | grep -c ' V$' || true").strip()

          machine.succeed("faillock --user max --reset")
          prompt("not-the-password")
          machine.wait_until_succeeds("test \"$(faillock --user max | grep -c ' V$')\" = 1", timeout=30)
          # The right one clears the count: pam_faillock's account line,
          # which only runs after authentication succeeded.
          prompt("maxnix")
          machine.wait_until_succeeds("test \"$(faillock --user max | grep -c ' V$')\" = 0", timeout=30)
          assert counted() == "0", machine.succeed("faillock --user max")
          machine.fail("journalctl -b -t polkit-agent-helper-1 | grep -q 'Error opening the tally file'")

      with subtest("rootless Docker is not started for the greeter"):
          # ../modules/base/containers.nix: the daemon is a systemd user
          # service, so every user manager is asked to start it, the
          # greeter's included. That one has no subordinate uid range and can
          # never run it. Here because this is the node with a greeter; max's
          # own daemon is ./containers.nix's subject.
          #
          # default.target is ordered after what it wants, so once it is
          # active the unit has either been skipped or has failed at least
          # once. Skipped is `inactive`; a unit that failed is restarting or
          # `failed`, never that.
          machine.wait_until_succeeds(
              "systemctl --user -M greeter@ is-active default.target", timeout=120)
          state = machine.succeed(
              "systemctl --user -M greeter@ show docker.service -p ActiveState -p NRestarts")
          assert "ActiveState=inactive" in state and "NRestarts=0" in state, state
    ''
    # Everything past here looks at the screen, which needs a real GPU:
    # without virgl the greeter never draws and gpu-check reports no
    # acceleration. See ../modules/vm/qemu-guest.nix for the measurement.
    + lib.optionalString gpu ''

      with subtest("the guest has a GPU with working virgl"):
          gpu = machine.succeed("gpu-check")
          machine.log(gpu)
          # The verdict, not just "virgl" anywhere: virgl drawn by llvmpipe
          # on the host also says virgl (../modules/desktop/gpu-check.nix).
          assert "OK: hardware-accelerated" in gpu, "no hardware acceleration:\n" + gpu

      with subtest("the greeter renders"):
          # DMS Greeter is a Quickshell UI hosted in niri, so this is a real
          # graphical screen: measured at ~5300-5700 colours once drawn, and
          # exactly 1 before that. The old tuigreet greeter was a text console
          # drawing in three colours, which is why this check used to assert
          # `> 1` — that threshold would now pass on a blank screen.
          #
          # Polling rather than a fixed wait, for the same reason as the
          # compositor tests: the greeter needs tens of seconds to appear and a
          # single early capture caught a flat black frame.
          #
          # This has failed intermittently — a flat black screen for the whole
          # timeout, roughly one run in five — and both times the console log
          # was not kept. So on failure, dump what greetd and the greeter's
          # compositor logged before re-raising, to make the next one count.
          try:
              wait_for_rich_screen(machine, "greeter", minimum=3000)
          except AssertionError:
              machine.log(machine.succeed(
                  "journalctl -b --no-pager -u greetd.service | tail -n 80"
              ))
              # By user, not by process name: the names are the store
              # wrappers', cut to 15 characters (`.dms-greeter-wr`), and the
              # UI stopped being a `quickshell` process when DMS 2.2.0
              # embedded its runtime. Everything `greeter` runs is the
              # compositor and the greeter.
              machine.log(machine.succeed(
                  "journalctl -b --no-pager _UID=$(id -u greeter) | tail -n 80 || true"
              ))
              raise
    '';
}
