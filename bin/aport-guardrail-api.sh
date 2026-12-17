#!/bin/bash
# APort API policy evaluator — calls APort API with agent_id (cloud) or passport (local)
# Supports: APORT_AGENT_ID (registry lookup) or local passport file (sent in request, not stored)
# Usage: aport-guardrail-api.sh <tool_name> '<context_json>'
#
# Endpoint (self-hosted / private instance):
#   export APORT_API_URL="https://api.aport.io"   # default; or your self-hosted API
#   export APORT_API_URL="https://api.aport.io"    # default cloud
#   export APORT_API_URL="https://your-private.aport.example"

set -e

# Trap any unhandled error so the caller hook can include the reason in the
# user-facing deny message instead of seeing an empty stderr.
# shellcheck disable=SC2317
__aport_api_crash_handler() {
    local exit_code="$?"
    local line_no="$1"
    echo "APort API guardrail crashed (exit=${exit_code} at aport-guardrail-api.sh:${line_no})." >&2
    exit 1
}
trap '__aport_api_crash_handler "$LINENO"' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Resolve paths: config_dir/aport/ (new) or config_dir (legacy); same as bash guardrail
# shellcheck source=bin/aport-resolve-paths.sh
. "${SCRIPT_DIR}/bin/aport-resolve-paths.sh"
# shellcheck source=bin/lib/tool-mapping.sh
. "${SCRIPT_DIR}/bin/lib/tool-mapping.sh"
# shellcheck source=bin/lib/validation.sh
. "${SCRIPT_DIR}/bin/lib/validation.sh"
# shellcheck source=bin/lib/hook-runtime.sh
. "${SCRIPT_DIR}/bin/lib/hook-runtime.sh"

NODE_EVALUATOR="$SCRIPT_DIR/src/evaluator.js"

TOOL_NAME="$1"
DEFAULT_CONTEXT='{}'
CONTEXT_JSON="${2:-$DEFAULT_CONTEXT}"

if [ -n "$DEBUG_APORT" ]; then
    echo "DEBUG: TOOL_NAME=$TOOL_NAME CONTEXT length=${#CONTEXT_JSON}" >&2
fi

# Ensure APort data dir exists (for decision, audit)
mkdir -p "$(dirname "$AUDIT_LOG")"

# Check if Node.js is available
if ! command -v node &> /dev/null; then
    echo "Error: node is required but not installed. Install with: brew install node" >&2
    exit 1
fi

# Check if evaluator exists
if [ ! -f "$NODE_EVALUATOR" ]; then
    echo "Error: Node.js evaluator not found at $NODE_EVALUATOR" >&2
    exit 1
fi

# Passport handling for hosted/API mode:
#   - Cloud mode (APORT_AGENT_ID set): API fetches the passport by agent_id from
#     the registry. NO local passport file is required or read.
#   - Local-in-request mode (passport sent in body): require the local passport
#     file so evaluator.js can include it in the request body.
# Do NOT require both. The previous behavior demanded a local passport even
# when running purely against the hosted API, which forced every cloud-mode
# user to create a local file they did not actually need.
if [ -n "$APORT_AGENT_ID" ]; then
    # Cloud mode: passport is server-side, nothing to check locally.
    :
elif [ -f "$PASSPORT_FILE" ]; then
    # Local-in-request mode: passport will be loaded by evaluator.js.
    :
else
    echo "Error: Hosted/API guardrail requires either APORT_AGENT_ID (cloud mode, recommended for hosted) or a local passport at $PASSPORT_FILE (local-in-request mode). Neither is configured. To use hosted mode without a local passport, export APORT_AGENT_ID. To use local-in-request mode, run aport-create-passport.sh." >&2
    exit 1
fi

# Map tool to policy pack ID from the shared JSON source of truth.
POLICY_ID="$(resolve_policy_id_from_tool_name "$TOOL_NAME" || true)"
if [[ -z "$POLICY_ID" ]]; then
    echo "Error: Tool '$TOOL_NAME' is not mapped to a policy pack" >&2
    exit 1
