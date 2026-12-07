---
name: commit
description: Create a git commit for the current changes. Use when the user asks to commit.
disable-model-invocation: true
argument-hint: [repository directory] [hint for the message]
allowed-tools: Bash(git add *) Bash(git commit *) Bash(git status *) Bash(git diff *) Bash(git log *) Bash(git branch *) Bash(git -C * add *) Bash(git -C * commit *) Bash(git -C * status) Bash(git -C * status *) Bash(git -C * diff) Bash(git -C * diff *) Bash(git -C * log) Bash(git -C * log *) Bash(git -C * branch *)
---

Create a git commit. Arguments: $ARGUMENTS

The arguments are optional free text: a repository's directory, a hint for
the message, or both. A first word that is an existing directory names the
repository; the rest is the hint.

## Repository

The working directory need not be a repository: it may be a workspace
holding several. Commit in the first of these that applies:

1. the directory named in the arguments,
2. the working directory, if it is inside a repository,
3. the repository this conversation has been working in,
4. otherwise ask me which one, listing the candidates.

For a repository other than the working directory, write every git command
as `git -C <directory> …`. Never `cd` into it: that would move the session's
working directory for everything that follows.

## Context

Gather it before proposing anything, in one round of parallel calls, each
with `-C <directory>` where the rule above says so:

- `git branch --show-current`
- `git status --short`
- `git diff --cached`
- `git diff`
- `git log --oneline -10`

When `git status` fails because the working directory is not a repository,
continue down the list above. A repository with no commits yet makes
`git log` fail, which is fine.

## Task

- If something is staged, commit only that. Otherwise propose which files to stage.
- If the changes cover unrelated concerns, propose splitting them into separate commits.
- Match the style of the recent commits (e.g. Conventional Commits if the repo uses them).
- If the branch name contains a Jira issue id (e.g. `PROJ-123`), start the subject with `[PROJ-123]`,
  also in repos that use Conventional Commits (e.g. `[PROJ-123] fix(auth): ...`).
- Subject: imperative mood, ideally ≤50 characters (max 72), no trailing period,
  specific enough to identify the change in `git log --oneline`.
- Add a body unless the subject says everything (typos, renames, version bumps,
  formatting). Separate it with a blank line and wrap at 72 columns.
- The body explains why: the problem or motivation, the approach where it isn't
  obvious, rejected alternatives, and side effects or risks. Include numbers for
  performance claims. Don't restate the diff file by file.
- The message must stand on its own: no references to this conversation.
- Put references in trailers at the end, e.g. `Fixes: <sha> ("<subject>")`,
  `Refs: <issue>`, `BREAKING CHANGE: <description>`.
- End the message with the attribution trailer from Claude Code's git
  instructions (set via the `attribution` setting). Leave it out of the
  choice list options.

Before committing, ask me via a UI choice list instead of plain text:
- The first option is the recommended message.
- Then one or two alternative messages.
- The last option is to restate the message completely.
If I choose a concrete message, treat that as approval and commit immediately with that exact message, followed by the attribution trailer.
Only if I choose the restate option, continue the discussion instead of committing.
