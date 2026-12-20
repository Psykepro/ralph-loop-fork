#!/bin/bash

# A relative worktree path resolves against the PRIMARY root when the cwd is a linked worktree,
# so a launch from inside a worktree creates a sibling, never a nested worktree.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SETUP_WT="$SCRIPT_DIR/scripts/setup-worktree.sh"
LIB="$SCRIPT_DIR/scripts/lib-session-launch.sh"

TESTS_PASSED=0
TESTS_FAILED=0
pass() { echo "PASS: $1"; TESTS_PASSED=$((TESTS_PASSED + 1)); }
fail() { echo "FAIL: $1"; echo "  $2"; TESTS_FAILED=$((TESTS_FAILED + 1)); }

REPO_DIR=$(cd "$(mktemp -d -t wt-anchor-XXXX)" && pwd -P)
cleanup() {
  git -C "$REPO_DIR" worktree list 2>/dev/null | awk '/^[^ ]/{print $1}' | while read -r wt; do
    [[ "$wt" == "$REPO_DIR" ]] && continue
    git -C "$REPO_DIR" worktree remove --force "$wt" 2>/dev/null
  done
  rm -rf "$REPO_DIR"
}
trap cleanup EXIT

cd "$REPO_DIR"
git init -q -b main
git config user.email t@t.local
git config user.name t
mkdir -p _project/progress/in-progress
echo "- [ ] Task" > _project/progress/in-progress/checklist.md
git add -f . && git commit -qm fixture
HEAD_SHA=$(git rev-parse HEAD)
git worktree add -q .worktrees/parent -b feat/parent "$HEAD_SHA"

echo "Test 1: anchor helper prints the primary root from a linked worktree"
# shellcheck disable=SC1090
source "$LIB"
GOT=$(cd "$REPO_DIR/.worktrees/parent" && worktree_anchor_path ".worktrees/x" 2>/dev/null)
[[ "$GOT" == "$REPO_DIR/.worktrees/x" ]] && pass "relative path anchored at primary" || fail "relative path anchored at primary" "got '$GOT'"

echo "Test 2: helper leaves a relative path alone in the primary"
GOT=$(cd "$REPO_DIR" && worktree_anchor_path ".worktrees/x" 2>/dev/null)
[[ "$GOT" == ".worktrees/x" ]] && pass "primary keeps the relative path" || fail "primary keeps the relative path" "got '$GOT'"

echo "Test 3: helper leaves an absolute path alone in a linked worktree"
GOT=$(cd "$REPO_DIR/.worktrees/parent" && worktree_anchor_path "/tmp/abs-x" 2>/dev/null)
[[ "$GOT" == "/tmp/abs-x" ]] && pass "absolute path untouched" || fail "absolute path untouched" "got '$GOT'"

echo "Test 4: helper says so on stderr, stdout stays the path only"
ERR=$(cd "$REPO_DIR/.worktrees/parent" && worktree_anchor_path ".worktrees/x" 2>&1 >/dev/null)
[[ "$ERR" == *"primary"* ]] && pass "one notice on stderr" || fail "one notice on stderr" "got '$ERR'"

echo "Test 5: setup-worktree.sh from a linked worktree makes a sibling, not a nested one"
ABS=$(cd "$REPO_DIR/.worktrees/parent" && bash "$SETUP_WT" "loop5" ".worktrees/loop5" "ralph/loop5" "$HEAD_SHA" "_project/progress/in-progress" 2>/dev/null)
[[ "$ABS" == "$REPO_DIR/.worktrees/loop5" ]] && pass "sibling path printed" || fail "sibling path printed" "got '$ABS'"
[[ ! -e "$REPO_DIR/.worktrees/parent/.worktrees" ]] && pass "no nested .worktrees dir" || fail "nested .worktrees dir created" ""

echo "Test 6: setup-worktree.sh from the primary keeps working"
ABS=$(cd "$REPO_DIR" && bash "$SETUP_WT" "loop6" ".worktrees/loop6" "ralph/loop6" "$HEAD_SHA" "_project/progress/in-progress" 2>/dev/null)
[[ "$ABS" == "$REPO_DIR/.worktrees/loop6" ]] && pass "primary launch unchanged" || fail "primary launch unchanged" "got '$ABS'"

echo ""
echo "Passed: $TESTS_PASSED  Failed: $TESTS_FAILED"
[[ $TESTS_FAILED -eq 0 ]]
