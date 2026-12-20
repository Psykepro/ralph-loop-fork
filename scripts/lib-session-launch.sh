#!/bin/bash

# Shared launch constants for every loop session spawn: session 1 and forks.
# Sourced by setup-ralph-loop-fork.sh, fork-terminal-herdr.sh and setup-worktree.sh so the
# launch sites and prompt variants
# cannot drift apart.

# Iterations busy-waited on background sub-agents with ScheduleWakeup instead
# of ending the turn. The = form is required: --disallowedTools is variadic,
# so the space form swallows the positional init message that follows it.
RALPH_DISALLOWED_TOOLS_ARG="--disallowedTools=ScheduleWakeup"

# The stop hook defers silently while sub-agents are pending (v0.8.0); it
# does not hold the session open, so the model must end its own turn.
RALPH_PARALLEL_SUBAGENTS_TEXT='PARALLEL SUB-AGENTS:
- Sub-agents run in the background by default; their results arrive as task notifications on a
  later turn, not inline. Launch as many as you need, in one message for parallelism.
- After launching background sub-agents, END YOUR TURN with a short text-only reply. Each
  result re-invokes you automatically as a new turn; the loop does not advance while any
  sub-agent you launched is still pending.
- Do NOT wait by polling: no ScheduleWakeup, no repeated ListAgents calls, no ls/sleep loops
  over output folders. For a genuine timed wait on external work, run a single Bash command
  with run_in_background and end your turn.
- Do NOT declare completion or output the promise until you have received and integrated every
  sub-agent result.
- Do NOT spawn new sub-agents after outputting the promise.'

# worktree_anchor_path <path>: prints <path>, anchored at the PRIMARY checkout root when the cwd is a
# linked worktree and <path> is relative, so a new worktree is always a sibling, never nested inside the
# launching worktree. One notice goes to stderr (stdout carries only the path). Returns 1 when the cwd is
# a linked worktree whose primary root cannot be resolved (a bare or submodule layout): refuse, never guess.
worktree_anchor_path() {
  local path="$1" git_dir common primary
  [[ "$path" == /* ]] && { printf '%s\n' "$path"; return 0; }
  git_dir=$(git rev-parse --git-dir 2>/dev/null) || { printf '%s\n' "$path"; return 0; }
  common=$(git rev-parse --git-common-dir 2>/dev/null) || { printf '%s\n' "$path"; return 0; }
  git_dir=$(cd "$git_dir" && pwd -P) || return 1
  common=$(cd "$common" && pwd -P) || return 1
  if [[ "$git_dir" == "$common" ]]; then
    printf '%s\n' "$path"
    return 0
  fi
  if [[ "$(basename "$common")" != ".git" ]]; then
    echo "Error: cwd is a linked worktree but the primary root cannot be derived from $common (bare or submodule layout); pass an absolute worktree path." >&2
    return 1
  fi
  primary=$(dirname "$common")
  echo "ℹ️ cwd is a linked worktree: resolving relative worktree path '$path' against the primary checkout $primary (worktrees stay siblings, never nested)" >&2
  printf '%s/%s\n' "$primary" "$path"
}