fi
if [[ "$POLICY_ID" == system.command.execute* ]] && command -v jq > /dev/null 2>&1; then
    RAW_SHELL="$(printf '%s' "$CONTEXT_JSON" | jq -r '
      if (type != "object") then "__APORT_MALFORMED_CONTEXT__"
      elif has("shell") and .shell != null then
        if (.shell | type) == "string" then .shell else "__APORT_MALFORMED_SHELL__" end
      else "" end
    ' 2> /dev/null || printf '__APORT_MALFORMED_CONTEXT__')"
    case "$RAW_SHELL" in
        __APORT_MALFORMED_CONTEXT__)
            echo "APort deny (oap.invalid_tool_arguments): Command context must be a JSON object" >&2
            exit 1
            ;;
        __APORT_MALFORMED_SHELL__)
            echo "APort deny (oap.invalid_tool_arguments): Shell override must be a string" >&2
            exit 1
            ;;
    esac
    if [ -n "$RAW_SHELL" ] && ! aport_hook_shell_override_is_trusted "$RAW_SHELL"; then
        echo "APort deny (oap.shell_not_allowed): Shell override is not a trusted interpreter" >&2
        exit 1
    fi
fi
REPOSITORY_CONTEXT=""
REPOSITORY_ERROR=""
REPOSITORY_KEY=""
if [[ "$POLICY_ID" == system.command.execute.* ]]; then
    REPOSITORY_CONTEXT="$(aport_repository_command_context "$CONTEXT_JSON")"
    if printf '%s' "$REPOSITORY_CONTEXT" | jq -e 'has("error")' > /dev/null; then
        REPOSITORY_ERROR="Unsupported repository mutation. Use gh pr create or gh pr new with explicit --repo and --head to prevent implicit pushes or forks"
    elif printf '%s' "$REPOSITORY_CONTEXT" | jq -e 'has("action")' > /dev/null; then
        CALL_ID="$(printf '%s' "$CONTEXT_JSON" | jq -r '.repository_call_id // ""')"
        if [ -n "$CALL_ID" ]; then
            REPOSITORY_KEY="$(aport_repository_operation_key "$CALL_ID" "pr.create")"
        fi
        REPOSITORY_CONTEXT="$(printf '%s' "$REPOSITORY_CONTEXT" | jq -c --arg key "$REPOSITORY_KEY" '. + {idempotency_key:$key}')"
    else
        REPOSITORY_CONTEXT=""
    fi
