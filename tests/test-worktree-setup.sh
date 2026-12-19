#!/bin/bash

# End-to-end test for setup-worktree.sh (Phase 1 of --worktree mode)
# and the worktree-cancel hint in cancel-ralph-loop-fork.sh.
#
# This test does NOT launch claude or herdr — it exercises the file-system
# and state-manipulation parts of the worktree flow, which is what
# previously had only manual coverage.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SETUP_WT="$SCRIPT_DIR/scripts/setup-worktree.sh"
CANCEL="$SCRIPT_DIR/scripts/cancel-ralph-loop-fork.sh"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0

pass() { echo -e "${GREEN}✓ PASS${NC}: $1"; TESTS_PASSED=$((TESTS_PASSED + 1)); }
fail() { echo -e "${RED}✗ FAIL${NC}: $1"; echo "  $2"; TESTS_FAILED=$((TESTS_FAILED + 1)); }

REPO_DIR=$(mktemp -d -t wt-setup-test-XXXX)
cleanup() {
  if [[ -n "${REPO_DIR:-}" ]] && [[ -d "$REPO_DIR" ]]; then
    git -C "$REPO_DIR" worktree list 2>/dev/null | awk '/^[^ ]/{print $1}' | while read -r wt; do
      [[ "$wt" == "$REPO_DIR" ]] && continue
      git -C "$REPO_DIR" worktree remove --force "$wt" 2>/dev/null
    done
    rm -rf "$REPO_DIR"
  fi
}
trap cleanup EXIT

# Build fixture repo with: CLAUDE.md, .claude/{skills,commands,settings*}, env
# files, checklist subdir, untracked extra dir for --copy-paths.
cd "$REPO_DIR"
git init -q -b main
git config user.email t@t.local
git config user.name t

echo "# Project rules" > CLAUDE.md
mkdir -p .claude/skills/foo .claude/commands .claude/hooks/pre-tool-use
echo "foo skill" > .claude/skills/foo/SKILL.md
echo "cmd" > .claude/commands/test.md
echo '{"x":1}' > .claude/settings.json
echo '{"y":2}' > .claude/settings.local.json
echo "print('hook')" > .claude/hooks/pre-tool-use/example-guard.py
# Ralph-fork dir with one OTHER loop already running, plus .archive that must NOT be copied.
mkdir -p .claude/ralph-fork/other-loop .claude/ralph-fork/.archive/archived-loop
echo '{"loop_id":"other-loop"}' > .claude/ralph-fork/other-loop/state.json
echo "archived" > .claude/ralph-fork/.archive/archived-loop/state.json
mkdir -p _project/progress/in-progress _project/rules/some-rule
cat > _project/progress/in-progress/checklist.md <<'EOF'
# Checklist
- [ ] Task 1
EOF
echo "# Some rule" > _project/rules/some-rule/some-rule.md
echo "EXAMPLE_KEY=v" > .env
echo "LOCAL=1" > .env.local
mkdir -p extras
echo "extra" > extras/note.md
git add CLAUDE.md .claude _project/progress _project/rules _project/progress/in-progress/checklist.md
git add -f _project/progress/in-progress/checklist.md 2>/dev/null
git commit -qm "fixture"

MAIN_HEAD=$(git -C "$REPO_DIR" rev-parse HEAD)

echo -e "${YELLOW}Test 1: setup-worktree.sh creates worktree with correct payload${NC}"

ABS=$(bash "$SETUP_WT" "my-loop" ".worktrees/my-loop" "ralph/my-loop" "$MAIN_HEAD" \
        "_project/progress/in-progress" extras 2>/dev/null)
RC=$?

if [[ $RC -eq 0 ]]; then
  pass "setup-worktree.sh exited 0"
else
  fail "setup-worktree.sh exited $RC" ""
fi

if [[ -n "$ABS" ]] && [[ -d "$ABS" ]]; then
  pass "Returned absolute worktree path on stdout"
else
  fail "stdout did not yield a valid worktree path" "got: $ABS"
fi

BRANCH=$(git -C "$ABS" rev-parse --abbrev-ref HEAD 2>/dev/null)
if [[ "$BRANCH" == "ralph/my-loop" ]]; then
  pass "Worktree is on the requested branch"
