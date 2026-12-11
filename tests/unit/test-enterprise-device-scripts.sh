#!/bin/bash
# Test the public enterprise device deployment script contract and core mocked flow.

set -e

# Isolate the management-mode cases from the invoking developer shell.
unset APORT_ENFORCEMENT_MODE APORT_ENFORCEMENT APORT_GUARDRAIL_ENFORCEMENT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENTERPRISE_DIR="$SCRIPT_DIR/enterprise-scripts"
LIB="$ENTERPRISE_DIR/aport-device-lib.sh"
CORE="$ENTERPRISE_DIR/aport-device-core.mjs"
SCRIPT="$ENTERPRISE_DIR/aport-device-deploy.sh"
ENFORCE_SCRIPT="$ENTERPRISE_DIR/aport-device-enforce.sh"
UNINSTALL_SCRIPT="$ENTERPRISE_DIR/aport-device-uninstall.sh"
TMP_DIR="${APORT_TEST_DIR:-$(mktemp -d)}"
DIST="$TMP_DIR/dist/enterprise-scripts"
FAKE_BIN="$TMP_DIR/fake-bin"
LOG_DIR="$TMP_DIR/logs"
HOME_DIR="$TMP_DIR/home"
STATE_DIR="$TMP_DIR/state"

echo "🧪 Testing: enterprise-device-scripts"
echo "================================"

[ -f "$LIB" ] && [ -f "$CORE" ] && [ -f "$SCRIPT" ] || {
    echo "FAIL: missing enterprise lib, core, or deploy script" >&2
    exit 1
}
bash -n "$LIB"
bash -n "$SCRIPT"
node --check "$CORE"
bash -n "$ENFORCE_SCRIPT"
bash -n "$UNINSTALL_SCRIPT"

grep -q 'APORT_FRAMEWORK="${APORT_FRAMEWORK:-claude-code}"' "$SCRIPT" || {
    echo "FAIL: deploy should expose APORT_FRAMEWORK in the editable config block" >&2
    exit 1
}
grep -q 'aport_device_invoke install' "$SCRIPT" || {
    echo "FAIL: deploy should invoke install via aport_device_invoke" >&2
    exit 1
}
grep -q 'aport-device-core.mjs' "$LIB" || {
    echo "FAIL: lib should launch aport-device-core.mjs" >&2
    exit 1
}
grep -q 'function installAction' "$CORE" || {
    echo "FAIL: core should define installAction" >&2
    exit 1
}
grep -q '/setup-key' "$CORE" || {
    echo "FAIL: core should mint read-scoped runtime setup keys" >&2
    exit 1
}
grep -q 'APORT_RUNTIME_API_KEY' "$CORE" || {
    echo "FAIL: core should persist runtime setup key in state" >&2
    exit 1
}

mkdir -p "$FAKE_BIN" "$LOG_DIR" "$HOME_DIR"

cat > "$FAKE_BIN/curl" << 'EOF'
#!/bin/bash
set -e
printf '%s\n' "$*" >> "$APORT_TEST_CURL_LOG"
case "$*" in
    *"/api/check-instance"*)
        if [ "${APORT_TEST_CHECK_INSTANCE_FAIL:-}" = "1" ]; then
            exit 22
        fi
        printf '{"exists":false}'
        ;;
    *"/api/passports/"*"/instances"*)
        if [ "${APORT_TEST_CREATE_INSTANCE_FORBIDDEN:-}" = "1" ]; then
            printf '{"error":"Insufficient permissions to access this passport"}\n__APORT_HTTP_STATUS__:403'
            exit 0
        fi
        printf '{"instance_id":"agt_inst_mppi38zb_ogxgbi"}'
        ;;
    *"/api/passports/"*"/setup-key"*)
        printf '{"key":"apk_runtime_test"}'
        ;;
    *)
        printf '{"error":"unexpected curl call"}' >&2
        exit 1
        ;;
esac
EOF

cat > "$FAKE_BIN/npx" << 'EOF'
#!/bin/bash
set -e
{
    printf 'APORT_AGENT_ID=%s\n' "${APORT_AGENT_ID:-}"
    printf 'APORT_API_KEY=%s\n' "${APORT_API_KEY:-}"
    printf 'APORT_ENFORCEMENT_MODE=%s\n' "${APORT_ENFORCEMENT_MODE:-}"
    printf 'ARGS=%s\n' "$*"
} >> "$APORT_TEST_NPX_LOG"
if [ "${APORT_TEST_NPX_FAIL:-}" = 1 ]; then exit 42; fi
EOF

