# git.
#
# Carried over from the host's hand-written ~/.gitconfig, which existed
# only there: a fresh guest had no git identity at all, so the first
# commit made inside would have been rejected. Now it is a build artifact
# like every other dotfile here — which also means `git config --global`
# stops working, because ~/.config/git/config becomes a store symlink.
# Edit this file and rebuild instead.
#
# Spelling note: this Home Manager version folded userName, userEmail and
# aliases into a freeform `settings` block, the same modernisation that
# caught the ssh config.
#
# Only the personal identity is here. If work repositories ever land in
# the guest, `programs.git.includes` takes a `condition` such as
# "gitdir:~/work/" with its own `contents`, so the address follows the
# directory rather than the machine.
#
# Commit signing is not here: it goes through the 1Password desktop app, so it
# lives with it in ../desktop/onepassword.nix and only machines with that app
# sign.
{ pkgs, ... }:
{
  programs.git = {
    # This installs git into the user profile as well. It is the same store
    # path as the system-wide one in modules/base/default.nix, which
    # stays: the guest needs git to clone this repo before a user profile
    # exists at all.
    enable = true;

    # Becomes ~/.config/git/ignore, which git reads as the global excludes
    # file on its own — no core.excludesFile needed. Same list as the
    # host's ~/.gitignore_global.
    ignores = [
      # Scala
      ".bloop/"
      ".metals/"
      "project/metals.sbt"

      # Java
      "*.classpath"
      "*.project"
      "*.factorypath"
      "*.settings"

      # Editors
      ".idea/"
      ".vscode/"

      # Assistants
      ".aider*"
      "**/.claude/settings.local.json"
    ];

    settings = {
      user.name = "Max Streese";
      user.email = "max@streese.com";

      core.editor = "vim";
      init.defaultBranch = "main";

      # zdiff3 puts the common ancestor in the conflict markers, which makes
      # a three-way conflict readable rather than a guess.
      merge.conflictStyle = "zdiff3";

      # Every fetch, and so every pull, drops remote-tracking branches whose
      # branch is gone on the remote; without it origin/* only ever grows.
      # Not in the host's ~/.gitconfig, where the `cleanup` alias below was
      # the only thing that pruned; added 2026-11-30. Local branches are
      # left alone: git has no setting that deletes those.
      fetch.prune = true;

      # A pull replays local commits on top of the remote's instead of
      # merging them, so history stays a line. Unset, git refuses to pull
      # once the two have diverged and asks which of the two is wanted.
      pull.rebase = true;

      # That rebase needs a clean tree; this stashes what is uncommitted
      # before it and puts it back after, so a pull works mid-edit. If the
      # stash no longer applies, the changes stay in `git stash list`.
      rebase.autoStash = true;

      # The first push of a new branch sets its upstream, in place of the
      # error that names `--set-upstream origin <branch>`.
      push.autoSetupRemote = true;

      # delta as the pager, installed below. The asymmetry is the host's and
      # is reproduced rather than tidied: plain delta for reading diffs,
      # side-by-side only for the interactive filter (`git add -p`).
      core.pager = "delta";
      interactive.diffFilter = "delta --color-only --side-by-side";
      delta.navigate = true;

      alias = {
        # Fetch a .gitignore from gitignore.io: `git ignore scala,java`.
        ignore = "!gi() { curl -sL https://www.gitignore.io/api/$@ ;}; gi";

        # Pick a branch with fzf, delete it, prune the remote. Needs fzf.
        cleanup = ''!BRANCH=$(git branch -l --format='%(refname:short)' | grep -v 'main\|master' | fzf --prompt='Branch to delete: ') && git switch main && git pull && git branch -d $BRANCH && git remote prune origin'';

        # Clone as a bare repo plus a worktree for main.
        clone-aoe = ''!f() { repo="$1"; dir="$(basename "$repo" .git)"; git clone --bare "$repo" "$dir/.bare" && echo "gitdir: ./.bare" > "$dir/.git" && git -C "$dir" config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*' && git -C "$dir" fetch origin && git -C "$dir" worktree add main main; }; f'';
      };
    };
  };

  # Both are named by the settings above, so a missing one breaks git itself:
  # delta is the pager, and the `cleanup` alias shells out to fzf. They live
  # here rather than with the other tools in ./dev.nix because they are this
  # file's dependencies, not free-standing preferences.
  #
  # fzf's shell integration (Ctrl-T files, Alt-C directories) is a separate
  # Home Manager module, enabled in ./shell.nix, which installs the binary
  # too. It is listed here all the same, so that git keeps working if that
  # is ever switched off.
  home.packages = with pkgs; [
    delta
    fzf
  ];
}