else
  fail "Worktree branch wrong" "got: $BRANCH"
fi

[[ -f "$ABS/CLAUDE.md" ]] && pass "CLAUDE.md copied" || fail "CLAUDE.md missing" ""
[[ -d "$ABS/.claude/skills/foo" ]] && pass ".claude/skills copied" || fail ".claude/skills missing" ""
[[ -d "$ABS/.claude/commands" ]] && pass ".claude/commands copied" || fail ".claude/commands missing" ""
[[ -f "$ABS/.claude/settings.json" ]] && pass ".claude/settings.json copied" || fail ".claude/settings.json missing" ""
[[ -f "$ABS/.claude/settings.local.json" ]] && pass ".claude/settings.local.json copied" || fail ".claude/settings.local.json missing" ""

[[ -d "$ABS/.claude/ralph-fork/other-loop" ]] && pass "other-loop state copied through" || fail "other-loop state missing" ""

# CRITICAL: ralph-fork/.archive must NOT be copied (avoids dragging nested .claude).
if [[ ! -d "$ABS/.claude/ralph-fork/.archive" ]]; then
  pass ".archive/ correctly excluded from copy"
else
  fail ".archive/ leaked into worktree" "$(ls -la "$ABS/.claude/ralph-fork/.archive")"
fi

# CRITICAL: the loop-id's own dir must NOT exist yet in the worktree (caller
# will mv the fresh state in); we should have cleared any pre-existing one.
if [[ ! -d "$ABS/.claude/ralph-fork/my-loop" ]]; then
  pass "Stale state for this loop_id pre-cleared at dest"
else
  fail "Stale state still present at dest" ""
fi

[[ -f "$ABS/_project/progress/in-progress/checklist.md" ]] && pass "Checklist dir copied" || fail "Checklist dir not copied" ""

# Regression: hooks/ was previously missing from the curated .claude/ copy,
# causing every PreToolUse/PostToolUse hook in settings.json to fail with
# "no such file" inside every worktree loop.
[[ -f "$ABS/.claude/hooks/pre-tool-use/example-guard.py" ]] && pass ".claude/hooks copied" || fail ".claude/hooks missing" ""

# Regression: _project/ (beyond just the checklist dir) was previously only
# copied via --copy-paths, so CLAUDE.md's _project/rules/ references and any
# rule-gated hook broke inside worktrees unless the caller remembered to pass
# --copy-paths "_project". It must be copied by default, unconditionally.
[[ -f "$ABS/_project/rules/some-rule/some-rule.md" ]] && pass "_project/ copied by default (not just via --copy-paths)" || fail "_project/rules missing" ""
[[ -f "$ABS/.env" ]] && pass ".env copied" || fail ".env missing" ""
[[ -f "$ABS/.env.local" ]] && pass ".env.local copied" || fail ".env.local missing" ""

# --copy-paths "extras" should land as a flat dir in the worktree, not nested.
if [[ -f "$ABS/extras/note.md" ]] && [[ ! -f "$ABS/extras/extras/note.md" ]]; then
  pass "--copy-paths entry copied without nesting"
else
  fail "--copy-paths nested or missing" "$(find "$ABS/extras" 2>/dev/null)"
fi

echo ""
echo -e "${YELLOW}Test 2: CHECKLIST_DIR=\".\" does not drag .git into worktree${NC}"

# A second worktree, this time with a root-level checklist (CHECKLIST_DIR=".").
ABS2=$(bash "$SETUP_WT" "root-loop" ".worktrees/root-loop" "ralph/root-loop" "$MAIN_HEAD" "." 2>/dev/null)
if [[ -n "$ABS2" ]] && [[ -d "$ABS2" ]]; then
  pass "setup-worktree handled CHECKLIST_DIR=\".\" without aborting"
else
  fail "setup-worktree refused or failed on root-level checklist" "stdout: $ABS2"
fi

# The worktree's own .git linkage must remain a FILE (gitlink), not the
# main repo's .git/ directory hierarchy. If "." had been copied, this would
# be a directory containing main repo contents.
if [[ -f "$ABS2/.git" ]]; then
  pass ".git linkage intact (file, not a directory) — main .git was NOT copied over"
