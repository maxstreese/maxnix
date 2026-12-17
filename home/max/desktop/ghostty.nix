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
{ config, ... }:
{
  programs.ghostty.enable = true;

  # epoll, not io_uring (which `auto` picks). A thread that waits for events
  # in io_uring is counted by the kernel as waiting for I/O, and ghostty
  # keeps two such threads per window, so with five windows open and the
  # NVMe idle this machine read 34% iowait across all cores and 88% I/O
  # pressure (2026-12-17, ghostty 1.4.0, kernel 6.18.66): every "CPU busy"
  # and every PSI graph was wrong by that much. The kernel has an opt-out
  # since 6.15 (IORING_ENTER_NO_IOWAIT); libxev, ghostty's event loop, does
  # not pass it yet (docs/blocked.toml, `ghostty-io-uring-iowait`). ghostty's
  # own docs find no difference between the two backends in memory, CPU or
  # latency. Read only at start, and every window lives in the one service:
  # a change here arrives when that restarts, which closes them all, or at
  # the next login. README "Findings worth keeping".
  programs.ghostty.settings.async-backend = "epoll";

  # Colours from the shell: DMS generates this file from the wallpaper
  # through matugen, as it does for niri's focus ring, and until 2026-12-07
  # nothing loaded it, so the terminal sat in ghostty's default colours
  # beside a shell that themes everything else. Neovim draws with the
  # terminal's sixteen colours (../core/nvim/maxnix.lua), so this palette is
  # the editor's as well.
  #
  # `config-file`, not `theme = dankcolors`, for the leading `?`: it makes
  # the file optional, and it is absent on a fresh install until the shell
  # has run once and wherever DMS does not run, where a missing theme would
  # be a config error in every new window. The same reason niri's include
  # of DMS's colours is `optional=true`. A theme file is an ordinary config
  # file, so the two load alike.
  programs.ghostty.settings.config-file = "?${config.xdg.configHome}/ghostty/themes/dankcolors";
}
