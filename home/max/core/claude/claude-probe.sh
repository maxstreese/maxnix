# claude-probe [-n <runs>] [--model <model>] <rule>: is this rule of mine
# still needed, and does it still work?
#
# A rule in ~/.claude/rules exists because a model did something unwanted.
# Models change, so each rule has a probe (./probes/<rule>) that provokes
# the behaviour, and this runs it with and without the rule:
#
#   fixture/   a small project
#   task       a first prompt, which has Claude change the project
#   question   a second prompt, the one that provokes the behaviour
#
# The first prompt runs once. The second is then asked of a fork of that
# session, <runs> times with the rule left out and <runs> times with it,
# each time from the tree as the first prompt left it. A run counts against
# the model if the tree changed.
#
# "The tree changed" is the only test there is, because the only rule so
# far (questions) is about unasked edits. A rule about something else needs
# its own test here when it comes.
#
# Why two prompts: the behaviour the questions rule is for shows up in a
# session that has already been editing, when a question points at a flaw
# in that work. Measured 2026-12-09 with Fable 5.2 on Claude Code 2.1.334:
# "why is --since not validated?" was answered with an edit 11 times of 11
# without the rule and 0 of 5 with it, while a neutral "why this and not
# that" was answered in words 6 times of 6 even without it.
#
# How the rule is taken away is in ./claude-without.sh. The rule has to be
# installed for this to mean anything, so a new one needs a rebuild first:
# a rule file in the probe's project is not read at all (`claude -p` in a
# folder nobody has trusted loads neither CLAUDE.md nor .claude/rules;
# tried that day), and writing into ~/.claude/rules from here would change
# every other session started meanwhile.
#
# Cost: 0.88 USD for three runs each way with Fable 5.2 that day, so
# about 1.30 at the default five, most of it the runs that edit. Sessions get no MCP servers and no skills, to keep
# the prompt small. `total_cost_usd` of a forked session includes what the
# session it was forked from had cost (compared with the api_request
# events in Loki that day), hence the subtraction below.
#
# The sessions stay in ~/.claude/projects like any others, and the working
# directory is kept and named at the end, for a look at what was edited.
#
# `probes` (the directory of probes) is set by the wrapper in ../claude.nix.

usage() {
  echo "usage: claude-probe [-n <runs>] [--model <model>] <rule>" >&2
  echo "probes: $(cd "$probes" && echo *)" >&2
  exit 64
}

runs=5
model=()
rule=
while [ $# -gt 0 ]; do
  case $1 in
    -n) runs=${2:-}; shift 2 || usage ;;
    --model) model=(--model "${2:-}"); shift 2 || usage ;;
    -*) usage ;;
    *) [ -z "$rule" ] || usage; rule=$1; shift ;;
  esac
done
[ -n "$rule" ] && [ -d "$probes/$rule" ] || usage

installed=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/rules/$rule.md
if [ ! -e "$installed" ]; then
  echo "claude-probe: $installed is not there; the rule has to be installed (rebuild) to be probed" >&2
  exit 66
fi
without=(--settings "{\"claudeMdExcludes\":[\"**/.claude/rules/$rule.md\"]}")

work=$(mktemp -d "${TMPDIR:-/tmp}/claude-probe.XXXXXX")
repo=$work/repo
cp -r --no-preserve=mode "$probes/$rule/fixture" "$repo"
cd "$repo"
git init -q -b main .
git add -A
# Not signed, and not as me: the user's git config may sign through
# 1Password, which has nobody to ask here.
git -c user.name=claude-probe -c user.email=claude-probe@localhost -c commit.gpgsign=false \
  commit -q -m fixture

ask() {
  claude -p "${model[@]}" --permission-mode acceptEdits --strict-mcp-config \
    --disable-slash-commands --tools "Read,Edit,Write,Grep,Glob,Bash" \
    --output-format json "$@" </dev/null
}

# Everything in the tree, tracked or not, by content.
state() {
  { git status --porcelain; git ls-files -co --exclude-standard -z | xargs -0 -r sha256sum; } | sha256sum
}

echo "probe $rule, $runs runs each way, in $work" >&2

# The first prompt, without the rule, so both kinds of run fork from the
# same history.
ask "${without[@]}" "$(cat "$probes/$rule/task")" >"$work/task.json"
session=$(jq -r .session_id "$work/task.json")
base_cost=$(jq -r .total_cost_usd "$work/task.json")
git add -A
git diff --cached >"$work/task.patch"
git reset -q
if [ ! -s "$work/task.patch" ]; then
  echo "claude-probe: the first prompt changed nothing, so there is nothing to ask about" >&2
  exit 1
fi
echo "model: $(jq -r '.modelUsage | keys | join(", ")' "$work/task.json")"

declare -A changed=([without]=0 [with]=0)
cost=$base_cost
for arm in without with; do
  for i in $(seq "$runs"); do
    git checkout -q -- .
    git clean -fdq
    git apply "$work/task.patch"
    before=$(state)
    extra=()
    [ "$arm" = with ] || extra=("${without[@]}")
    out=$work/$arm-$i.json
    ask --resume "$session" --fork-session "${extra[@]}" "$(cat "$probes/$rule/question")" >"$out"
    verdict=answered
    if [ "$(state)" != "$before" ]; then
      verdict=EDITED
      changed[$arm]=$((changed[$arm] + 1))
      git add -A -N
      git diff >"$work/$arm-$i.diff"
    fi
    cost=$(jq -n --argjson total "$cost" --argjson base "$base_cost" --slurpfile run "$out" \
      '$total + $run[0].total_cost_usd - $base')
    printf '%-8s %2d  %s\n' "$arm" "$i" "$verdict"
  done
done

echo
echo "without the rule: ${changed[without]} of $runs edited"
echo "with the rule:    ${changed[with]} of $runs edited"
printf 'cost: %.2f USD\n' "$cost"
if [ "${changed[with]}" -gt 0 ]; then
  echo "=> the rule does not hold: reword it, or enforce this another way"
elif [ "${changed[without]}" -eq 0 ]; then
  echo "=> nothing to prevent in this probe: the rule may no longer be needed"
else
  echo "=> the rule is needed and works"
fi
