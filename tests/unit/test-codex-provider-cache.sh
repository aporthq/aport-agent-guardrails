#!/bin/bash
# Regression tests for Codex provider source cache selection.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/scripts/lib/isolated-git.sh"
TEST_DIR="${APORT_TEST_DIR:-$(mktemp -d)}"
FAKE_BIN="$TEST_DIR/fake-bin"
LOG_FILE="$TEST_DIR/provider-cache.log"
REAL_NODE="$(command -v node)"
REAL_GIT="$(command -v git)"

fail() {
    echo "FAIL: $*" >&2
    cat "$LOG_FILE" >&2 2> /dev/null || true
    exit 1
}

mkdir -p "$FAKE_BIN"

cat > "$FAKE_BIN/git" << 'EOF'
#!/bin/bash
set -euo pipefail

if [ -n "${APORT_FAKE_REAL_GIT:-}" ]; then
    exec "$APORT_FAKE_REAL_GIT" "$@"
fi

log() {
    printf '%s\n' "$*" >> "$APORT_FAKE_GIT_LOG"
}

write_source_tree() {
    local dest="$1"
    local repo="$2"
    mkdir -p "$dest/.git" "$dest/codex-rs/core/src/tools"
    printf '%s' "$repo" > "$dest/.git/origin-url"
    printf '// fake Codex provider source\n' > "$dest/codex-rs/core/src/tools/spec_plan.rs"
}

if [ "${1:-}" = "clone" ]; then
    args=("$@")
    last_index=$((${#args[@]} - 1))
    repo_index=$((${#args[@]} - 2))
    repo="${args[$repo_index]}"
    dest="${args[$last_index]}"
    log "clone $repo $dest"
    write_source_tree "$dest" "$repo"
    exit 0
fi

if [ "${1:-}" = "-C" ]; then
    source_dir="$2"
    shift 2
    case "$1 ${2:-} ${3:-}" in
        "remote get-url origin")
            if [ -f "$source_dir/.git/origin-url" ]; then
                cat "$source_dir/.git/origin-url"
                exit 0
            fi
            exit 1
            ;;
        "remote set-url origin")
            log "set-url $source_dir $4"
            mkdir -p "$source_dir/.git"
            printf '%s' "$4" > "$source_dir/.git/origin-url"
            exit 0
            ;;
        "remote add origin")
            log "add-origin $source_dir $4"
            mkdir -p "$source_dir/.git"
            printf '%s' "$4" > "$source_dir/.git/origin-url"
            exit 0
            ;;
        "fetch --depth 1")
            log "fetch $source_dir $5"
            exit 0
            ;;
        "checkout --quiet FETCH_HEAD")
            log "checkout $source_dir"
            exit 0
            ;;
    esac
fi

echo "unexpected fake git invocation: $*" >&2
exit 1
EOF

cat > "$FAKE_BIN/node" << EOF
#!/bin/bash
set -euo pipefail

case "\${1:-}" in
    "$REPO_ROOT/scripts/extract-codex-provider-tools.mjs")
        printf 'Bash\n'
        exit 0
        ;;
esac

exec "$REAL_NODE" "\$@"
EOF

chmod +x "$FAKE_BIN/git" "$FAKE_BIN/node"

run_surface_check() {
    PATH="$FAKE_BIN:$PATH" \
        APORT_FAKE_GIT_LOG="$LOG_FILE" \
        APORT_CODEX_PROVIDER_CACHE_ROOT="$TEST_DIR/cache" \
        APORT_CODEX_PROVIDER_TOOL_TIMEOUT=5 \
        APORT_CODEX_PROVIDER_REPO="$1" \
        APORT_CODEX_PROVIDER_REF=main \
        bash "$REPO_ROOT/scripts/check-codex-provider-tool-surface.sh" > "$TEST_DIR/surface.out" 2> "$TEST_DIR/surface.err"
}

run_surface_check "https://example.com/codex-one.git"
run_surface_check "https://example.com/codex-two.git"

clone_count="$(grep -c '^clone ' "$LOG_FILE" || true)"
if [ "$clone_count" -ne 2 ]; then
    fail "repo-aware default cache should clone once per provider repo; saw $clone_count clone(s)"
fi

first_dest="$(grep '^clone https://example.com/codex-one.git ' "$LOG_FILE" | awk '{print $3}')"
second_dest="$(grep '^clone https://example.com/codex-two.git ' "$LOG_FILE" | awk '{print $3}')"
if [ -z "$first_dest" ] || [ -z "$second_dest" ] || [ "$first_dest" = "$second_dest" ]; then
    fail "provider cache path should include repository identity"
fi

