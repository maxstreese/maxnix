# The base role: what is true of the user and the system on every machine
# this repo describes, whatever its hardware or whether it has a desktop.
#
# A host imports this together with the other roles it needs (flake.nix);
# what is only true of one machine stays in hosts/<name>. The modules imported
# here define options and switch nothing on by themselves unless their own
# comments say so; this file sets what is on everywhere.
{ pkgs, ... }:
{
  imports = [
    ./containers.nix
    ./dev.nix
    ./generation-log.nix
    ./login-limits.nix
    ./nix-ld.nix
    ./observability
    ./rebuild.nix
  ];

  time.timeZone = "Europe/Berlin";
  i18n.defaultLocale = "en_US.UTF-8";
  # ── Keyboard layout, in two independent places ───────────────────────────
  #
  # These are not the same mechanism and neither implies the other:
  #
  #   console.keyMap       the Linux virtual console — the TTY, and therefore
  #                        the greeter. Applied by loadkeys via
  #                        /etc/vconsole.conf.
  #   XKB_DEFAULT_LAYOUT   Wayland sessions. Compositors receive raw evdev
  #                        keycodes and map them through libxkbcommon, which
  #                        reads this variable. They never consult the console
  #                        keymap. Without it you get libxkbcommon's built-in
  #                        default, "us" — so the greeter was German and the
  #                        session was American.
  #
  # services.xserver.xkb.layout deliberately does NOT appear here. It is the
  # conventional NixOS spelling and it would do nothing: XKB_DEFAULT_LAYOUT
  # appears nowhere in the NixOS module tree, and programs.niri does not read
  # services.xserver.xkb. Setting it alone evaluates
  # fine and leaves you on "us".
  #
  # This reaches the compositor because sessionVariables are written to
  # /etc/pam/environment, which pam_env applies in greetd's PAM session.
  #
  # It is a *default*, and only compositors that leave the layout unset will
  # consult it. niri does, and reports "German"; Hyprland, while it ran here,
  # did not (its kb_layout defaults to "us"). home/max/desktop/niri.nix states the
  # layout anyway, reading it back from this option, so the layout is still
  # defined in exactly one place.
  #
  # The variant without dead keys (2026-11-29), on the console as well: on
  # plain "de" the accent keys wait for a second key, so a backtick is
  # Shift+´ and then Space, and ^ and ´ likewise. Here they type at once.
  # What that gives up is composing é, à, ê from them; umlauts and ß have
  # keys of their own.
  console.keyMap = "de-latin1-nodeadkeys";
  environment.sessionVariables.XKB_DEFAULT_LAYOUT = "de";
  environment.sessionVariables.XKB_DEFAULT_VARIANT = "nodeadkeys";

  users.users.max = {
    isNormalUser = true;
    description = "Max";
    extraGroups = [ "wheel" ];
  };

  # No "usual lecture" before sudo's first password prompt. sudo shows it once
  # per user and records that in /var/db/sudo/lectured, which is on the root
  # that metal wipes at boot (../metal/persistence.nix), so there it came back
  # with the first sudo after every boot (seen 2026-11-29). Switched off
  # rather than that directory preserved: there is nothing in it worth
  # keeping.
  security.sudo.extraConfig = ''
    Defaults lecture = never
  '';

  # No console autologin, deliberately (decided 2026-09-17). The text
  # consoles on Ctrl+Alt+F2…F6 keep their password prompt, and that is the
  # rescue path if the graphical greeter ever fails to draw: it needs working
  # GL, a TTY does not (see ../../modules/desktop/greeter.nix). Autologin
  # would have made the lock screen decorative — anyone at the keyboard, two
  # keystrokes, the whole session; and in the VMs, whose sudo asks for no
  # password (../../modules/vm/qemu-guest.nix), a root shell too.

  # The machine needs flakes so it can rebuild itself from a clone of this
  # repo. In the VM, `rebuild` (../../hosts/t14s/vm.nix) activates the result without a
  # reboot; on metal it is plain nixos-rebuild.
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Keeping the store from growing without bound.
  #
  # Nix never overwrites: every rebuild writes new store paths and leaves the
  # old ones alone. What keeps them alive is the system profile, which retains
  # every generation you have activated — that retention is exactly what makes
  # `nixos-rebuild --rollback` and the boot menu work. So the store grows with
  # every rebuild and nothing shrinks it unless asked.
  #
  # The measurements this is sized against: one system closure here is 12.5
  # GiB, and the Ubuntu host's hand-managed store had reached 60 GB by the
  # time this was written.
  #
  # Weekly, which is Monday 00:00, and on a laptop asleep at night that means
  # Monday's first wake. The timer is Persistent (the NixOS default): systemd
  # records the last run, so a trigger missed while the machine was off fires
  # shortly after the next boot instead of being skipped, given that the
  # record survives the root wipe, which is why ../metal/persistence.nix
  # preserves /var/lib/systemd/timers. After a suspend it fires on resume.
  #
  # Until 2026-12-01 this was Monday 09:00, picked so that the timer fired
  # when it said it would and not the moment the lid opened. Reversed with
  # the weekly upgrade (../metal/auto-upgrade.nix): all the weekly
  # maintenance now shares the one moment, with fstrim, the firmware check
  # and tldr's update, which were there already, and the working day is left
  # alone. The cost is the one the old choice avoided: Monday's first minutes
  # are busy, and the collection is mostly I/O.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    # Without this the collection only removes what nothing points at —
    # build leftovers and old nix-shell inputs — and never touches a
    # generation, which is where the space actually is. This deletes
    # generations older than 30 days *first*, un-rooting their closures so
    # they become collectable.
    #
    # 30 days is a deliberate trade, not a default: those generations are
    # what you roll back *to*, and on a machine changed as often and as
    # experimentally as this one, that history is the safety net. A month of
    # it costs little on a real disk.
    options = "--delete-older-than 30d";
  };

  # Deduplicates the store by replacing byte-identical files across different
  # paths with hardlinks; typically reclaims 25-35%. Inline, as each path is
  # added, and not by the weekly `nix.optimise` timer this was until
  # 2026-11-30.
  #
  # The timer relinks files that are in use. Its run that Monday (10:58 to
  # 11:02, 9.1 GiB freed over 591,509 files) replaced the binary of a Firefox
  # running since 09:20: same path, same bytes, another inode, so the process
  # was left running from a file the kernel reports as deleted. 1Password's
  # BrowserSupport verifies the calling browser by /proc/<pid>/exe and refused
  # it from 11:00 on ("browser path at …/lib/firefox/firefox (deleted) didn't
  # exist on disk, an update is likely pending", about 850 times by the
  # afternoon), so the extension stayed locked beside an unlocked app until
  # Firefox was restarted. Any Monday after a week's update would have done
  # the same, to anything that checks its peer's executable.
  #
  # Inline, a file is linked before anything can have started from it. The
  # price is the reason the timer was chosen first: the hashing is spread
  # over every build and download rather than concentrated in one off-peak
  # run.
  nix.settings.auto-optimise-store = true;

  # Home Manager as a NixOS module, so one `nix build` rebuilds the machine and
  # the user layer together into a single generation — no separate
  # `home-manager switch`. Which user layer a machine gets is the host's choice
  # Every machine gets ../../home/max/core, imported below; the desktop role
  # adds ../../home/max/desktop.
  home-manager = {
    # Use the system's pkgs and nixpkgs config rather than a second instance.
    useGlobalPkgs = true;
    # Install user packages into the system profile instead of
    # ~/.nix-profile, which keeps them inside the generation.
    useUserPackages = true;

    # niri had already written a real ~/.config/niri/config.kdl (and
    # Hyprland its own config, back when it ran here) inside this VM's disk
    # image. Home Manager refuses to clobber existing regular files,
    # so without this the very first activation fails with a confusing error.
    # With it, they are renamed aside — which is also a neat demonstration of
    # the imperative state this whole layer exists to replace.
    backupFileExtension = "hm-bak";

    users.max.imports = [ ../../home/max/core ];
  };

  # The core user layer's unfree packages. Home Manager modules cannot
  # declare their own: with useGlobalPkgs (above) they borrow the system's
  # nixpkgs config.
  nixpkgs.config.allowUnfreePackages = [
    # ../../home/max/core/claude.nix
    "claude-code"
    # ../../home/max/core/dev.nix: agent-browser's browser, and a real Chrome.
    "google-chrome"
    # ../../home/max/core/dev.nix: Atlassian's CLI. The binary is its own
    # unfree derivation under the wrapper, so both names are needed.
    "acli"
    "acli-unwrapped"
  ];

  environment.systemPackages = with pkgs; [
    git
    htop
    vim

    # Diffs two system generations by store path: what was added, removed or
    # version-bumped. Both rebuild paths print one before activating, and it
    # is on PATH so a generation can be compared against any other after the
    # fact — `nvd diff /run/booted-system /run/current-system` being the one
    # worth knowing, which says what has changed since this boot.
    nvd

    # The machine as SQL tables: processes, packages, mounts, users, open
    # sockets. `sudo osqueryi`, since many tables need root. It is also what
    # the employer's Fleet asks its questions with (../metal/fleet.nix), so e.g.
    # `select * from disk_encryption;` answers the LUKS check the way Fleet
    # will — on metal only, as every VM path has an unencrypted root. The
    # agent brings its own copy; this one is for asking by hand.
    osquery
  ];

  # The machine observing itself: metrics, logs, Grafana, and Claude Code's
  # telemetry. See ./observability. Needs no secret, so on everywhere,
  # metal and every test node alike.
  maxnix.observability.enable = true;
}
