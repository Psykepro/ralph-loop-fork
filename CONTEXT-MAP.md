| path | type | LOC | summary | refs | used-by | entry | hot |
|---|---|---|---|---|---|---|---|
| hooks/ | dir | ~2600 | Stop-hook state machine (fork on stop, defer silently on pending bg agents, block on promise / doom-loop); herdr-only cleanup dispatch (pane close by `pane_id`); doom-loop fingerprint = plan-dir tick count + HEAD/tree with every CONTEXT-MAP.md and the checklist treated as bookkeeping | jq, herdr, git | Claude Code Stop hook config | hooks/stop-hook-fork.sh | yes |
| scripts/ | dir | ~3400 | Setup/fork/cancel/init helpers + live-install sync, herdr is the only backend (`--backend` is rejected loudly) | herdr, jq, git | hooks/, commands/ | scripts/setup-ralph-loop-fork.sh | yes |
| commands/ | dir | small | Slash-command docs for ralph-loop-fork, help, init, cancel | - | Claude Code CLI | commands/ralph-loop-fork.md | no |
| tests/ | dir | - | Shell test suite for hook + scripts, hermetic herdr stubs; `test-spawn-lineage.sh` covers lineage rows, SPAWN_* env, bind/sweep hooks, fingerprint exclusion; `test-stop-hook-spawns.sh` covers process starts on no-loop Stops and the sweep trigger; `test-progress-fingerprint.sh` covers tick-count progress + CONTEXT-MAP.md bookkeeping; `test-aeos-attach.sh` Test 23 drives the full doom state machine over notes-only vs productive fork sequences | jq | CI / manual runs | - | no |
| _project/ | dir | - | AEOS project scaffolding carried into this plugin repo | - | - | - | no |