chmod +x "$FAKE_BIN/curl" "$FAKE_BIN/npx"

export APORT_TEST_CURL_LOG="$LOG_DIR/curl.log"
export APORT_TEST_NPX_LOG="$LOG_DIR/npx.log"

BAD_STATE_PATH="$TMP_DIR/state-file"
touch "$BAD_STATE_PATH"
: > "$APORT_TEST_CURL_LOG"
set +e
PATH="$FAKE_BIN:$PATH" \
    APORT_SKIP_USER_SWITCH=1 \
    APORT_TARGET_USER="testuser" \
    APORT_TARGET_HOME="$HOME_DIR" \
    APORT_STATE_DIR="$BAD_STATE_PATH" \
    APORT_DEVICE_ID="device-123" \
    APORT_API_KEY="apk_enrollment_test" \
    APORT_TEMPLATE_ID="ap_template_test" \
    APORT_FRAMEWORK="claude-code" \
    bash "$SCRIPT" > "$LOG_DIR/state-dir-fail.out" 2>&1
STATE_DIR_FAIL_EXIT=$?
set -e

if [ "$STATE_DIR_FAIL_EXIT" -eq 0 ]; then
    echo "FAIL: install should fail when state directory is not writable" >&2
    cat "$LOG_DIR/state-dir-fail.out" >&2
    exit 1
fi
grep -Eq 'Cannot write APort state directory|Unsafe managed path type' "$LOG_DIR/state-dir-fail.out" || {
    echo "FAIL: state directory error should be operator-friendly" >&2
    cat "$LOG_DIR/state-dir-fail.out" >&2
    exit 1
}
if grep -q 'Cannot write APort state directory' "$LOG_DIR/state-dir-fail.out"; then
    grep -q 'Do not use "sudo curl ... | bash"' "$LOG_DIR/state-dir-fail.out" || {
        echo "FAIL: state directory permission error should explain sudo pipeline behavior" >&2
        cat "$LOG_DIR/state-dir-fail.out" >&2
        exit 1
    }
fi
if grep -q '/api/' "$APORT_TEST_CURL_LOG"; then
    echo "FAIL: install should not call the API before state directory is writable" >&2
    cat "$APORT_TEST_CURL_LOG" >&2
    exit 1
fi
if grep -q 'ModuleJob.run\|at persistState (file:' "$LOG_DIR/state-dir-fail.out"; then
    echo "FAIL: state directory error should not show a raw Node stack" >&2
    cat "$LOG_DIR/state-dir-fail.out" >&2
    exit 1
fi

PATH="$FAKE_BIN:$PATH" \
    APORT_SKIP_USER_SWITCH=1 \
    APORT_TARGET_USER="testuser" \
    APORT_TARGET_HOME="$HOME_DIR" \
    APORT_STATE_DIR="$STATE_DIR" \
    APORT_DEVICE_ID="device-123" \
    APORT_API_KEY="apk_enrollment_test" \
    APORT_TEMPLATE_ID="ap_template_test" \
    APORT_FRAMEWORK="claude-code" \
    bash "$SCRIPT"

STATE_FILE="$STATE_DIR/state.env"
MODE_FILE="$HOME_DIR/.claude/aport/guardrail-mode.env"

grep -qE 'APORT_AGENT_ID=("|\047)?agt_inst_mppi38zb_ogxgbi' "$STATE_FILE" || {
    echo "FAIL: state should persist the created agent id" >&2
    cat "$STATE_FILE" >&2
    exit 1
}
grep -qE 'APORT_RUNTIME_API_KEY=("|\047)?apk_runtime_test' "$STATE_FILE" || {
    echo "FAIL: state should persist runtime setup key" >&2
    cat "$STATE_FILE" >&2
    exit 1
}
if grep -q 'apk_enrollment_test' "$STATE_FILE"; then
    echo "FAIL: state should not persist enrollment API key" >&2
    exit 1
