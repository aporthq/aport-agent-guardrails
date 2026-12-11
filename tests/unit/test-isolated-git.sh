#!/bin/bash
# Exercise fixture initialization and suite dispatch under real hook Git state.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/scripts/lib/isolated-git.sh"
TEST_DIR="$(mktemp -d)"
caller="$TEST_DIR/caller"

fail() {
    echo "FAIL: FIXTURE_GIT_ENV_ISOLATED: $*" >&2
    cat "$TEST_DIR/child.out" "$TEST_DIR/child.err" >&2 2> /dev/null || true
    exit 1
}

aport_isolated_git init -q -b main "$caller"
aport_isolated_git -C "$caller" config user.name "Caller identity"
aport_isolated_git -C "$caller" config user.email "caller@example.com"
printf 'caller contents\n' > "$caller/README.md"
aport_isolated_git -C "$caller" add README.md
aport_isolated_git -C "$caller" -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -qm caller
aport_isolated_git -C "$caller" remote add origin https://example.com/caller.git
cp "$caller/.git/config" "$TEST_DIR/config.before"
cp "$caller/.git/index" "$TEST_DIR/index.before"
cp "$caller/README.md" "$TEST_DIR/readme.before"
caller_head="$(aport_isolated_git -C "$caller" rev-parse HEAD)"
caller_branch="$(aport_isolated_git -C "$caller" symbolic-ref HEAD)"
caller_refs="$(aport_isolated_git -C "$caller" show-ref)"

status=0
GIT_DIR="$caller/.git" \
    GIT_COMMON_DIR="$caller/.git" \
    GIT_WORK_TREE="$caller" \
    GIT_INDEX_FILE="$caller/.git/index" \
    APORT_TEST_DIR="$TEST_DIR/child" \
    bash "$REPO_ROOT/tests/unit/test-codex-provider-cache.sh" \
    > "$TEST_DIR/child.out" 2> "$TEST_DIR/child.err" || status=$?

# Check the protected caller before the child status: the former bug changed
# its identity/configuration even when a later pathspec error stopped the child.
cmp -s "$TEST_DIR/config.before" "$caller/.git/config" || fail "fixture setup changed caller configuration"
cmp -s "$TEST_DIR/index.before" "$caller/.git/index" || fail "fixture setup changed caller index"
cmp -s "$TEST_DIR/readme.before" "$caller/README.md" || fail "fixture setup changed caller files"
[ "$(aport_isolated_git -C "$caller" rev-parse HEAD)" = "$caller_head" ] || fail "fixture setup changed caller HEAD"
[ "$(aport_isolated_git -C "$caller" symbolic-ref HEAD)" = "$caller_branch" ] || fail "fixture setup changed caller branch"
[ "$(aport_isolated_git -C "$caller" show-ref)" = "$caller_refs" ] || fail "fixture setup changed caller refs"
[ "$(aport_isolated_git -C "$caller" rev-parse --is-shallow-repository)" = false ] || fail "fixture setup changed history depth"
[ -z "$(aport_isolated_git -C "$caller" status --porcelain)" ] || fail "fixture setup changed caller worktree"
[ "$status" -eq 0 ] || fail "cache test failed under inherited Git settings (exit $status)"

echo "PASS: complete provider-cache test preserves caller state with hook Git variables present at startup"

# Run the actual suite dispatcher with minimal probes instead of nesting the
# full suite. Both shell fixtures and the separate Node integration path count.
runner="$TEST_DIR/runner"
probe_dir="$TEST_DIR/probes"
mkdir -p "$runner/tests/unit" "$runner/tests/frameworks/openclaw" "$runner/scripts/lib" "$probe_dir"
cp "$REPO_ROOT/tests/run.sh" "$runner/tests/run.sh"
cp "$REPO_ROOT/scripts/lib/isolated-git.sh" "$runner/scripts/lib/isolated-git.sh"
cat > "$runner/tests/unit/test-git-env.sh" << 'EOF'
#!/bin/bash
set -euo pipefail
for variable in ${!GIT_@}; do
    echo "FAIL: TEST_RUNNER_GIT_ENV_ISOLATED: shell inherited $variable" >&2
    exit 1
done
printf 'shell\n' > "$APORT_GIT_ENV_PROBE_DIR/shell"
EOF
cat > "$runner/tests/frameworks/openclaw/setup.test.mjs" << 'EOF'
import assert from 'node:assert/strict';
import {writeFileSync} from 'node:fs';
import {join} from 'node:path';
assert.deepEqual(Object.keys(process.env).filter(key => key.startsWith('GIT_')), [],
  'TEST_RUNNER_GIT_ENV_ISOLATED: Node integration inherited Git state');
writeFileSync(join(process.env.APORT_GIT_ENV_PROBE_DIR, 'node'), 'node\n');
EOF
GIT_DIR="$caller/.git" \
    GIT_COMMON_DIR="$caller/.git" \
    GIT_WORK_TREE="$caller" \
    GIT_INDEX_FILE="$caller/.git/index" \
    APORT_GIT_ENV_PROBE_DIR="$probe_dir" \
    APORT_TEST_RUN_ROOT="$TEST_DIR/runner-home" \
    bash "$runner/tests/run.sh" > "$TEST_DIR/runner.out" 2>&1 || {
    cat "$TEST_DIR/runner.out" >&2
    fail "TEST_RUNNER_GIT_ENV_ISOLATED: suite dispatch retained caller Git variables"
}
grep -qx shell "$probe_dir/shell" || fail "TEST_RUNNER_GIT_ENV_ISOLATED: shell probe did not execute"
grep -qx node "$probe_dir/node" || fail "TEST_RUNNER_GIT_ENV_ISOLATED: Node probe did not execute"
cmp -s "$TEST_DIR/config.before" "$caller/.git/config" || fail "suite dispatch changed caller configuration"
cmp -s "$TEST_DIR/index.before" "$caller/.git/index" || fail "suite dispatch changed caller index"
echo "PASS: shell and Node suite children do not inherit the hook caller's Git settings"