else
  fail "Worktree .git was clobbered by root-level checklist copy" "$(ls -la "$ABS2/.git")"
fi

echo ""
echo -e "${YELLOW}Test 3: cancel script discovers state inside worktree${NC}"

# Move the fresh state dir into the my-loop worktree the way setup-ralph-loop-fork.sh would.
mkdir -p "$REPO_DIR/.claude/ralph-fork/my-loop"
cat > "$REPO_DIR/.claude/ralph-fork/my-loop/state.json" <<EOF
{
  "loop_id": "my-loop",
  "active": true,
  "total_budget": 100,
  "max_per_session": 1,
  "total_iterations": 0,
  "session_number": 1,
  "spawned_sessions": [],
  "worktree_path": "$ABS"
}
EOF
mv "$REPO_DIR/.claude/ralph-fork/my-loop" "$ABS/.claude/ralph-fork/my-loop"

# --list should now find my-loop via the git worktree walk.
LIST_OUT=$(cd "$REPO_DIR" && bash "$CANCEL" --list 2>&1)
if grep -q "my-loop" <<< "$LIST_OUT"; then
  pass "cancel --list finds worktree-resident loop"
else
  fail "cancel --list missed worktree-resident loop" "$LIST_OUT"
fi
if grep -q "worktree=" <<< "$LIST_OUT"; then
  pass "cancel --list output includes worktree= path"
else
  fail "cancel --list output missing worktree= field" "$LIST_OUT"
fi

# Cancelling my-loop should remove the moved state dir and print merge hints.
CANCEL_OUT=$(cd "$REPO_DIR" && bash "$CANCEL" my-loop 2>&1)
if grep -q "git worktree remove" <<< "$CANCEL_OUT"; then
  pass "cancel prints 'git worktree remove' hint"
else
  fail "cancel did not print worktree-remove hint" "$CANCEL_OUT"
fi
if grep -q "git branch -D ralph/my-loop" <<< "$CANCEL_OUT"; then
  pass "cancel prints 'git branch -D ralph/my-loop' hint"
else
  fail "cancel did not print branch-D hint" "$CANCEL_OUT"
fi
if [[ ! -d "$ABS/.claude/ralph-fork/my-loop" ]]; then
  pass "cancel removed the worktree-resident state dir"
else
  fail "state dir survived cancel" ""
fi
# Worktree itself must remain (cancel does NOT auto-remove it).
if [[ -d "$ABS" ]]; then
  pass "Worktree directory left in place for inspection"
else
  fail "Worktree directory was auto-removed (regression!)" ""
fi

echo ""
echo -e "${YELLOW}Test 4: --base-ref is required and honored, not the invoking cwd's ambient HEAD${NC}"

# Move main forward with a second commit, then create a separate branch that
# stays pinned at the ORIGINAL fixture commit. The invoking cwd (main) is now
# ahead of that branch — proving the new worktree branch must fork from
# BASE_REF, not whatever HEAD the cwd happens to have.
cd "$REPO_DIR"
echo "second" >> CLAUDE.md
git add CLAUDE.md
git commit -qm "second commit on main (advances ambient cwd HEAD)"
CWD_HEAD=$(git rev-parse HEAD)
git branch parent-branch "$MAIN_HEAD"

if [[ "$CWD_HEAD" == "$MAIN_HEAD" ]]; then
  fail "test setup broken: cwd HEAD did not advance past MAIN_HEAD" ""
else
  pass "test setup: cwd HEAD ($CWD_HEAD) now differs from parent-branch HEAD ($MAIN_HEAD)"
fi

# 4a: missing BASE_REF positional arg entirely -> usage error, non-zero exit.
OUT_MISSING=$(bash "$SETUP_WT" "no-base-ref-loop" ".worktrees/no-base-ref-loop" "ralph/no-base-ref-loop" \
  "_project/progress/in-progress" 2>&1)
RC_MISSING=$?
if [[ $RC_MISSING -ne 0 ]] && grep -qi "Usage:" <<< "$OUT_MISSING"; then
  pass "Missing BASE_REF arg fails loudly with usage error"
else
  fail "Missing BASE_REF arg did not fail as expected" "rc=$RC_MISSING out=$OUT_MISSING"