## Key Exports
- `hooks/stop-hook-fork.sh` — Stop hook: forks new session per iteration (herdr), blocks on pending background agents / completion promise / doom-loop detection.
- `scripts/setup-ralph-loop-fork.sh` — entry point; rejects the removed `--backend` flag (herdr only since v0.26.0), resolves model/effort, worktree mode.
- `scripts/fork-terminal-herdr.sh`, `scripts/lib-herdr-backend.sh` — herdr-backend spawn + shared agent-name derivation (sanitize+hash to fit herdr's `[a-z][a-z0-9_-]{0,31}` charset).
- `scripts/lib-spawn-lineage.sh`, `scripts/spawn_registry.py`, `hooks/spawn-bind-hook.py`, `hooks/spawn-sweep-hook.py` — spawn lineage (fail-open; `spawn_registry.py` must stay byte-identical to the AEOS canonical module).
- `scripts/lib-launch-profile.sh` — optional launch-profile hook for herdr launches: `launch_profile_begin` (refuses on helper failure, before any pane exists), `launch_profile_prepare_pane` (PATH shim), `launch_profile_cleanup_pane`; absent project helper = no profile/shim. Also `_lp_inherit_env`: copies `RALPH_INHERIT_ENV` (default `CLDY_SESSION AEOS_LAUNCH_PROFILE CLAUDE_CONFIG_DIR`) set vars from the parent env onto `LP_HERDR_ENV`; a non-empty helper `env` replaces them.
- `scripts/lib-session-launch.sh` also holds `worktree_anchor_path <path>`: a relative worktree path resolves against the PRIMARY root when the cwd is a linked worktree (sibling, never nested); one stderr notice; refuses a bare/submodule layout. Used by `setup-ralph-loop-fork.sh` (anchors `--worktree-base`) and `setup-worktree.sh`. Test: `tests/test-worktree-primary-anchor.sh`.
- `scripts/lib-session-launch.sh` — `RALPH_DISALLOWED_TOOLS_ARG` + `RALPH_PARALLEL_SUBAGENTS_TEXT`, shared by all 4 claude launch sites and 6 prompt variants.

## Rules
- Plugin version bumps (`plugin.json`) + `scripts/sync-live-install.py` on every hook/script change — see host CLAUDE.md "AEOS-Only Rules".
- Every claude launch passes `$RALPH_DISALLOWED_TOOLS_ARG` in the `=` form (the flag is variadic; the space form eats the positional prompt). Guarded by `tests/test-wait-thrash-prevention.sh`.

- 2026-10-09: v0.21.0 — `dispatch_worktree_gc` registers the detached worktree-gc helper with the AEOS process
  registry (`aeos_proc.py register`, waits for the session pane pid); fail-open, one stderr line if absent/failing.
## Changelog
- 2026-12-25: v0.28.0 — a `--worktree` loop is not marked complete while the project's `worktree-gc.py --unsaved` names work that exists only in that folder (`refuse_if_unsaved` in `hooks/stop-hook-fork.sh`, before all four completion sites). At most 3 refusals; BLOCKER.md, a failing check and a project without the check never hold the loop. Test: `tests/test-unsaved-gate.sh`. Also: transcript records that copy the system prompt no longer count as undelivered task notifications (they parked loops).
- 2026-12-23: v0.27.4 — the inactive minion gate is gone from `hooks/stop-hook-fork.sh` (the minion feature was removed from AEOS); a leftover `minion_lock_path` setting is ignored. No hook file was removed.
- 2026-12-21: v0.27.3 — a loop started outside a Claude session (over ssh from another PC) takes its launcher from `SPAWN_PARENT_SESSION_ID` and the starting PC from `SPAWN_ORIGIN_MACHINE` (validated; a bad value is dropped with a ⚠️ line), stored in `state.json` as `launcher_session_id` / `launcher_origin_machine`; every loop row then carries `origin` (`spawn_registry.py spawn --origin`). Inside a Claude session the session itself stays the launcher. Test: `tests/test-spawn-lineage.sh` Tests 10-11.
- 2026-12-20: v0.27.1 — a launch from inside a linked worktree no longer nests the new worktree: a relative `--worktree-base` / worktree path is anchored at the primary checkout root (`worktree_anchor_path` in `scripts/lib-session-launch.sh`), with one stderr notice. Test: `tests/test-worktree-primary-anchor.sh`.
- 2026-12-19: v0.27.0 — `setup-worktree.sh` keeps a sparse worktree sparse: when a post-checkout hook made the new worktree sparse (AEOS rule `worktree-checkout` leaves old agent artifacts out), the `.claude/` and `_project/` untracked overlays copy only paths inside the sparse definition (`git sparse-checkout check-rules`), and the checklist dir and every `--copy-paths` entry are put back into it first (`git sparse-checkout add`). A non-sparse worktree is unchanged. Test: `tests/test-worktree-setup.sh` Test 8.
- 2026-12-15: v0.26.6 — the stop hook starts fewer processes on a session that is not in a loop: the spawn-registry sweep process is skipped in bash when the project has no `.claude/ralph-fork/` or a fresh `.last-sweep` stamp at a known registry dir (settings override or doubt still runs it), and the hook exits before `jq` and the transcript scan when no directory from PWD up holds a loop folder. Loop sessions are unchanged. Test: `tests/test-stop-hook-spawns.sh`.
- 2026-12-02: v0.26.5 — worktree-removal advice routes to the project's `python3 .claude/scripts/worktree-gc.py --apply --only <path>` when that script exists (AEOS projects deny a hand `git worktree remove`), else the git command. `cancel-ralph-loop-fork.sh` and `setup-ralph-loop-fork.sh` share a `_worktree_remove_cmd` helper; `README.md`, `commands/help-fork.md`, `commands/ralph-loop-fork.md` state both. The setup script's own rollback removal is unchanged.
- 2026-11-26: v0.26.3 — the built-in stop-hook reminder also tells loop sessions to create files with Write/Edit, never a shell heredoc or a command that reads stdin (the loop shell's stdin never closes, so `cat > f` waits forever and the loop parks on awaiting_background_agents); test 12a2 in `tests/test-state-tracking.sh`.
- 2026-11-26: v0.26.2 — the background-agent override also needs the pending set parked for a time floor (`RALPH_BG_AGENT_MIN_PARK_MIN`, default = `RALPH_BG_AGENT_WINDOW_MIN`, 45), so two quick stop-hook fires no longer fork a loop whose agents are still running. New state field `bg_agent_pending_since`. Tests in `tests/test-background-agent-detection.sh`. v0.26.1 — a sub-checklist loop never moves its split-plan folder to done/.
- 2026-11-13: v0.26.0 — herdr is the ONLY backend; every tmux path removed. `--backend` (any value) now exits 1 with "--backend was removed: herdr is the only backend"; `scripts/fork-terminal.sh` and `tests/test-tmux-exact-match.sh` deleted; the stop hook, cancel script, setup worktree launch, init check (herdr replaces tmux) and docs no longer touch tmux; `dispatch_worktree_gc` now resolves the pane shell pid via `herdr pane process-info` and passes `--kill-session herdr:<name>` (it previously silently skipped herdr loops). Old state.json files with `backend: tmux` are treated as herdr.
- 2026-10-22: v0.25.0 — loop completion/blocker/doom cleanup no longer leaves herdr panes that state.json does not list. The detached cleanup (`run_cleanup_detached`) closes the herdr `original_session_name` by pane (it called `tmux kill-session`, a no-op on a herdr agent name) and sweeps `herdr agent list` for agents named `ralph-<loop>-…-<hex6>` whose cwd is the loop root (a lost spawned_sessions write, or sessions forked by a worktree-fallback stop hook, left idle panes forever). The preserved final pane is kept. The detached script now defines `_lp_cleanup` (it was undefined there). Tests in `tests/test-detached-cleanup-herdr.sh`.
- 2026-10-22: v0.24.0 — a loop can no longer park forever on `awaiting_background_agents` with no agent running. The legacy transcript matcher only counts agents launched within `RALPH_BG_AGENT_WINDOW_MIN` (default 45), and consecutive defers with an unchanged pending set reach `RALPH_BG_AGENT_MAX_DEFERS` (default 2) → loud stderr line, flag cleared, `bg_agent_override_reason` recorded in state.json, loop forks (documented fail-open). New state field `bg_agent_pending_sig`. Tests 13-18 in `tests/test-background-agent-detection.sh`.
- 2026-10-14: v0.23.0 — the launch model/effort honour the owner's untracked dashboard overrides: `setup-ralph-loop-fork.sh` overlays the project's own `.claude/hooks/lib/config_overrides.py` when present (inert and tracked-file-only when absent or unusable). `spawn_registry.py` is untouched and stays byte-identical to the AEOS canonical copy.
- 2026-10-13: v0.22.1 — tests only, no hook change. `tests/test-aeos-attach.sh` Test 23 drives the real
  Stop hook fork by fork (threshold 3, loop and work in one tree, and loop in the primary with the work in a
  linked worktree): 47 forks of notes + root CONTEXT-MAP.md commits get one last-chance block at fork 4
  (baseline fork + 3 strikes) and BLOCKER.md at fork 5; a stall after progress is warned on the 3rd stalled
  fork and terminated on the 4th; productive runs (tick/code every 3rd fork, notes stretches of at most 2) are
  never warned. Red on v0.21.0 (12 assertions), green on v0.22.0+.
- 2026-10-12: v0.22.0 — doom-loop progress fingerprint no longer counts bookkeeping as progress. Component 1
  is now a tick count (`- [x]`/`- [X]` lines + `🟢 completed` rows, Session Notes excluded) across the
  checklist's directory instead of a content hash; every `CONTEXT-MAP.md` at any depth is bookkeeping in
  `find_last_non_checklist_commit` (basename match) and the working-tree pathspec
  (`:(exclude,glob)**/CONTEXT-MAP.md`); the worktree HEAD component uses the same bookkeeping-aware walk
  instead of raw `HEAD`. Cause: a loop writing only notes + mandatory root CONTEXT-MAP.md changelog commits
  (48 of 50 commits) never tripped the detector. Last-chance warning now tells a genuinely blocked session
  to write `BLOCKER.md` next to the checklist, not session notes. New `tests/test-progress-fingerprint.sh`;
  `test-inherit-account-env.sh` unsets ambient `SPAWN_*` vars. A fingerprint change resets `stuck_count`
  once on running loops. See `hooks/stop-hook-fork.sh`.
- 2026-10-07: v0.20.0 — stop hook now honors an owner BLOCKER.md beside the checklist (or at the worktree
  root): loop deactivated (`owner_blocker_present`), no new fork. Doom fingerprint excludes the checklist
  file from tree hashes so uncommitted Session-Notes writes no longer reset `stuck_count` every fork.
- 2026-10-07: v0.19.0 — forked herdr sessions inherit the parent's account env (`RALPH_INHERIT_ENV`,
  default `CLDY_SESSION AEOS_LAUNCH_PROFILE CLAUDE_CONFIG_DIR`) with no project helper needed; a non-empty
  helper `env` replaces the inherited set (no per-key merge), empty = no opinion. Names-only stderr note.
  New `tests/test-inherit-account-env.sh`.
- 2026-10-05: v0.18.0 — optional launch profile (herdr). When the project ships
  `.claude/hooks/lib/launch_profile.py`, session-1 (worktree mode) and fork launches add its `env` to the
  pane `--env` and run its `command_prefix` ahead of `claude` via a per-pane PATH shim; a failing helper
  refuses the spawn before any pane/registry row exists; shim removed at every plugin pane close.
  No helper = unchanged. New `scripts/lib-launch-profile.sh`, `tests/test-launch-profile.sh`.
- 2026-09-30: v0.17.0 — spawn lineage. Every loop session spawn records one `spawn` row (loop_id,
  iteration, prev_spawn_id, launcher parent from `state.json` `launcher_session_id`) in the spawn
  registry and exports `SPAWN_*` to the child (herdr `--env`, tmux `-e`) so a SessionStart hook
  (`hooks/spawn-bind-hook.py`, no-op when the project ships its own `spawn-bind.py`) binds the
  session. Registry module `scripts/spawn_registry.py` is a byte-identical copy of the canonical
  one (parity checked by `sync-live-install.py` via `AEOS_REPO_ROOT`). Stop hook fires a detached
  rate-limited sweep (`hooks/spawn-sweep-hook.py`) before any early exit; registry dirs are
  excluded from the doom-loop fingerprint. Kill-switch `SPAWN_REGISTRY_DISABLE=1`. New
  `tests/test-spawn-lineage.sh`. Standalone default dir: `<root>/.claude/spawn-registry/`.
- 2026-09-24: v0.16.0 — stop wait-thrash. Iterations busy-waited on background sub-agents
  (ScheduleWakeup / ListAgents / `ls` polling) instead of ending the turn, burning ~42-55% of
  an affected session's tokens; the prompt wrongly said the stop hook "holds the session open
  (BLOCK-and-wait)" although it has deferred silently since v0.8.0. All 4 launch sites now pass
  `--disallowedTools=ScheduleWakeup`, and the 6 prompt variants share one rewritten block
  telling the model to end its turn (new `scripts/lib-session-launch.sh`). Verified on CLI
  2.1.281: the flag removes the deferred tool (ToolSearch returns no match) in headless and
  herdr-interactive sessions. New `tests/test-wait-thrash-prevention.sh`, plus assertions in
  the herdr and tmux fork tests.
- 2026-08-11: v0.13.0 — `--backend` default flipped from `tmux` to `herdr`; `tmux` is now the
  explicit opt-in (`--backend tmux`). herdr binary + server-reachability checked at startup
  (retried 0/0.5/1s — a bare `VAR=$(cmd) || true` fix was needed here: an unguarded failing
  command substitution under `set -euo pipefail` silently kills the script, caught by a
  hermetic test flaking ~100% once introduced). tmux dependency check is now conditional on
  `--backend tmux` (previously unconditional, blocking herdr-only users with no tmux
  installed). New `tests/test-backend-default.sh` (6 assertions: default selection, explicit
  opt-out, both missing-binary/unreachable-server error paths, tmux-not-required regression
  guard). Non-worktree test fixtures pinned to `--backend tmux` explicitly so they stay
  hermetic against the new default. See `scripts/setup-ralph-loop-fork.sh`, `README.md`,
  `commands/ralph-loop-fork.md`.
- 2026-08-11: v0.12.0 — doom-loop fingerprint fix: mandatory per-session Notes-only
  commits/checklist edits no longer reset `stuck_count` (`strip_session_notes`,
  `find_last_non_checklist_commit` in `hooks/stop-hook-fork.sh`). Also documents the
  always-on default `--stop-hook-reminders` (code shipped earlier in 4713bad, never written
  up), and fixes `run_cleanup_detached()` — the code path that actually runs on loop
  completion, not `cleanup_ralph_sessions()` which has zero callers — which was still 100%
  hardcoded to `tmux kill-session`, silently leaking every herdr-backend loop's pane
  (`tests/test-detached-cleanup-herdr.sh`). See `hooks/stop-hook-fork.sh`.
- 2026-08-06: v0.11.3 — `extract_loop_from_worktree_state` (the WORKTREE FALLBACK) now requires `RALPH_LOOP_ACTIVE=1` before trusting a cwd==worktree_path match. Cause: an ordinary session that `cd`s into an active loop's worktree (e.g. to inspect it) satisfied the cwd predicate honestly and got misidentified as that loop's own spawned session — the Stop hook then mutated the loop's state (`awaiting_checklist_update`, `session_number`) and, on the next Stop event, really spawned a new tmux iteration for a loop nobody asked to continue. `fork-terminal.sh`'s `FORK_CMD` already unconditionally exports `RALPH_LOOP_ACTIVE=1` into every session it spawns (and unsets it nowhere else) — cwd inspection can't set env vars, so this is an exact identity check, not a location heuristic. See `hooks/stop-hook-fork.sh`.
- 2026-08-05: v0.9.0 — `--worktree` mode now REQUIRES `--base-ref <ref>` (no default, never the invoking cwd's ambient HEAD). Closes an ambient-branch-state bug: sibling worktrees (e.g. `cooperative_launch.py`) previously forked from whatever HEAD the invoking cwd happened to have at spawn time instead of an intended parent branch. `scripts/setup-worktree.sh` gains a new positional `BASE_REF` arg (after `BRANCH`, before `CHECKLIST_DIR`) and fails loudly if empty or unresolvable; `scripts/setup-ralph-loop-fork.sh` validates `--base-ref` is present whenever `--worktree` is passed and threads it through. Docs (`README.md`, `commands/help-fork.md`, `commands/ralph-loop-fork.md`) and `tests/test-worktree-setup.sh` (+8 new assertions) updated to match. See `scripts/setup-worktree.sh`, `scripts/setup-ralph-loop-fork.sh`.
- 2026-08-02: v0.8.0 — replaced bg-agent block-and-poll with defer-don't-block: pending background agents now exit the Stop hook silently (no `decision:block`), letting the queued `task-notification` resume the session naturally instead of forcing an instant re-stop cycle. Removes the v0.7.1 poll-interval sleep (now moot). Unverified risk accepted: the block existed to close an AC2 finish-vs-integrate race; no reproduction was re-run before switching. Test suite updated to assert silent defer instead of block; all 171 tests pass. See `hooks/stop-hook-fork.sh`, `tests/test-background-agent-detection.sh`.
- 2026-08-02: v0.7.1 — throttle bg-agent stop-hook re-poll rate (`RALPH_BG_POLL_INTERVAL_SECONDS`, default 15s sleep before re-emitting "still waiting" block) to cut wait-cycle spam in the transcript. Superseded by v0.8.0. See `hooks/stop-hook-fork.sh`.