explicit_cache="$TEST_DIR/explicit-cache"
mkdir -p "$explicit_cache/.git" "$explicit_cache/codex-rs/core/src/tools"
printf 'https://example.com/old.git' > "$explicit_cache/.git/origin-url"
printf '// fake Codex provider source\n' > "$explicit_cache/codex-rs/core/src/tools/spec_plan.rs"

PATH="$FAKE_BIN:$PATH" \
    APORT_FAKE_GIT_LOG="$LOG_FILE" \
    APORT_CODEX_PROVIDER_CACHE_DIR="$explicit_cache" \
    APORT_CODEX_PROVIDER_TOOL_TIMEOUT=5 \
    APORT_CODEX_PROVIDER_REPO="https://example.com/new.git" \
    APORT_CODEX_PROVIDER_REF=main \
    bash "$REPO_ROOT/scripts/check-codex-provider-tool-surface.sh" > "$TEST_DIR/explicit.out" 2> "$TEST_DIR/explicit.err"

grep -q "^set-url $explicit_cache https://example.com/new.git$" "$LOG_FILE" \
    || fail "explicit provider cache did not update a stale origin remote"

init_fixture_repo() {
    local directory="$1"
    aport_isolated_git init -q -b main "$directory"
    aport_isolated_git -C "$directory" config user.name "Provider cache test"
    aport_isolated_git -C "$directory" config user.email "fixture@example.com"
    printf 'fixture %s\n' "${directory##*/}" > "$directory/README.md"
}

caller="$TEST_DIR/caller"
provider="$TEST_DIR/provider"
real_cache="$TEST_DIR/real-cache"
init_fixture_repo "$caller"
aport_isolated_git -C "$caller" add README.md
aport_isolated_git -C "$caller" -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -qm fixture
aport_isolated_git -C "$caller" remote add origin https://example.com/caller.git
init_fixture_repo "$provider"
mkdir -p "$provider/codex-rs/core/src/tools"
printf '// provider fixture\n' > "$provider/codex-rs/core/src/tools/spec_plan.rs"
aport_isolated_git -C "$provider" add .
aport_isolated_git -C "$provider" -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -qm fixture

run_real_cache_check() {
    PATH="$FAKE_BIN:$PATH" \
        APORT_FAKE_REAL_GIT="$REAL_GIT" \
        APORT_CODEX_PROVIDER_CACHE_DIR="$real_cache" \
        APORT_CODEX_PROVIDER_REPO="$provider" \
        APORT_CODEX_PROVIDER_REF=main \
        APORT_CODEX_PROVIDER_TOOL_TIMEOUT=5 \
        bash "$REPO_ROOT/scripts/check-codex-provider-tool-surface.sh" > "$TEST_DIR/real.out" 2> "$TEST_DIR/real.err"
}

run_real_cache_check
caller_head="$(aport_isolated_git -C "$caller" rev-parse HEAD)"
caller_config="$(cat "$caller/.git/config")"
caller_index="$(cksum "$caller/.git/index")"
caller_tree="$(cat "$caller/README.md")"
# These repository-local variables are inherited by real Git hooks. -C alone
# does not override them, so the warm-cache path must clear them for every Git call.
GIT_DIR="$caller/.git" \
    GIT_COMMON_DIR="$caller/.git" \
    GIT_WORK_TREE="$caller" \
    GIT_INDEX_FILE="$caller/.git/index" \
    run_real_cache_check || fail "HOOK_GIT_ENV_ISOLATED: provider refresh failed with hook Git variables"
[ "$(cat "$caller/.git/config")" = "$caller_config" ] \
    || fail "HOOK_GIT_ENV_ISOLATED: provider refresh changed the caller's remote/config"
[ "$(aport_isolated_git -C "$caller" rev-parse HEAD)" = "$caller_head" ] \
    || fail "HOOK_GIT_ENV_ISOLATED: provider refresh changed the caller's HEAD"
[ "$(cksum "$caller/.git/index")" = "$caller_index" ] \
    || fail "HOOK_GIT_ENV_ISOLATED: provider refresh changed the caller's index"
[ "$(cat "$caller/README.md")" = "$caller_tree" ] \
    || fail "HOOK_GIT_ENV_ISOLATED: provider refresh changed the caller's worktree"
[ "$(aport_isolated_git -C "$caller" rev-parse --is-shallow-repository)" = false ] \
    || fail "HOOK_GIT_ENV_ISOLATED: provider refresh made the caller shallow"
[ "$(aport_isolated_git -C "$real_cache" rev-parse HEAD)" = "$(aport_isolated_git -C "$provider" rev-parse HEAD)" ] \
    || fail "HOOK_GIT_ENV_ISOLATED: provider cache was not refreshed"

echo "PASS: Codex provider cache is keyed by repo and corrects stale remotes"
echo "PASS: real Git hook environment cannot change the caller repository during provider refresh"