fi
grep -qE "^APORT_API_KEY=('|\")?apk_runtime_test" "$MODE_FILE" || {
    echo "FAIL: framework mode file should contain runtime setup key for hooks" >&2
    cat "$MODE_FILE" >&2
    exit 1
}
grep -q 'APORT_API_KEY=apk_runtime_test' "$APORT_TEST_NPX_LOG" || {
    echo "FAIL: npx installer should receive runtime setup key" >&2
    exit 1
}
grep -q '/api/passports/agt_inst_mppi38zb_ogxgbi/setup-key' "$APORT_TEST_CURL_LOG" || {
    echo "FAIL: install should mint runtime setup key for created instance" >&2
    exit 1
}
grep -q '/api/check-instance' "$APORT_TEST_CURL_LOG" && grep -q 'Authorization: Bearer apk_enrollment_test' "$APORT_TEST_CURL_LOG" || {
    echo "FAIL: check-instance lookup should be authenticated with enrollment API key" >&2
    cat "$APORT_TEST_CURL_LOG" >&2
    exit 1
}
grep -q '"device_info"' "$APORT_TEST_CURL_LOG" || {
    echo "FAIL: install should send device metadata by default" >&2
    cat "$APORT_TEST_CURL_LOG" >&2
    exit 1
}
grep -q '"device_id":"device-123"' "$APORT_TEST_CURL_LOG" || {
    echo "FAIL: device metadata should include configured device ID" >&2
    cat "$APORT_TEST_CURL_LOG" >&2
    exit 1
}
grep -q '"device_id_source":"env"' "$APORT_TEST_CURL_LOG" || {
    echo "FAIL: device metadata should include device ID source" >&2
    cat "$APORT_TEST_CURL_LOG" >&2
    exit 1
}

if [ "$(id -u)" -eq 0 ]; then
    echo "  SKIP: non-root default state directory assertion (test process is root)"
else
    DEFAULT_OS_HOME="$TMP_DIR/default-os-home"
    mkdir -p "$DEFAULT_OS_HOME"
    : > "$APORT_TEST_CURL_LOG"
    PATH="$FAKE_BIN:$PATH" \
        HOME="$DEFAULT_OS_HOME" \
        APORT_SKIP_USER_SWITCH=1 \
        APORT_TARGET_USER="testuser" \
        APORT_TARGET_HOME="$HOME_DIR" \
        APORT_DEVICE_ID="device-default-state" \
        APORT_API_KEY="apk_enrollment_test" \
        APORT_TEMPLATE_ID="ap_template_test" \
        APORT_FRAMEWORK="claude-code" \
        bash "$SCRIPT"

    DEFAULT_STATE_FILE="$DEFAULT_OS_HOME/.aport/enterprise/claude-code/state.env"
    [ -f "$DEFAULT_STATE_FILE" ] || {
        echo "FAIL: non-root install should default state to ~/.aport/enterprise/<framework>" >&2
        exit 1
    }
fi

DISABLED_INFO_STATE_DIR="$TMP_DIR/disabled-device-info-state"
: > "$APORT_TEST_CURL_LOG"
PATH="$FAKE_BIN:$PATH" \
    APORT_SKIP_USER_SWITCH=1 \
    APORT_TARGET_USER="testuser" \
    APORT_TARGET_HOME="$HOME_DIR" \
    APORT_STATE_DIR="$DISABLED_INFO_STATE_DIR" \
    APORT_DEVICE_ID="device-456" \
    APORT_API_KEY="apk_enrollment_test" \
    APORT_TEMPLATE_ID="ap_template_test" \
    APORT_FRAMEWORK="claude-code" \
    DISABLE_DEVICE_INFO=1 \
    bash "$SCRIPT"

if grep -q '"device_info"' "$APORT_TEST_CURL_LOG"; then
    echo "FAIL: DISABLE_DEVICE_INFO should omit device metadata" >&2
    cat "$APORT_TEST_CURL_LOG" >&2
    exit 1
fi

: > "$APORT_TEST_CURL_LOG"
PATH="$FAKE_BIN:$PATH" \
    APORT_SKIP_USER_SWITCH=1 \
    APORT_TARGET_USER="testuser" \
    APORT_TARGET_HOME="$HOME_DIR" \
    APORT_STATE_DIR="$STATE_DIR" \
    APORT_DEVICE_ID="device-123" \
    APORT_API_KEY="apk_enrollment_test" \
    APORT_TEMPLATE_ID="ap_template_test" \
    APORT_FRAMEWORK="claude-code" \
    bash "$SCRIPT"

if grep -q '/instances\|/setup-key' "$APORT_TEST_CURL_LOG"; then
    echo "FAIL: second install should reuse persisted state without reissuing" >&2
    cat "$APORT_TEST_CURL_LOG" >&2
    exit 1