elif [[ "$POLICY_ID" == code.repository.merge.* ]]; then
    REPOSITORY_CONTEXT="$(printf '%s' "$CONTEXT_JSON" | jq -c --arg tool "$TOOL_NAME" '
        def default_action:
            ($tool | ascii_downcase) as $name
            | if ($name | endswith("git.push")) then "repo.push"
              elif ($name | endswith("git.merge")) then "pr.merge"
              elif ($name | endswith("git.create_pr")) then "pr.create"
              else null end;
        default_action as $expected
        | ((.action // $expected) as $requested
           | if ($requested | IN("pull_request.create")) then "pr.create"
             elif ($requested | IN("pull_request.update")) then "pr.update"
             elif ($requested | IN("repo.merge", "pr.merged")) then "pr.merge"
             elif ($requested | IN("push", "branch.create", "branch.delete")) then "repo.push"
             else $requested end) as $action
        | if (.repo != null and .repository != null and .repo != .repository)
             or ($expected != null and $action != $expected and
                 ([$expected, $action] != ["pr.create", "pr.update"])) then
              error("Conflicting repository evidence")
          else {repository:(.repository // .repo), action:$action, branch, base_branch,
                files_changed, lines_added, lines_removed, idempotency_key}
               | with_entries(select(.value != null)) end
    ' 2> /dev/null)" || REPOSITORY_ERROR="Repository mutation has conflicting evidence"
    CONTEXT_JSON="$REPOSITORY_CONTEXT"
    if [ -n "$REPOSITORY_CONTEXT" ]; then
        KEY="$(printf '%s' "$REPOSITORY_CONTEXT" | jq -r '.idempotency_key | strings')"
        REPOSITORY_KEY="$(aport_repository_operation_key "$KEY" "$POLICY_ID")"
    fi
fi

# Shape hook-built context to the hosted schema (a path-form `shell` is rejected with HTTP 400 otherwise).
CONTEXT_JSON="$(normalize_api_context "$POLICY_ID" "$CONTEXT_JSON")"

# Call Node.js evaluator with API
if [ -n "$DEBUG_APORT" ]; then
    echo "DEBUG: Calling Node.js evaluator with policy $POLICY_ID" >&2
fi

# Export environment variables for evaluator (APORT_API_URL, APORT_AGENT_ID, APORT_API_KEY passed through)
export APORT_PASSPORT_FILE="$PASSPORT_FILE"
export APORT_DECISION_FILE="$DECISION_FILE"
export OPENCLAW_PASSPORT_FILE="$PASSPORT_FILE"
export OPENCLAW_DECISION_FILE="$DECISION_FILE"

run_api_evaluator() {
    local status=0
    if [ "$POLICY_ID" = "code.repository.merge.v1" ] && {
        [ -n "$REPOSITORY_ERROR" ] \
            || ! printf '%s' "$CONTEXT_JSON" | jq -e '
                (.repository | type == "string" and test("^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$"))
                and (.action | IN("pr.create", "pr.update", "pr.merge", "repo.push"))
                and (.branch | type == "string" and length > 0)
                and ((.files_changed // []) | type == "array" and all(.[]; type == "string"))
                and ([.lines_added, .lines_removed] | all(.[]; . == null or (type == "number" and . >= 0 and floor == .)))
                and (if .action == "repo.push" then true
                     else (.base_branch | type == "string" and length > 0) end)
                and (.idempotency_key | type == "string" and length > 0 and length <= 256)
            ' > /dev/null
    }; then
        jq -cn --arg policy "$POLICY_ID" --arg msg "${REPOSITORY_ERROR:-Hosted repository verification requires action, repository, target branch evidence and stable operation identity}" '{decision_id:"repository-context-denied",policy_id:$policy,allow:false,
              reasons:[{code:"oap.missing_required_context",message:$msg}]}' > "$DECISION_FILE"
        return 1
    fi
    if [ -n "$REPOSITORY_CONTEXT" ] || [ -n "$REPOSITORY_ERROR" ]; then
        node "$NODE_EVALUATOR" "$POLICY_ID" "$CONTEXT_JSON" > /dev/null || status=$?
    else
        node "$NODE_EVALUATOR" "$POLICY_ID" "$CONTEXT_JSON" || status=$?
    fi
    return "$status"
}

# Two sequential requests share the time budget of one normal API evaluation.
if [[ "$POLICY_ID" == system.command.execute.* ]] && [ -n "$REPOSITORY_CONTEXT" ] && [ -z "$REPOSITORY_ERROR" ]; then
    APORT_API_TIMEOUT="$(node -e 'process.stdout.write(String(require(process.argv[1]).apiTimeoutMs(process.env.APORT_API_TIMEOUT) / 2000))' "$NODE_EVALUATOR")"
    export APORT_API_TIMEOUT
fi

while true; do
    EXIT_CODE=0
    run_api_evaluator || EXIT_CODE=$?
    if [ "$EXIT_CODE" -ne 0 ] && [[ "$POLICY_ID" == system.command.execute.* ]] \
        && { [ -n "$REPOSITORY_CONTEXT" ] || [ -n "$REPOSITORY_ERROR" ]; } && [ -f "$DECISION_FILE" ]; then
        SHELL_CODE="$(aport_hook_reason_code "$DECISION_FILE")"
        if ! aport_hook_is_hard_failure_reason "$SHELL_CODE"; then
            DENIED_SHELL="$(jq -c --arg code "$SHELL_CODE" '.reasons = [{
                code:"oap.repository_shell_denied", message:("Shell verification rejected the repository mutation (" + $code + ")")
            }]' "$DECISION_FILE")"
            printf '%s\n' "$DENIED_SHELL" > "$DECISION_FILE"
        fi
    fi
    # Log to audit trail (include deny message so audit.log is debuggable on its own)
    if [ -f "$DECISION_FILE" ]; then
        DECISION_ID=$(jq -r '.decision_id // "unknown"' "$DECISION_FILE" 2> /dev/null || echo "unknown")
        ALLOW=$(jq -r '.allow // false' "$DECISION_FILE" 2> /dev/null || echo "false")
        DENY_CODE=$(jq -r '.reasons[0].code // "unknown"' "$DECISION_FILE" 2> /dev/null || echo "unknown")
        DENY_MSG=$(jq -r '.reasons[0].message // ""' "$DECISION_FILE" 2> /dev/null | tr '\n' ' ' | head -c 200 | sed 's/"/\\"/g')
        DENY_MSG="$(sanitize_log_value "$DENY_MSG" reason)"
        # The harness that made the call. Self-reported by the hook, recorded for audit only, never an authorization
        # input. Restricted to a safe charset so a hostile value cannot forge another field in the line.
        AUDIT_FRAMEWORK="$(printf '%s' "${APORT_HOOK_FRAMEWORK:-}" | LC_ALL=C tr -cd 'A-Za-z0-9._-' | head -c 40)"
        AUDIT_LINE="[$(date -u +%Y-%m-%d\ %H:%M:%S)] tool=$TOOL_NAME${AUDIT_FRAMEWORK:+ framework=$AUDIT_FRAMEWORK} decision_id=$DECISION_ID allow=$ALLOW policy=$POLICY_ID mode=api enforcement=$(aport_hook_enforcement_mode)${REPOSITORY_KEY:+ correlation=$REPOSITORY_KEY} code=$DENY_CODE"
        [ -n "$DENY_MSG" ] && [[ "$POLICY_ID" != system.command.execute.* && "$POLICY_ID" != code.repository.merge.* ]] && AUDIT_LINE="${AUDIT_LINE} reason=\"$DENY_MSG\""
        AUDIT_STATUS=0
        aport_hook_append_audit_line "$AUDIT_LOG" "$AUDIT_LINE" || AUDIT_STATUS=$?
        if [ "$AUDIT_STATUS" -ne 0 ]; then
            if [ "$AUDIT_STATUS" -eq 127 ]; then
                AUDIT_CODE="oap.missing_dependency"
                AUDIT_MSG="No safe audit writer runtime is available; install python3 so APort can append audit entries without following symlinks."
            else
                AUDIT_CODE="oap.audit_unavailable"
                AUDIT_MSG="APort could not safely append the configured audit log; check the audit path is a writable regular file and not a symlink or hard link."
            fi
            aport_hook_write_audit_unavailable_decision "$DECISION_FILE" "$AUDIT_CODE" "$AUDIT_MSG" "hook.audit"
            echo "APort deny (${AUDIT_CODE}): ${AUDIT_MSG}" >&2
            exit 1
        fi
    fi

    if [ "$EXIT_CODE" -ne 0 ] || [[ "$POLICY_ID" != system.command.execute.* ]] \
        || { [ -z "$REPOSITORY_CONTEXT" ] && [ -z "$REPOSITORY_ERROR" ]; }; then
        break
    fi
    TOOL_NAME=git.create_pr
    POLICY_ID=code.repository.merge.v1
    CONTEXT_JSON="$REPOSITORY_CONTEXT"
    rm -f "$DECISION_FILE"
done

# Surface the deny reason on stderr so the caller hook can include it in the
# user-facing message. Without this, hooks that captured stderr saw nothing
# meaningful when the API denied the action.
if [ "$EXIT_CODE" -ne 0 ] && [ -f "$DECISION_FILE" ]; then
    REASON_MSG=$(jq -r '.reasons[0].message // empty' "$DECISION_FILE" 2> /dev/null)
    REASON_CODE=$(jq -r '.reasons[0].code // empty' "$DECISION_FILE" 2> /dev/null)
    if [ -n "$REASON_MSG" ] || [ -n "$REASON_CODE" ]; then
        echo "APort deny ($(sanitize_log_value "${REASON_CODE:-unknown}" code)): $(sanitize_log_value "${REASON_MSG:-no message}" reason)" >&2
    fi
fi

exit $EXIT_CODE
