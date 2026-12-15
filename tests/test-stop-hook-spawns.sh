#!/bin/bash
# Process starts of the Stop hook on a session that is not in a loop, and the
# spawn-registry sweep trigger it must keep. PATH shims log every python3/jq/grep
# start, then run the real binary.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="$SCRIPT_DIR/hooks/stop-hook-fork.sh"
ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT

SHIM="$ROOT/shim"; mkdir -p "$SHIM"
SPAWN_LOG="$ROOT/spawns.log"
for tool in python3 jq grep; do
  real=$(command -v "$tool") || { echo "FAIL: $tool not found"; exit 1; }
  printf '#!/bin/sh\necho %s >> "%s"\nexec "%s" "$@"\n' "$tool" "$SPAWN_LOG" "$real" > "$SHIM/$tool"
  chmod +x "$SHIM/$tool"
done

export RALPH_FORK_LOG_DIR="$ROOT/logs"
unset RALPH_LOOP_ACTIVE SPAWN_REGISTRY_DISABLE
PASS=0; FAIL=0
check() { # name expected actual
  if [[ "$2" == "$3" ]]; then PASS=$((PASS+1)); echo "ok   $1"; else FAIL=$((FAIL+1)); echo "FAIL $1: expected '$2', got '$3'"; fi
}
spawned() { { grep -c "^$1\$" "$SPAWN_LOG" 2>/dev/null || true; } | head -1; }

# run_hook <project> [extra env assignments...]; stdout in $OUT, exit in $RC
run_hook() {
  local proj="$1"; shift
  : > "$SPAWN_LOG"
  printf '{"transcript_path":"%s","cwd":"%s","stop_hook_active":false}' "$ROOT/t.jsonl" "$proj" > "$ROOT/in.json"
  OUT=$(cd "$proj" && env PATH="$SHIM:$PATH" CLAUDE_PROJECT_DIR="$proj" "$@" "$HOOK" < "$ROOT/in.json" 2>/dev/null)
  RC=$?
}
new_project() { # name -> path of a fresh git repo
  local p="$ROOT/$1"; mkdir -p "$p/.git"; echo "$p"
}
echo '{"role":"assistant","content":"hello"}' > "$ROOT/t.jsonl"

# 1. no ralph-fork anywhere: no python3, jq or grep start, exit 0, no output
P=$(new_project plain)
run_hook "$P"
check "no-loop project: exit 0" 0 "$RC"
check "no-loop project: no stdout" "" "$OUT"
check "no-loop project: python3 starts" 0 "$(spawned python3)"
check "no-loop project: jq starts" 0 "$(spawned jq)"
check "no-loop project: grep starts" 0 "$(spawned grep)"

# 2. ralph-fork dir but no loop folder and no stamp: sweep runs, nothing else
P=$(new_project rf); mkdir -p "$P/.claude/ralph-fork"
REG="$ROOT/reg-a"; mkdir -p "$REG"
run_hook "$P" SPAWN_REGISTRY_DIR="$REG"
check "ralph-fork project, no stamp: sweep python3 starts" 1 "$(spawned python3)"
check "ralph-fork project, no stamp: jq starts" 0 "$(spawned jq)"
check "ralph-fork project, no stamp: stamp written" yes "$([[ -f $REG/.last-sweep ]] && echo yes || echo no)"

# 3. fresh stamp suppresses the sweep process
run_hook "$P" SPAWN_REGISTRY_DIR="$REG"
check "fresh stamp: python3 starts" 0 "$(spawned python3)"

# 4. stale stamp (>24h) runs the sweep again and renews it
touch -t 202001010000 "$REG/.last-sweep"
run_hook "$P" SPAWN_REGISTRY_DIR="$REG"
check "stale stamp: python3 starts" 1 "$(spawned python3)"
check "stale stamp: stamp renewed" yes "$([[ -n $(find "$REG/.last-sweep" -mmin -5) ]] && echo yes || echo no)"

# 5. default registry location (no SPAWN_REGISTRY_DIR): fresh stamp suppresses, stale runs
mkdir -p "$P/_project"
DEF="$P/_project/aeos/runtime/spawn-registry"; mkdir -p "$DEF"; touch "$DEF/.last-sweep"
run_hook "$P"
check "default location fresh stamp: python3 starts" 0 "$(spawned python3)"
touch -t 202001010000 "$DEF/.last-sweep"
run_hook "$P"
check "default location stale stamp: python3 starts" 1 "$(spawned python3)"

# 6. the bash-side default stamp path equals the registry module's own answer
PY_DIR=$(CLAUDE_PROJECT_DIR="$P" python3 -c "import sys;sys.path.insert(0,'$SCRIPT_DIR/scripts');import spawn_registry as s;print(s.resolve_registry_dir(root='$P').path)")
check "default registry dir matches spawn_registry" "$(cd "$P" && pwd -P)/_project/aeos/runtime/spawn-registry" "$PY_DIR"

# 7. a settings override of the registry dir disables the bash fast path (python decides)
printf '{"rule_config":{"spawn-lineage":{"folder_name":"other-reg"}}}' > "$P/_project/project-settings.json"
touch "$DEF/.last-sweep"
run_hook "$P"
check "settings override: python3 decides" 1 "$(spawned python3)"
rm -f "$P/_project/project-settings.json"

# 8. a session inside a loop still takes the loop path (state read, jq used)
LP=$(new_project looping); mkdir -p "$LP/.claude/ralph-fork/my-loop"
cat > "$LP/.claude/ralph-fork/my-loop/state.json" <<'EOF'
{"loop_id":"my-loop","active":true,"total_budget":5,"total_iterations":0,"session_number":1,"session_token":"abc123","completion_promise":"DONE","spawned_sessions":[]}
EOF
echo prompt > "$LP/.claude/ralph-fork/my-loop/local.md"
echo '{"role":"user","content":"RALPH LOOP CONTEXT (Loop: my-loop, Session 1, Token: abc123)"}' > "$ROOT/t.jsonl"
run_hook "$LP" SPAWN_REGISTRY_DIR="$ROOT/reg-b"
check "loop session: transcript scanned (grep starts > 0)" yes "$([[ $(spawned grep) -gt 0 ]] && echo yes || echo no)"
check "loop session: jq starts > 0" yes "$([[ $(spawned jq) -gt 0 ]] && echo yes || echo no)"

echo "passed=$PASS failed=$FAIL"
[[ $FAIL -eq 0 ]]
