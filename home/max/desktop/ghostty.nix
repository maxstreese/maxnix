# The terminal: ghostty.
#
# niri opens a window by calling the `new-window` action of ghostty's D-Bus
# service (./niri.nix, Mod+T). Home Manager installs that service,
# D-Bus-activatable, by default: if no instance is running, the session bus
# asks systemd to start it; if one is, a window opens in ~20 ms instead of
# the ~300 ms a fresh process needs. Every window then lives in ghostty's
# own unit, app-com.mitchellh.ghostty.service — outside the compositor's
# cgroup, which is the separation niri's per-spawn scopes exist for.
#
# `ghostty +new-window` reaches the same service and was the bind until
# 2026-11-28, but it sends the caller's working directory along, and that
# wins over `window-inherit-working-directory` (on by default): run from
# /tmp it opened in /tmp; spawned by niri, always in the home directory. The
# bare action, called from /tmp with a window in a project focused last,
# opened in the project (ghostty 1.4.0). A window's directory is what the
# shell in it reports (the shell integration in ~/.bashrc), so behind tmux,
# which does not pass the report on, it is where tmux was started.
#
# Do not set `class` in ghostty's config: the docs warn it breaks the D-Bus
# activation the service relies on. Nothing else is configured yet; the
# defaults are what the tests' colour thresholds were checked against.
#
# ghostty replaced alacritty (2026-09-18). It renders through OpenGL, which
# virgl provides in the guest; the compositor tests draw a terminal and
# count colours, so a renderer that fails to come up fails the test.
{ ... }:
{
  programs.ghostty.enable = true;
}