fi

: > "$APORT_TEST_CURL_LOG"
PATH="$FAKE_BIN:$PATH" \
    APORT_SKIP_USER_SWITCH=1 \
    APORT_TARGET_USER="testuser" \
    APORT_TARGET_HOME="$HOME_DIR" \
    APORT_STATE_DIR="$STATE_DIR" \
    APORT_DEVICE_ID="device-123" \
    APORT_API_KEY="apk_enrollment_test" \
    APORT_TEMPLATE_ID="ap_template_test" \
    APORT_FRAMEWORK="claude-code" \
    bash "$ENFORCE_SCRIPT"

if grep -q '/instances\|/setup-key' "$APORT_TEST_CURL_LOG"; then
    echo "FAIL: enforce should reuse persisted state without reissuing" >&2
    cat "$APORT_TEST_CURL_LOG" >&2
    exit 1
fi

HOOK_DIR="$TMP_DIR/hooks"
HEALTHY_HOOK="$HOOK_DIR/aport-claude-code-hook.sh"
mkdir -p "$HOOK_DIR" "$HOME_DIR/.claude"
cat > "$HEALTHY_HOOK" << 'EOF'
#!/bin/bash
exit 0
EOF
chmod +x "$HEALTHY_HOOK"
cat > "$HOME_DIR/.claude/settings.json" << EOF
{"hooks":{"PreToolUse":[{"matcher":"*","hooks":[{"type":"command","command":"$HEALTHY_HOOK","__aport_hook":true,"timeout":10}]}]}}
EOF

: > "$APORT_TEST_CURL_LOG"
: > "$APORT_TEST_NPX_LOG"
PATH="$FAKE_BIN:$PATH" \
    APORT_SKIP_USER_SWITCH=1 \
    APORT_TARGET_USER="testuser" \
    APORT_TARGET_HOME="$HOME_DIR" \
    APORT_STATE_DIR="$STATE_DIR" \
    APORT_DEVICE_ID="device-123" \
    APORT_API_KEY="apk_enrollment_test" \
    APORT_TEMPLATE_ID="ap_template_test" \
    APORT_FRAMEWORK="claude-code" \
    bash "$ENFORCE_SCRIPT"

if [ -s "$APORT_TEST_NPX_LOG" ]; then
    echo "FAIL: enforce should not reinstall when active hook target exists and is executable" >&2
    cat "$APORT_TEST_NPX_LOG" >&2
    exit 1
fi

cat > "$HOME_DIR/.claude/settings.json" << 'EOF'
{"hooks":{"PreToolUse":[{"matcher":"*","hooks":[{"type":"command","command":"/missing/aport-claude-code-hook.sh","__aport_hook":true,"timeout":10}]}]}}
EOF
: > "$APORT_TEST_CURL_LOG"
: > "$APORT_TEST_NPX_LOG"
PATH="$FAKE_BIN:$PATH" \
    APORT_SKIP_USER_SWITCH=1 \
    APORT_TARGET_USER="testuser" \
    APORT_TARGET_HOME="$HOME_DIR" \
    APORT_STATE_DIR="$STATE_DIR" \
    APORT_DEVICE_ID="device-123" \
    APORT_API_KEY="apk_enrollment_test" \
    APORT_TEMPLATE_ID="ap_template_test" \
    APORT_FRAMEWORK="claude-code" \
    bash "$ENFORCE_SCRIPT"

if ! grep -q 'ARGS=' "$APORT_TEST_NPX_LOG"; then
    echo "FAIL: enforce should reinstall when hook command points to a missing script" >&2
    cat "$APORT_TEST_NPX_LOG" >&2
    exit 1
fi
if grep -q '/instances\|/setup-key' "$APORT_TEST_CURL_LOG"; then
    echo "FAIL: stale hook repair should reuse persisted state without reissuing" >&2
    cat "$APORT_TEST_CURL_LOG" >&2
    exit 1
fi

FAIL_STATE_DIR="$TMP_DIR/fail-state"
: > "$APORT_TEST_CURL_LOG"
set +e
PATH="$FAKE_BIN:$PATH" \
    APORT_SKIP_USER_SWITCH=1 \
    APORT_TARGET_USER="testuser" \
    APORT_TARGET_HOME="$HOME_DIR" \
    APORT_STATE_DIR="$FAIL_STATE_DIR" \
    APORT_DEVICE_ID="device-123" \
    APORT_API_KEY="apk_enrollment_test" \
    APORT_TEMPLATE_ID="ap_template_test" \
    APORT_FRAMEWORK="claude-code" \
    APORT_TEST_CHECK_INSTANCE_FAIL=1 \
    bash "$SCRIPT" > "$LOG_DIR/lookup-fail.out" 2>&1
