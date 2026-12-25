#!/bin/bash
# The Stop hook does not mark a worktree loop complete while the project's check reports unsaved work.
# A stub check stands in for the project's: its exit code comes from STUB_RC.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="$SCRIPT_DIR/hooks/stop-hook-fork.sh"
ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
export RALPH_FORK_LOG_DIR="$ROOT/logs" SPAWN_REGISTRY_DIR="$ROOT/reg"
unset RALPH_LOOP_ACTIVE
PASS=0; FAIL=0
check() { if [[ "$2" == "$3" ]]; then PASS=$((PASS+1)); echo "ok   $1"; else FAIL=$((FAIL+1)); echo "FAIL $1: expected '$2', got '$3'"; fi }

# new_loop <name> <extra state JSON> <checklist: done|missing>
new_loop() {
  MAIN="$ROOT/$1"; WT="$MAIN/.worktrees/w"; LOOP="$WT/.claude/ralph-fork/my-loop"
  mkdir -p "$LOOP" "$MAIN/.claude/scripts" "$MAIN/.git" "$WT/plan"
  printf '#!/usr/bin/env python3\nimport os, sys\n# "--unsaved"\nprint("1 unsaved file(s): notes.md")\nsys.exit(int(os.environ.get("STUB_RC", "0")))\n' \
    > "$MAIN/.claude/scripts/worktree-gc.py"
  [[ "$3" == done ]] && echo '- [x] item' > "$WT/plan/checklist.md"
  jq -n --arg wt "$WT" --argjson extra "$2" '{loop_id:"my-loop",active:true,total_budget:5,total_iterations:0,session_number:1,
    session_token:"abc123",completion_promise:"DONE",spawned_sessions:[],no_cleanup:true,preserve_final_session:true,
    worktree_path:$wt,checklist_file:"plan/checklist.md"} + $extra' > "$LOOP/state.json"
  printf -- '---\niteration: 1\nsession_number: 1\ncompletion_promise: "DONE"\n---\nprompt\n' > "$LOOP/local.md"
  { echo '{"type":"user","message":{"role":"user","content":"RALPH LOOP CONTEXT (Loop: my-loop, Session 1, Token: abc123)"}}'
    echo '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"<confirmed>YES</confirmed>"}]}}'
  } > "$ROOT/t.jsonl"
}
run_hook() { # <stop_hook_active> <stub exit code>
  OUT=$(cd "$WT" && printf '{"transcript_path":"%s","cwd":"%s","stop_hook_active":%s}' "$ROOT/t.jsonl" "$WT" "$1" \
        | CLAUDE_PROJECT_DIR="$WT" STUB_RC="$2" "$HOOK" 2>/dev/null)
  DECISION=$(printf '%s' "$OUT" | jq -rs 'map(.decision // empty) | first // "none"' 2>/dev/null || echo none)
}
state() { jq -r "$1" "$LOOP/state.json" 2>/dev/null || echo gone; }

new_loop clean '{"awaiting_confirmation":true}' done; run_hook true 0
check "clean folder completes" completed_no_on_completion "$(state .termination_reason)"

new_loop dirty '{"awaiting_confirmation":true}' done; run_hook true 3
check "unsaved work is refused" block "$DECISION"
check "the refusal names the files" yes "$(grep -q 'notes.md' <<<"$OUT" && echo yes || echo no)"
check "the loop stays active" true "$(state .active)"
check "the refusal is counted" 1 "$(state .unsaved_refusals)"

new_loop worn '{"awaiting_confirmation":true,"unsaved_refusals":3}' done; run_hook true 3
check "after three refusals it completes" completed_no_on_completion "$(state .termination_reason)"
check "what was left is recorded" yes "$([[ $(state .unsaved_left) == *notes.md* ]] && echo yes || echo no)"

new_loop broken '{"awaiting_confirmation":true}' done; run_hook true 1
check "a failing check does not hold the loop" completed_no_on_completion "$(state .termination_reason)"
check "the failed check is recorded" yes "$([[ $(state .unsaved_check_failed) == *notes.md* ]] && echo yes || echo no)"

new_loop after '{"executing_on_completion":true}' done; run_hook true 3
check "after on-completion: refused" block "$DECISION"
check "after on-completion: state kept" true "$(state .executing_on_completion)"
run_hook true 0
check "after on-completion: completes once saved" on_completion_executed "$(state .termination_reason)"

new_loop moved '{"awaiting_checklist_update":true}' missing; run_hook true 3
check "checklist moved: refused" block "$DECISION"

new_loop blocked '{"executing_on_completion":true}' done; echo "owner decision" > "$WT/BLOCKER.md"; run_hook true 3
check "a real blocker ends it" on_completion_executed "$(state .termination_reason)"

new_loop older '{"awaiting_confirmation":true}' done; echo 'print()' > "$MAIN/.claude/scripts/worktree-gc.py"; run_hook true 3
check "a project without the check completes as before" completed_no_on_completion "$(state .termination_reason)"

# the harness records its own system prompt in the transcript, and that text names task notifications
new_loop snapshot '{}' done
{ echo '{"type":"user","message":{"role":"user","content":"RALPH LOOP CONTEXT (Loop: my-loop, Session 1, Token: abc123)"}}'
  echo '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"<promise>DONE</promise>"}]}}'
  echo '{"type":"attachment","attachment":{"type":"prompt_snapshot","systemPrompt":["a task-notification arrives when it completes"]}}'
} > "$ROOT/t.jsonl"
run_hook false 0
check "a prompt snapshot is not a pending notification" true "$(state .awaiting_confirmation)"

echo "passed=$PASS failed=$FAIL"
[[ $FAIL -eq 0 ]]
