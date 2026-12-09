# claude-without <rule>[,<rule>…] [claude arguments…]: one Claude Code
# session with some of my rules (~/.claude/rules/<rule>.md) left out.
#
# For finding out whether a rule still does anything: the rules are store
# symlinks, so taking one away for good is an edit to ../claude.nix and a
# rebuild, which is too slow to compare with. `claudeMdExcludes` is Claude
# Code's own setting for skipping instruction files by path, and --settings
# adds it for this one run. Checked 2026-12-09 on 2.1.334: it applies to
# the user's rules, symlinks into the store included, and to a resumed or
# forked session as well as a new one.
#
# A --settings of your own after this one replaces it.

if [ $# -lt 1 ] || [ "$1" = -h ] || [ "$1" = --help ]; then
  echo "usage: claude-without <rule>[,<rule>…] [claude arguments…]" >&2
  exit 64
fi

rules_dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/rules
IFS=, read -ra names <<<"$1"
shift

patterns=()
for name in "${names[@]}"; do
  if [ ! -e "$rules_dir/$name.md" ]; then
    echo "claude-without: no rule $name; there are: $(cd "$rules_dir" && echo *.md | sed 's/\.md//g')" >&2
    exit 66
  fi
  patterns+=("**/.claude/rules/$name.md")
done

exec claude --settings "$(jq -cn '{claudeMdExcludes: $ARGS.positional}' --args "${patterns[@]}")" "$@"