LOOKUP_FAIL_EXIT=$?
set -e

if [ "$LOOKUP_FAIL_EXIT" -eq 0 ]; then
    echo "FAIL: install should fail closed when check-instance lookup fails" >&2
    cat "$LOG_DIR/lookup-fail.out" >&2
    exit 1
fi
if grep -q '/instances' "$APORT_TEST_CURL_LOG"; then
    echo "FAIL: install should not create an instance after lookup failure" >&2
    cat "$APORT_TEST_CURL_LOG" >&2
    exit 1
fi

CREATE_FAIL_STATE_DIR="$TMP_DIR/create-fail-state"
: > "$APORT_TEST_CURL_LOG"
set +e
PATH="$FAKE_BIN:$PATH" \
    APORT_SKIP_USER_SWITCH=1 \
    APORT_TARGET_USER="testuser" \
    APORT_TARGET_HOME="$HOME_DIR" \
    APORT_STATE_DIR="$CREATE_FAIL_STATE_DIR" \
    APORT_DEVICE_ID="device-123" \
    APORT_API_KEY="apk_enrollment_test" \
    APORT_TEMPLATE_ID="ap_template_test" \
    APORT_FRAMEWORK="claude-code" \
    APORT_TEST_CREATE_INSTANCE_FORBIDDEN=1 \
    bash "$SCRIPT" > "$LOG_DIR/create-fail.out" 2>&1
CREATE_FAIL_EXIT=$?
set -e

if [ "$CREATE_FAIL_EXIT" -eq 0 ]; then
    echo "FAIL: install should fail when instance create is forbidden" >&2
    cat "$LOG_DIR/create-fail.out" >&2
    exit 1
fi
grep -q 'Could not create passport instance' "$LOG_DIR/create-fail.out" || {
    echo "FAIL: create forbidden error should explain the failed operation" >&2
    cat "$LOG_DIR/create-fail.out" >&2
    exit 1
}
grep -q 'HTTP 403: Insufficient permissions to access this passport' "$LOG_DIR/create-fail.out" || {
    echo "FAIL: create forbidden error should include HTTP status and API message" >&2
    cat "$LOG_DIR/create-fail.out" >&2
    exit 1
}
if grep -q 'ModuleJob.run\|at curl (file:' "$LOG_DIR/create-fail.out"; then
    echo "FAIL: create forbidden error should not show a raw Node stack" >&2
    cat "$LOG_DIR/create-fail.out" >&2
    exit 1
fi

[ -f "$ENTERPRISE_DIR/README.md" ] || {
    echo "FAIL: missing enterprise scripts README.md" >&2
    exit 1
}

grep -q 'aport_device_invoke enforce' "$ENFORCE_SCRIPT" || {
    echo "FAIL: enforce should invoke enforce via aport_device_invoke" >&2
    exit 1
}
grep -q "function enforceAction" "$CORE" || {
    echo "FAIL: core should define enforceAction" >&2
    exit 1
}
grep -q "reset', cfg.framework" "$CORE" || {
    echo "FAIL: core should call npx reset on uninstall" >&2
    exit 1
}

# Bundled artifacts (what IT deploys) must be self-contained. Build into the
# test temp dir so local test runs never delete or rewrite checked-out artifacts.
rm -rf "$DIST"
APORT_BUNDLE_VERSION="$(node -p "require('$SCRIPT_DIR/package.json').version")" \
APORT_BUNDLE_DIST_DIR="$DIST" \
    bash "$SCRIPT_DIR/scripts/bundle-enterprise-scripts.sh"
for name in aport-device-deploy.bundled.sh aport-device-enforce.bundled.sh aport-device-uninstall.bundled.sh; do
    f="$DIST/$name"
    bash -n "$f"
    grep -q 'APORT_DEVICE_CORE' "$f"
    grep -q 'exec node -' "$f"
    if grep -q 'source.*aport-device-lib' "$f"; then
        echo "FAIL: $name must not source external lib" >&2
        exit 1
    fi
