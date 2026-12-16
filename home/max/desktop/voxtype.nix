# Dictation: speak, and the words are typed into the focused window.
#
# Voxtype (decided 2026-12-16). It transcribes on this machine with a Whisper
# model, so nothing spoken leaves it, and it is driven by a compositor bind
# rather than a hotkey grabbed from the keyboard device, which would need max
# in the `input` group. Home Manager's module runs `voxtype daemon` as a user
# service of the graphical session and the bind in ./niri.nix talks to it.
#
# One press starts a recording, the next ends it and types the text. A toggle
# and not push-to-talk: niri runs a bind on the press and has no bind for the
# release. While it records, voxtype shows its own panel at the bottom of the
# screen (osd, on by default), which is all the indicator there is; the shell
# shows nothing.
#
# Typing goes through wtype, the first of the tools the package puts on
# voxtype's PATH that works here (`voxtype setup check`, 2026-12-16): a
# Wayland virtual keyboard, no privileges, and it carries its own keymap, so
# the `de` layout does not matter to it. dotool is the next in line and would
# need /dev/uinput, which is root's.
#
# ── Which build ────────────────────────────────────────────────────────────
#
# The plain package here, which runs on anything, and the accelerated one
# where a host says so (../../../hosts/t14s/laptop.nix): which GPU there is, is a
# fact about a machine. The plain build is the correct default and a slow
# one. Measured 2026-12-16 on the ThinkPad with the `small` model, on a 10 s
# German and an 8 s English clip from espeak-ng: 150 s and 175 s on the CPU
# (16 threads; over 110 s with --threads 8), 9 s and 7 s through Vulkan,
# model load included. So on a machine without a GPU build this is installed
# and not really usable, the dev VM among them, which has no microphone
# either.
#
# ── The model ──────────────────────────────────────────────────────────────
#
# `small`, the multilingual one, with the language detected per recording:
# German and English are both dictated here, and the `.en` models only know
# English. Both test clips were detected correctly (p = 0.93 and 0.98).
# Whether `small` is accurate enough for real speech is not known yet: the
# clips were a synthetic voice. `large-v3-turbo` is the next step up.
#
# The model is not in the store. `loadModels` makes a second user service
# download it to ~/.local/share/voxtype/models before the daemon starts: 488
# MB from Hugging Face, once, 20 s here. A later run finds the file and
# returns at once without the network (tried). So a first login offline has
# no model, and the loader retries every 30 s until it has one. Kept out of
# the backup (../../../modules/metal/backup.nix).
#
# ── Meetings ───────────────────────────────────────────────────────────────
#
# `voxtype meeting start` transcribes continuously and can take, besides the
# microphone, what the machine is playing (meeting.audio.loopback_device,
# `auto` by default and left there): a talk, a recording, the other side of a
# call. Off unless enabled, and enabled here.
#
# Recording what others say in a call without their consent is a criminal
# offence in Germany (§ 201 StGB), also for a participant and also when the
# transcript stays on this machine. The setting cannot tell a meeting from a
# podcast, so it is not what keeps this legal; when it is started is. Decided
# 2026-12-16: loopback stays available, its use is max's responsibility, and
# meeting mode has no bind, so that capturing the machine's audio is always a
# typed command and never a slipped key.
{ ... }:
{
  services.voxtype = {
    enable = true;
    loadModels = [ "small" ];

    settings = {
      # The bind in ./niri.nix does this. Voxtype's own hotkey reads the
      # keyboard through evdev, is on by default, and only logs a failure
      # here, max not being in `input`.
      hotkey.enabled = false;

      whisper = {
        model = "small";
        language = "auto";
      };

      meeting.enabled = true;
    };
  };
}
