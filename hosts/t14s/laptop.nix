# What a laptop runs beside the desktop: real-time audio, battery and power
# profiles, firmware updates and the weekly check for them — and the state of
# each that must survive the wiped root. Bluetooth itself needs nothing here:
# nixpkgs' facter modules turn it on from the hardware report (./facter.json),
# which found the T14s's controller.
#
# On every VM too. DMS's battery and power widgets read these over D-Bus, and
# in the VM they then find a service with nothing to report rather than none
# at all — which is also what tests/desktop.nix checks. Bluetooth stays
# metal-only: the VMs have no controller and no hardware report.
{
  config,
  lib,
  pkgs,
  ...
}:
{
  # Real-time scheduling for PipeWire. Without it every session's PipeWire
  # logs "mod.rt: RTKit error: org.freedesktop.DBus.Error.ServiceUnknown" and
  # runs audio at normal priority — harmless in a VM, crackles on a laptop
  # under load.
  security.rtkit.enable = true;

  # The touchpad is off (decided 2026-11-16): this ThinkPad's is poor, it is
  # off on the Ubuntu install too, and the TrackPoint does the pointing. In
  # niri's input settings, which is libinput's "send events: disabled", the
  # same switch GNOME's touchpad toggle sets there. It covers the session
  # and its lock screen, not the greeter, which runs a niri of its own and
  # is only seen after a logout. Here and not in home/max/desktop/niri.nix
  # because it is a fact about this laptop, not about the desktop.
  home-manager.users.max.wayland.windowManager.niri.settings.input.touchpad.off = { };

  # The desk's monitor, an LG UltraGear: a 27" 2560x1440 panel at up to
  # 144 Hz. It also advertises 3840x2160 modes, capped at 60 Hz, which it
  # accepts and scales down itself (meant for consoles). niri takes the
  # largest mode and so chose that one, with scale 1.5 on top: the Vega
  # rendered 2.25 times the pixels the panel shows, at 60 Hz and softer than
  # native. Found 2026-12-02 while looking into poor video in calls; the
  # panel's size is read off the mode list (144 Hz exists only at 1440p),
  # not off its EDID.
  #
  # 120 Hz and not the panel's 144: this is a machine for work and video,
  # not games. 120 divides evenly by 24, 30 and 60, so calls and films are
  # paced evenly, where 144 shows 30 and 60 fps with uneven frame times (the
  # monitor reports no variable refresh rate). It is also a sixth less to
  # draw while something animates, and Firefox runs page animations at the
  # display's rate. 60 Hz is the next step down if the Vega needs the room.
  #
  # Named by what the monitor reports, make, model and serial, and not by
  # connector: it reaches the laptop through the dock, as DP-3 that day, and
  # which of DP-1 to DP-5 it gets depends on the ports used. A rule on the
  # connector would then stop applying without a word, which is how the 4K
  # mode went unnoticed in the first place. The serial is no secret and the
  # repo is public; weighed 2026-12-02 against sops (the value would only
  # exist at run time, so the generated config would have to include a file
  # the build cannot see) and kept in the clear. A replacement monitor needs
  # this line changed. niri ignores the block while the monitor is away.
  #
  # Here for the same reason as the touchpad: a fact about this laptop's
  # desk, not about the desktop.
  #
  # `_children` and not `settings.output`, because there is more than one
  # output node; the list joins the workspaces' in
  # ../../home/max/desktop/niri.nix, and order between the two kinds does
  # not matter.
  home-manager.users.max.wayland.windowManager.niri.settings._children = [
    {
      output = {
        _args = [ "LG Electronics LG ULTRAGEAR+ 301NTLE4P640" ];
        mode = "2560x1440@119.998";
        scale = 1.0;
      };
    }

    # The office desk: the Eizo (below) above the open laptop, the laptop's
    # panel directly under it with their left edges in line, as arranged
    # in DMS's display settings on 2026-12-15. Declared since that day,
    # because DMS does not keep an arrangement: it sets positions through
    # `niri msg output` when its settings are saved and at no other time,
    # by connector, and niri remembers those only until it exits. The Eizo
    # was DP-6 on 2026-12-09 and DP-7 on 2026-12-15, came up beside the
    # laptop instead of above it, and had to be arranged again. DMS also
    # writes ~/.config/niri/dms/outputs.kdl, which nothing here includes.
    #
    # The Eizo's mode and scale stay niri's choice, the native mode at scale
    # 1 (so it is 1080 high, which is the panel's y). The panel's mode too,
    # but not its scale: niri picks 1.25 for a 14" 1920x1080 panel, which
    # made everything a quarter larger than on either desk's monitor and
    # looked oversized with the laptop on its own (2026-12-29). Scale 1
    # matches the monitors. The panel by connector: eDP-1 is the one name
    # that cannot move. The LG has no position, so niri puts it to the right
    # of whatever else is on; at the home desk the lid is shut and it is
    # alone.
    {
      output = {
        _args = [ "Eizo Nanao Corporation EV2450 38601087" ];
        position._props = {
          x = 0;
          y = 0;
        };
      };
    }
    {
      output = {
        _args = [ "eDP-1" ];
        scale = 1.0;
        position._props = {
          x = 0;
          y = 1080;
        };
      };
    }
  ];

  # The office desk's monitor, an Eizo EV2450 (24", 1920x1080) above the
  # open laptop: comms and maxnix live on it while it is connected
  # (2026-12-09). By make, model and serial for the reason given above.
  # The home desk's LG is not pinned to: a workspace takes one output, and
  # this is the desk where the laptop is open as a second screen.
  maxnix.niri.workspaceOutput = "Eizo Nanao Corporation EV2450 38601087";

  # The dock's microphone jack is not a microphone. The ThinkPad USB-C dock
  # has a headset jack and reports its input as a source whether or not
  # anything is plugged in, and WirePlumber ranks it above the AirPods and
  # the laptop's own microphones (priority 2100, against 2010 and 2000). So
  # with the AirPods away it could become the default, and a call page
  # opened then records silence and remembers the choice. Nothing is ever
  # plugged in there, so the source is switched off (2026-12-02); the
  # webcam's microphone, ranked first, and the laptop's stay. The jack's
  # output is left alone.
  services.pipewire.wireplumber.extraConfig."51-dock-microphone-off" = {
    "monitor.alsa.rules" = [
      {
        matches = [ { "node.name" = "~alsa_input.usb-Lenovo_ThinkPad_USB-C_Dock_Audio.*"; } ];
        actions.update-props."node.disabled" = true;
      }
    ];
  };

  # Wi-Fi power save off, for calls: with it on, the radio dozes between
  # packets, which can add delay and jitter. Unset, NetworkManager leaves it to
  # the kernel, whose default is on (CONFIG_CFG80211_DEFAULT_PS=y). On battery
  # too: this laptop is nearly always plugged in, so the power it costs matters
  # little. Set 2026-12-30 as a precaution, its effect not measured; before it,
  # the ping to the gateway was 3.8 ms at the median and 8.8 ms at p95 over 7
  # days (the Calls dashboard shows it since).
  networking.networkmanager.wifi.powersave = false;

  # Battery state, for DMS's battery widget (Quickshell's UPower service).
  services.upower.enable = true;

  # Power profiles — power saver, balanced, performance — for DMS's power
  # widget, which reads org.freedesktop.UPower.PowerProfiles: the interface
  # power-profiles-daemon provides. Not TLP, which conflicts with it and
  # which DMS does not talk to. Which driver it uses on this Ryzen —
  # amd-pstate's energy preference or the ACPI platform profile — shows only
  # on the hardware: `powerprofilesctl`. Decided 2026-10-14.
  services.power-profiles-daemon.enable = true;

  # Firmware updates from the LVFS, where Lenovo publishes ThinkPad firmware;
  # which of this machine's is there shows on the hardware, with
  # `fwupdmgr refresh` and `fwupdmgr get-updates`. A UEFI update is staged, applied at the next
  # boot, and recorded in /var/lib/fwupd, which is why that is preserved
  # (../../modules/metal/persistence.nix) — on the wiped root, fwupd would forget it had one
  # pending across exactly the reboot that applies it.
  services.fwupd.enable = true;

  # fwupd installs nothing by itself and says nothing either: unasked, a
  # firmware update goes unnoticed for years. So once a week max's session
  # asks it and, when there are updates, shows a notification naming them
  # (./firmware-check.nix). Only that. Flashing stays `fwupdmgr update` and a
  # reboot by hand: it cannot be rolled back, so it is not something a timer
  # does.
  #
  # A user unit, for max alone, because the notification goes to the session's
  # own bus; reading from fwupd needs no root. Persistent, so a week the
  # laptop was off at the scheduled time is caught up at the next login.
  home-manager.users.max.systemd.user = {
    services.firmware-check = {
      Unit.Description = "Check for firmware updates and notify";
      Service = {
        Type = "oneshot";
        ExecStart = lib.getExe (
          pkgs.callPackage ./firmware-check.nix { fwupd = config.services.fwupd.package; }
        );
      };
    };
    timers.firmware-check = {
      Unit.Description = "Check for firmware updates weekly";
      Timer = {
        OnCalendar = "weekly";
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };

  # Dictation transcribes on the Radeon: voxtype's Vulkan build in place of
  # the plain one the desktop installs (../../home/max/desktop/voxtype.nix,
  # which has the measurement: about 9 s for a 10 s clip against 150 s on the
  # CPU). Here because it is a fact about this laptop's graphics. The dev VM
  # inherits it and has no Vulkan device; untried there, and dictation has no
  # microphone in it anyway.
  home-manager.users.max.services.voxtype.package = pkgs.voxtype-vulkan;
}
