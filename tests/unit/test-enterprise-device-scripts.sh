#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
enterprise_dir="$repo_root/enterprise-scripts"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/aport-enterprise.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT
tmp_dir="$(cd "$tmp_dir" && pwd -P)"
dist="$tmp_dir/dist"
core="$enterprise_dir/aport-device-core.mjs"
node --check "$core"
APORT_BUNDLE_DIST_DIR="$dist" bash "$repo_root/scripts/bundle-enterprise-scripts.sh"

expect_failure() {
    local assertion="$1"
    local expected="$2"
    shift 2
    local output
    if output="$("$@" 2>&1)" || [[ "$output" != *"$expected"* ]]; then
        printf 'FAIL [%s] %s\n' "$assertion" "$output" >&2
        exit 1
    fi
    printf 'PASS [%s]\n' "$assertion"
}

for verb in deploy enforce; do
    for entry in "$enterprise_dir/aport-device-$verb.sh" "$dist/aport-device-$verb.bundled.sh"; do
        expect_failure rejects_legacy_issuance_key legacy_issuance_credentials_rejected \
            env APORT_API_KEY=disposable-fixture APORT_TEMPLATE_ID= bash "$entry"
        expect_failure no_managed_path_without_release managed_enrollment_unavailable \
            env -u APORT_API_KEY -u APORT_TEMPLATE_ID bash "$entry"
    done
    if bash < "$dist/aport-device-$verb.bundled.sh"; then
        echo "FAIL [bundled_script_requires_download]"
        exit 1
    fi
done

export APORT_TARGET_USER APORT_TARGET_HOME
APORT_TARGET_USER="$(node -p "require('os').userInfo().username")"
APORT_TARGET_HOME="$(node -p "require('os').userInfo().homedir")"

expect_failure rejects_wrong_target run_as_explicit_target_user \
    env APORT_TARGET_HOME="$tmp_dir" APORT_FRAMEWORK=claude-code node "$core" uninstall

# CI can run as root. The shared core deliberately requires a non-root target.
if [[ "$(id -u)" == 0 ]]; then
    echo 'Skipping target-account reset assertions because this process runs as root'
    exit 0
fi

export APORT_FRAMEWORK=claude-code APORT_CLAUDE_CODE_CONFIG_DIR="$tmp_dir/config"
export APORT_STATE_DIR="$tmp_dir/legacy" APORT_RESET_SCRIPT="$repo_root/bin/aport-reset-framework.sh"
export APORT_REPORTING_DISABLED=1
mkdir "$APORT_STATE_DIR" "$APORT_CLAUDE_CODE_CONFIG_DIR"
printf 'third-party file\n' > "$APORT_STATE_DIR/unrelated"
ln -s unrelated "$APORT_STATE_DIR/state.env"
expect_failure rejects_symlinked_state unsafe_local_path node "$core" uninstall
test "$(cat "$APORT_STATE_DIR/unrelated")" = 'third-party file'
rm "$APORT_STATE_DIR/state.env"
printf 'APORT_FRAMEWORK="cursor"\n' > "$APORT_STATE_DIR/state.env"
expect_failure rejects_other_framework_state legacy_state_framework_mismatch node "$core" uninstall
test -f "$APORT_STATE_DIR/state.env"
printf 'APORT_FRAMEWORK="claude-code"\n' > "$APORT_STATE_DIR/state.env"

printf 'unrelated settings\n' > "$tmp_dir/settings-target"
ln -s "$tmp_dir/settings-target" "$APORT_CLAUDE_CODE_CONFIG_DIR/settings.json"
expect_failure failed_reset_preserves_state local_reset_failed node "$core" uninstall
test -f "$APORT_STATE_DIR/state.env"
rm "$APORT_CLAUDE_CODE_CONFIG_DIR/settings.json"

for entry in "$enterprise_dir/aport-device-uninstall.sh" "$dist/aport-device-uninstall.bundled.sh"; do
    output="$(bash "$entry")"
    if [[ "$output" != *'local=reset_complete remote=unresolved capability=legacy_local_only'* ]]; then
        printf 'FAIL [local_reset_leaves_remote_unresolved] %s\n' "$output" >&2
        exit 1
    fi
    test ! -e "$APORT_STATE_DIR/state.env"
    test -f "$APORT_STATE_DIR/unrelated"
    printf 'PASS [local_reset_leaves_remote_unresolved]\n'
done
