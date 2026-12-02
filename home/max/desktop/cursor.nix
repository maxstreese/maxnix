# The mouse pointer: which theme, at what size, and who is told.
#
# Until 2026-12-02 nothing declared one: niri asks for the theme "default",
# no such theme was installed, and its log said so on every new pointer shape
# ("error loading xcursor default@24: no default icon"). It then draws a
# pointer built into niri, one bitmap that it cannot scale: passable while
# the monitor ran at scale 1.5, about twice as large as it should be once
# ../../../hosts/t14s/laptop.nix put the monitor at scale 1, which is how
# this was noticed.
#
# Now Bibata's "Modern" shapes, a black rounded arrow, picked the same day
# from a sheet of the themes nixpkgs packages, with one change: the outline
# is not Bibata Classic's white but the lilac of the focus ring, so the
# pointer and the window it is over are marked in the same colour. Adwaita,
# GTK's own default, stood here for an hour first; Bibata's white "Ice" and
# the stock Classic were tried and taken back.
{ pkgs, ... }:
let
  # The theme's name, which is a directory in the package below and what both
  # readers at the bottom are given.
  name = "Bibata-Modern-Maxnix";

  # In pixels at scale 1. Bibata is built at 16, 20, 22, 24, 28, 32, 40, 48,
  # 56, 64, 72, 80, 88 and 96; a size in between gets the nearest of these.
  # 20 and not the conventional 24, which looked large on the 27" monitor at
  # scale 1 (2026-12-02).
  size = 20;

  # Fill and outline. The outline is the colour Dux Modular Shell writes as
  # niri's active focus ring (~/.config/niri/dms/colors.kdl, `active-color`),
  # the primary of its default theme. Copied, not read: DMS writes that file
  # at run time, the pointer is drawn at build time. Change the shell's theme
  # and this stays lilac until the value here is changed too.
  fill = "#000000";
  outline = "#d0bcff";

  # Bibata as nixpkgs builds it, with the bitmaps drawn here.
  #
  # Upstream draws every pointer once, as an SVG in three placeholder colours
  # (green fill, blue outline, red for the hourglass's body), and gets each
  # of its variants by substituting them (render.json: Classic is black,
  # white, black). nixpkgs skips that step and downloads the bitmaps upstream
  # rendered, which is why only upstream's three colourings exist there. So
  # the substitution is done here, with librsvg in place of upstream's
  # headless browser, at the 256 px its build configuration expects, and
  # `ctgen` then cuts the X cursor sizes from them as it does in nixpkgs.
  # Other colours in the SVGs (the spinner's four) are left as drawn.
  # Compared with the stock Classic when built: the same 145 names, and the
  # same hotspots on the dozen shapes looked at.
  #
  # Only the right-handed "Modern" set is built: one theme instead of twelve.
  bibata-maxnix = pkgs.bibata-cursors.overrideAttrs (old: {
    pname = "bibata-modern-maxnix";

    # The downloaded bitmaps are not used.
    bitmaps = null;

    nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.librsvg ];

    buildPhase = ''
      runHook preBuild

      mkdir bitmaps
      find -L svg/modern -name '*.svg' | while read -r svg; do
        sed -e 's/#00FF00/${fill}/gI' \
            -e 's/#0000FF/${outline}/gI' \
            -e 's/#FF0000/${fill}/gI' \
            "$svg" \
          | rsvg-convert -w 256 -h 256 -o "bitmaps/$(basename "$svg" .svg).png"
      done

      ctgen configs/normal/x.build.toml -p x11 -d bitmaps -n '${name}' \
        -c 'Bibata Modern, black with the focus ring colour as outline'

      runHook postBuild
    '';
  });
in
{
  # Two declarations because there are two readers: niri draws the pointer
  # for itself and for clients that only name a shape (and exports
  # XCURSOR_THEME and XCURSOR_SIZE to what it spawns), while
  # home.pointerCursor also links the theme as "default" under ~/.icons, for
  # anything that asks for that name. hosts/z690-wsl declares its own, having
  # no desktop role.
  home.pointerCursor = {
    enable = true;
    package = bibata-maxnix;
    inherit name size;
  };
  wayland.windowManager.niri.settings.cursor = {
    xcursor-theme = name;
    xcursor-size = size;
  };
}