fi
[[ ! -e "$REPO_DIR/.worktrees/no-base-ref-loop" ]] && pass "No worktree created on missing-BASE_REF failure" \
  || fail "Worktree created despite missing BASE_REF" ""

# 4b: explicit empty-string BASE_REF -> loud error, non-zero exit, nothing created.
OUT_EMPTY=$(bash "$SETUP_WT" "empty-base-ref-loop" ".worktrees/empty-base-ref-loop" "ralph/empty-base-ref-loop" "" \
  "_project/progress/in-progress" 2>&1)
RC_EMPTY=$?
if [[ $RC_EMPTY -ne 0 ]] && grep -qi "BASE_REF is required" <<< "$OUT_EMPTY"; then
  pass "Empty BASE_REF fails loudly with clear error"
else
  fail "Empty BASE_REF did not fail as expected" "rc=$RC_EMPTY out=$OUT_EMPTY"
fi
[[ ! -e "$REPO_DIR/.worktrees/empty-base-ref-loop" ]] && pass "No worktree created on empty-BASE_REF failure" \
  || fail "Worktree created despite empty BASE_REF" ""

# 4c: unresolvable BASE_REF -> loud error, non-zero exit.
OUT_BAD=$(bash "$SETUP_WT" "bad-base-ref-loop" ".worktrees/bad-base-ref-loop" "ralph/bad-base-ref-loop" "does-not-exist-ref" \
  "_project/progress/in-progress" 2>&1)
RC_BAD=$?
if [[ $RC_BAD -ne 0 ]] && grep -qi "does not resolve to a commit" <<< "$OUT_BAD"; then
  pass "Unresolvable BASE_REF fails loudly with clear error"
else
  fail "Unresolvable BASE_REF did not fail as expected" "rc=$RC_BAD out=$OUT_BAD"
fi

# 4d: valid --base-ref succeeds, and the resulting branch's parent commit is
# BASE_REF's HEAD (parent-branch / MAIN_HEAD), NOT the invoking cwd's HEAD
# (main's CWD_HEAD, which is one commit ahead).
ABS4=$(bash "$SETUP_WT" "base-ref-loop" ".worktrees/base-ref-loop" "ralph/base-ref-loop" "parent-branch" \
  "_project/progress/in-progress" 2>/dev/null)
RC4=$?
if [[ $RC4 -eq 0 ]] && [[ -n "$ABS4" ]] && [[ -d "$ABS4" ]]; then
  pass "--base-ref succeeds and creates the worktree"
else
  fail "--base-ref run failed" "rc=$RC4 out=$ABS4"
fi

NEW_BRANCH_HEAD=$(git -C "$ABS4" rev-parse HEAD 2>/dev/null || echo "")
if [[ "$NEW_BRANCH_HEAD" == "$MAIN_HEAD" ]]; then
  pass "New branch forks from BASE_REF's HEAD ($MAIN_HEAD), not the invoking cwd's HEAD"
else
  fail "New branch did NOT fork from BASE_REF's HEAD" "expected=$MAIN_HEAD got=$NEW_BRANCH_HEAD (cwd HEAD was $CWD_HEAD)"
fi
if [[ "$NEW_BRANCH_HEAD" != "$CWD_HEAD" ]]; then
  pass "New branch parent is NOT the invoking cwd's ambient HEAD"
else
  fail "New branch incorrectly forked from the invoking cwd's ambient HEAD (the bug this flag fixes)" ""
fi

echo -e "${YELLOW}Test 5: an uncommitted dirty edit to an already-tracked file does NOT leak into a new worktree${NC}"

# Regression test for the 2026-08-31 finding: a raw `cp -R` of the working
# tree used to drag along ANOTHER session's in-flight, uncommitted edit to an
# already-tracked file (e.g. a hook script). Fixed by copying only genuinely
# untracked files; already-tracked content comes from `git worktree add`'s
# own clean checkout of BASE_REF.
REPO5=$(mktemp -d -t wt-setup-test5-XXXX)
cd "$REPO5"
git init -q -b main
git config user.email t@t.local
git config user.name t
mkdir -p .claude/hooks/pre-tool-use
echo "clean-committed-version" > .claude/hooks/pre-tool-use/some-guard.py
git add .claude
git commit -qm "fixture: tracked hook script"
MAIN_HEAD5=$(git rev-parse HEAD)