done
node -e "
const m = require(process.argv[1]);
const fs = require('fs');
const path = require('path');
const dist = process.argv[2];
for (const s of m.scripts) {
  const shaPath = path.join(dist, s.filename + '.sha256');
  const sha = fs.readFileSync(shaPath, 'utf8').trim();
  if (sha !== s.sha256) throw new Error('sha mismatch ' + s.filename);
}
" "$DIST/enterprise-scripts-manifest.json" "$DIST"

# Exercise the actual public entrypoints and the self-contained release bundle.
# HTTP and npx are isolated fakes; no passport, runtime key or user hook is live.
mode_case_count=0
mode_fail() {
    echo "FAIL: $*" >&2
    exit 1
}
run_mode_script() {
    PATH="$FAKE_BIN:$PATH" \
        APORT_SKIP_USER_SWITCH=1 \
        APORT_TARGET_USER="testuser" \
        APORT_TARGET_HOME="$MODE_HOME" \
        APORT_STATE_DIR="$MODE_STATE" \
        APORT_DEVICE_ID="mode-device" \
        APORT_API_KEY="apk_enrollment_test" \
        APORT_TEMPLATE_ID="ap_template_test" \
        APORT_FRAMEWORK="claude-code" \
        DISABLE_DEVICE_INFO=1 \
        bash "$1"
}
assert_mode() {
    grep -Fxq "APORT_ENFORCEMENT_MODE=\"$1\"" "$MODE_STATE/state.env" || mode_fail "enterprise state must preserve reviewed $1 mode"
    grep -Fxq "APORT_ENFORCEMENT_MODE='$1'" "$MODE_HOME/.claude/aport/guardrail-mode.env" || mode_fail "runtime configuration must preserve reviewed $1 mode"
    grep -Fxq "APORT_ENFORCEMENT='$1'" "$MODE_HOME/.claude/aport/guardrail-mode.env" || mode_fail "compatibility runtime field must match $1 mode"
}
assert_installer_mode() {
    grep -q "ARGS=.*--enforcement=$1 --non-interactive" "$APORT_TEST_NPX_LOG" || mode_fail "real npx invocation must receive explicit --enforcement=$1"
    grep -Fxq "APORT_ENFORCEMENT_MODE=$1" "$APORT_TEST_NPX_LOG" || mode_fail "installer environment must carry reviewed $1 mode"
}
healthy_mode_hook() {
    mkdir -p "$MODE_HOME/.claude"
    printf '{"hooks":{"PreToolUse":[{"hooks":[{"command":"%s"}]}]}}\n' "$HEALTHY_HOOK" > "$MODE_HOME/.claude/settings.json"
}
for entry in thin bundled; do
    if [ "$entry" = thin ]; then
        MODE_DEPLOY="$SCRIPT"
        MODE_ENFORCE="$ENFORCE_SCRIPT"
    else
        MODE_DEPLOY="$DIST/aport-device-deploy.bundled.sh"
        MODE_ENFORCE="$DIST/aport-device-enforce.bundled.sh"
    fi
    for mode in enforce warn observe; do
        MODE_HOME="$TMP_DIR/mode-$entry-$mode-home"
        MODE_STATE="$TMP_DIR/mode-$entry-$mode-state"
        mkdir -p "$MODE_HOME"
        : > "$APORT_TEST_NPX_LOG"
        APORT_ENFORCEMENT_MODE="$mode" run_mode_script "$MODE_DEPLOY"
        assert_mode "$mode"
        assert_installer_mode "$mode"
        # Repeated deployment also preserves state instead of falling back.
        : > "$APORT_TEST_NPX_LOG"
        : > "$APORT_TEST_CURL_LOG"
        run_mode_script "$MODE_DEPLOY"
        assert_mode "$mode"
        assert_installer_mode "$mode"
        [ ! -s "$APORT_TEST_CURL_LOG" ] || mode_fail "repeat deployment must reuse existing enrollment"
        # Missing hook repair must inherit persisted mode without an env setting.
        : > "$APORT_TEST_NPX_LOG"
        : > "$APORT_TEST_CURL_LOG"
        run_mode_script "$MODE_ENFORCE"
        assert_mode "$mode"
        assert_installer_mode "$mode"
        [ ! -s "$APORT_TEST_CURL_LOG" ] || mode_fail "mode-preserving repair must reuse existing enrollment"
        # A healthy scheduled compliance check must not promote or reinstall.
        healthy_mode_hook
        : > "$APORT_TEST_NPX_LOG"
        run_mode_script "$MODE_ENFORCE"
        assert_mode "$mode"
        [ ! -s "$APORT_TEST_NPX_LOG" ] || mode_fail "healthy compliance should not invoke npx"
        # A failed explicit change retains the previous managed mode and key.
        if [ "$mode" != enforce ]; then
            if APORT_TEST_NPX_FAIL=1 APORT_ENFORCEMENT_MODE=enforce run_mode_script "$MODE_ENFORCE" > "$LOG_DIR/failed-promotion-$entry-$mode.out" 2>&1; then mode_fail "failed framework setup must not report successful promotion"; fi
            assert_mode "$mode"
            [ ! -s "$APORT_TEST_CURL_LOG" ] || mode_fail "failed promotion must not reissue credentials"
        fi
        # Explicit reviewed promotion persists for later unattended checks.
        APORT_ENFORCEMENT_MODE=enforce run_mode_script "$MODE_ENFORCE"
        if [ "$mode" != enforce ]; then
            assert_installer_mode enforce
            [ ! -s "$APORT_TEST_CURL_LOG" ] || mode_fail "reviewed mode change must not reissue credentials"
        fi
        : > "$APORT_TEST_NPX_LOG"
        run_mode_script "$MODE_ENFORCE"
        [ ! -s "$APORT_TEST_NPX_LOG" ] || mode_fail "unchanged mode should not reinstall after promotion"
        assert_mode enforce
        mode_case_count=$((mode_case_count + 1))
    done
    # Existing pre-field state retains the historical enforce default.
    node -e 'const fs=require("fs"),p=process.argv[1]; fs.writeFileSync(p,fs.readFileSync(p,"utf8").split("\n").filter(l=>!l.startsWith("APORT_ENFORCEMENT_MODE=")).join("\n"))' "$MODE_STATE/state.env"
    run_mode_script "$MODE_ENFORCE"
    assert_mode enforce
    # Existing runtime aliases follow the established environment precedence.
    APORT_ENFORCEMENT=warn run_mode_script "$MODE_ENFORCE"
    assert_mode warn
    APORT_ENFORCEMENT_MODE=observe APORT_ENFORCEMENT=enforce run_mode_script "$MODE_ENFORCE"
    assert_mode observe
    # Invalid managed state cannot be silently normalized into another mode.
    node -e 'const fs=require("fs"),p=process.argv[1]; fs.appendFileSync(p,"APORT_ENFORCEMENT_MODE=\"invalid\"\n")' "$MODE_STATE/state.env"
    : > "$APORT_TEST_CURL_LOG"
    : > "$APORT_TEST_NPX_LOG"
    before_mode=$(shasum -a 256 "$MODE_HOME/.claude/aport/guardrail-mode.env")
    if run_mode_script "$MODE_ENFORCE" > "$LOG_DIR/mode-invalid-state-$entry.out" 2>&1; then mode_fail "invalid persisted mode must fail"; fi
    [ "$before_mode" = "$(shasum -a 256 "$MODE_HOME/.claude/aport/guardrail-mode.env")" ] || mode_fail "invalid mode must not change runtime configuration"
    [ ! -s "$APORT_TEST_CURL_LOG" ] && [ ! -s "$APORT_TEST_NPX_LOG" ] || mode_fail "invalid mode must fail before API calls or npx"
    MODE_STATE="$TMP_DIR/mode-invalid-new-$entry"
    if APORT_ENFORCEMENT_MODE=invalid run_mode_script "$MODE_DEPLOY" > "$LOG_DIR/mode-invalid-new-$entry.out" 2>&1; then mode_fail "invalid requested mode must fail"; fi
    [ ! -e "$MODE_STATE" ] || mode_fail "invalid requested mode must fail before creating state"
    [ ! -s "$APORT_TEST_CURL_LOG" ] && [ ! -s "$APORT_TEST_NPX_LOG" ] || mode_fail "invalid requested mode must fail before API calls or npx"
    mode_case_count=$((mode_case_count + 3))
done
printf 'Verified %s enterprise mode lifecycle scenarios across thin and bundled entrypoints.\n' "$mode_case_count"

echo
node --test "$SCRIPT_DIR/tests/unit/test-enterprise-device-paths.cjs"
node --test "$SCRIPT_DIR/tests/unit/test-enterprise-install-recovery.cjs"

echo "✅ Enterprise device script tests passed!"
