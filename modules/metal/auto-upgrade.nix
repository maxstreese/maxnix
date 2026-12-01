# The machine updates itself, once a week, from this repo's main on GitHub.
#
# ── Why at all ───────────────────────────────────────────────────────────────
#
# Updates already reached main without anyone's doing: Renovate refreshes
# flake.lock about daily and merges it once CI has passed. What stayed manual
# was the last step, a pull and a `nixos-rebuild switch`, and a machine nobody
# rebuilds for a month runs a month-old package set. The employer's Fleet
# policy "Automatic security updates enabled" asks for exactly this timer on
# NixOS (`nixos-upgrade.timer` active) and failed without it (2026-11-30).
#
# ── What it does ─────────────────────────────────────────────────────────────
#
# `nixos-rebuild boot --flake github:maxstreese/maxnix`: main as it is at that
# moment, built for this hostname and made the default for the next start.
#
#   boot, not switch   The running system is left alone. A switch restarts
#                      services and reloads niri under whatever is being
#                      worked on; this takes effect at the next boot, which
#                      on this machine is never far off.
#   weekly             The same policy calls a system up to date whose
#                      packages changed within 14 days, so weekly is inside
#                      what it asks, with a week to spare for a run that
#                      fails. Daily is what apt and dnf do with small
#                      security-only fixes; this is a rolling package set,
#                      and a few packages are compiled here.
#   from GitHub        Not from the clone: what was merged and passed CI,
#                      not what happens to be in the working tree. The other
#                      side of that: a system rebuilt from unpushed work
#                      stays the running one until the next boot, and after
#                      it main's is, until rebuilt again. The clone itself is
#                      never touched. The repo is public, so no credentials.
#   no reboot          It never restarts the machine.
#
# A main that does not build fails the run and changes nothing. One that
# builds and misbehaves is one boot-menu entry away from the generations
# before it, which the collector keeps for 30 days (../base/default.nix).
#
# Not conditioned on mains power, though a compile on battery costs charge:
# a skipped weekly run is a skipped week, and the timer does not try again
# until the next one.
#
# ── When ─────────────────────────────────────────────────────────────────────
#
# Monday 00:00, which on a laptop asleep at night means Monday's first wake,
# with the collector and the rest of the weekly maintenance (see
# ../base/default.nix for why first wake). That is before Monday's Renovate
# merge, so a run builds main as of Sunday.
#
# Both timers fire in the same instant then, so the order is stated: the
# upgrade wants the collector and starts after it. The two would otherwise
# compete for the disk, and collecting first leaves the new generation's
# paths out of the walk. It also means an upgrade started by hand
# (`systemctl start nixos-upgrade`) runs a collection first.
#
# Off in the dev VM (../../hosts/t14s/vm.nix), whose store is the host's.
{ ... }:
{
  system.autoUpgrade = {
    enable = true;
    flake = "github:maxstreese/maxnix";
    operation = "boot";
    dates = "weekly";
    allowReboot = false;
    # Without this the command carries --upgrade, which is for channels,
    # and this machine has none (../base/rebuild.nix).
    upgrade = false;
  };

  systemd.services.nixos-upgrade = {
    wants = [ "nix-gc.service" ];
    after = [ "nix-gc.service" ];
  };
}