# Simulate a concurrent session's in-flight, uncommitted edit to the tracked file.
echo "DIRTY-UNCOMMITTED-WIP-EDIT-FROM-ANOTHER-SESSION" > .claude/hooks/pre-tool-use/some-guard.py

# Also add a genuinely new, untracked file — this SHOULD still travel, since
# it has no prior committed state to diverge from.
echo "new-untracked-content" > .claude/hooks/pre-tool-use/new-guard.py

ABS5=$(bash "$SETUP_WT" "loop5" ".worktrees/loop5" "ralph/loop5" "$MAIN_HEAD5" "_project/progress/in-progress" 2>/dev/null)

COPIED_CONTENT=$(cat "$ABS5/.claude/hooks/pre-tool-use/some-guard.py" 2>/dev/null)
if [[ "$COPIED_CONTENT" == "clean-committed-version" ]]; then
  pass "Dirty uncommitted edit to a tracked file did NOT leak into the worktree"
else
  fail "Dirty edit leaked into the worktree (the exact 2026-08-31 bug)" "got: $COPIED_CONTENT"
fi

if [[ -f "$ABS5/.claude/hooks/pre-tool-use/new-guard.py" ]]; then
  pass "Genuinely new untracked file still copied through"
else
  fail "New untracked file missing — overcorrected the fix" ""
fi

# Confirm the source repo's own working tree is untouched by the copy (we
# read the dirty file, never wrote back to it).
SRC_STILL_DIRTY=$(cat "$REPO5/.claude/hooks/pre-tool-use/some-guard.py")
if [[ "$SRC_STILL_DIRTY" == "DIRTY-UNCOMMITTED-WIP-EDIT-FROM-ANOTHER-SESSION" ]]; then
  pass "Source repo's own dirty edit left untouched (not silently discarded)"
else
  fail "Source repo's dirty edit was unexpectedly modified" "got: $SRC_STILL_DIRTY"
fi

git -C "$REPO5" worktree remove --force "$ABS5" 2>/dev/null
rm -rf "$REPO5"

echo -e "${YELLOW}Test 6: an untracked nested git repo inside --copy-paths / the checklist dir is skipped, not a fatal 'cp: is a directory'${NC}"

REPO6=$(mktemp -d -t wt-setup-test6-XXXX)
cd "$REPO6"
git init -q -b main
git config user.email t@t.local
git config user.name t
mkdir -p _project/progress/in-progress _project/scratch
echo "# Checklist" > _project/progress/in-progress/checklist.md
git add -f _project/progress/in-progress/checklist.md
git commit -qm "fixture"
MAIN_HEAD6=$(git rev-parse HEAD)
# ls-files --others lists a nested repo as one opaque `dir/` entry.
mkdir -p _project/scratch/inner _project/progress/in-progress/inner-checklist-repo
git -C _project/scratch/inner init -q -b main
git -C _project/progress/in-progress/inner-checklist-repo init -q -b main
echo "plain" > _project/scratch/plain.txt

ABS6=$(bash "$SETUP_WT" "loop6" ".worktrees/loop6" "ralph/loop6" "$MAIN_HEAD6" "_project/progress/in-progress" _project/scratch 2>/dev/null)
RC6=$?
if [[ $RC6 -eq 0 ]]; then
  pass "Nested repos in --copy-paths and checklist dir did not abort setup"
else
  fail "setup aborted on a nested repo entry (cp: is a directory)" "rc=$RC6"
fi
[[ -f "$ABS6/_project/scratch/plain.txt" ]] && pass "Plain sibling file still copied" || fail "Plain sibling file missing" ""

git -C "$REPO6" worktree remove --force "$ABS6" 2>/dev/null
rm -rf "$REPO6"

echo -e "${YELLOW}Test 7: the default _project/ overlay skips ignored _project/scratch/ but still copies other ignored files${NC}"

REPO7=$(mktemp -d -t wt-setup-test7-XXXX)
cd "$REPO7"
git init -q -b main
git config user.email t@t.local
git config user.name t
mkdir -p _project/progress/in-progress _project/scratch _project/aeos/runtime/bin
printf '_project/scratch/\n_project/aeos/runtime/\n' > .gitignore
echo "# Checklist" > _project/progress/in-progress/checklist.md
git add -f .gitignore _project/progress/in-progress/checklist.md
git commit -qm "fixture"
MAIN_HEAD7=$(git rev-parse HEAD)
echo "big" > _project/scratch/big.bin
echo "bin" > _project/aeos/runtime/bin/vulnscan

ABS7=$(bash "$SETUP_WT" "loop7" ".worktrees/loop7" "ralph/loop7" "$MAIN_HEAD7" "_project/progress/in-progress" 2>/dev/null)
[[ ! -e "$ABS7/_project/scratch/big.bin" ]] && pass "_project/scratch/ not copied by default overlay" || fail "_project/scratch/big.bin leaked into worktree" ""
[[ -f "$ABS7/_project/aeos/runtime/bin/vulnscan" ]] && pass "ignored _project/aeos/runtime/ still copied" || fail "_project/aeos/runtime/bin/vulnscan missing" ""

git -C "$REPO7" worktree remove --force "$ABS7" 2>/dev/null
rm -rf "$REPO7"

echo -e "${YELLOW}Test 8: a sparse checkout made by a post-checkout hook stays sparse: overlays skip left-out paths, named paths come back${NC}"
REPO8=$(mktemp -d -t wt-setup-test8-XXXX)
cd "$REPO8"
git init -q -b main
git config user.email t@t.local
git config user.name t
mkdir -p _project/progress/in-progress _project/sub-agents/cat/old _project/sub-agents/cat/kept
echo "# Checklist" > _project/progress/in-progress/checklist.md
echo "old" > _project/sub-agents/cat/old/output.md
echo "kept" > _project/sub-agents/cat/kept/output.md
git add -A && git commit -qm "fixture"
MAIN_HEAD8=$(git rev-parse HEAD)
mkdir -p _project/sub-agents/cat/wip && echo "draft" > _project/sub-agents/cat/wip/output.md
echo "note" > _project/sub-agents/cat/old/untracked.md
cat > .git/hooks/post-checkout <<'HOOK'
#!/bin/sh
[ "$1" = "0000000000000000000000000000000000000000" ] || exit 0
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
git sparse-checkout set --no-cone '/*' '!/_project/sub-agents/cat/old/' '!/_project/sub-agents/cat/kept/' '!/_project/sub-agents/cat/wip/'
HOOK
chmod +x .git/hooks/post-checkout
ABS8=$(bash "$SETUP_WT" "loop8" ".worktrees/loop8" "ralph/loop8" "$MAIN_HEAD8" "_project/progress/in-progress" _project/sub-agents/cat/kept 2>/dev/null)
[[ ! -e "$ABS8/_project/sub-agents/cat/old/output.md" ]] && pass "left-out tracked unit stays off disk" || fail "left-out unit was materialized" ""
[[ ! -e "$ABS8/_project/sub-agents/cat/wip/output.md" ]] && pass "untracked file under a left-out unit not copied" || fail "_project overlay copied a left-out untracked file" ""
[[ ! -e "$ABS8/_project/sub-agents/cat/old/untracked.md" ]] && pass "untracked file inside a left-out tracked unit not copied" || fail "overlay copied into a left-out unit" ""
[[ -f "$ABS8/_project/sub-agents/cat/kept/output.md" ]] && pass "a --copy-paths entry is brought back into the checkout" || fail "--copy-paths entry stayed left out" ""
[[ -f "$ABS8/_project/progress/in-progress/checklist.md" ]] && pass "checklist present" || fail "checklist missing" ""
[[ -z "$(git -C "$ABS8" status --porcelain)" ]] && pass "sparse worktree is clean" || fail "sparse worktree not clean" "$(git -C "$ABS8" status --porcelain)"
git -C "$REPO8" worktree remove --force "$ABS8" 2>/dev/null
rm -rf "$REPO8"

echo ""
echo "========================================"
echo "Test Results"
echo "========================================"
echo -e "${GREEN}Passed: $TESTS_PASSED${NC}"
echo -e "${RED}Failed: $TESTS_FAILED${NC}"

if [[ $TESTS_FAILED -gt 0 ]]; then
  exit 1
fi
echo -e "${GREEN}All tests passed!${NC}"
exit 0
