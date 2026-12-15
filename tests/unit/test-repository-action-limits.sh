#!/usr/bin/env bash

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/aport-repository-test.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
export APORT_CLAUDE_CODE_CONFIG_DIR="$scratch"
mkdir -p "$scratch/aport"
passport="$scratch/aport/passport.json"
mode="$scratch/aport/guardrail-mode.env"
audit="$scratch/aport/audit.log"
payload='{"tool_name":"Bash","tool_use_id":"test-call-1","tool_input":{"command":"gh pr create --repo example/repro --title Readme --body private-marker"}}'

jq '.limits["system.command.execute"].allowed_commands += ["gh","printf"]
    | .limits["code.repository.merge"].max_prs_per_day = 0' \
    "$root/tests/fixtures/passport.oap-v1.json" > "$passport"

implicit="$payload"
payload="$(jq -c '.tool_input.command += " --head feature"' <<< "$implicit")"
alias_payload="$(jq -c '.tool_input.command |= sub("pr create"; "pr new")' <<< "$payload")"
for enforcement in enforce warn; do
    printf 'APORT_GUARDRAIL_MODE=local\nAPORT_ENFORCEMENT=%s\n' "$enforcement" > "$mode"
    for request in "$payload" "$alias_payload"; do
        output="$(printf '%s' "$request" | bash "$root/bin/aport-claude-code-hook.sh")"
        if ! jq -e '.hookSpecificOutput.permissionDecision == "deny" and
            (.hookSpecificOutput.permissionDecisionReason | contains("oap.unsupported_limit"))' <<< "$output" > /dev/null; then
            echo "FAIL: repository quota denial survives $enforcement"
            exit 1
        fi
        if ! tail -n 2 "$audit" | grep -q 'allow=true policy=system.command.execute.v1'; then
            echo "FAIL: shell policy was evaluated before typed repository policy"
            exit 1
        fi
        if ! tail -n 1 "$audit" | grep -q 'tool=git.create_pr .*allow=false policy=code.repository.merge.v1 .*code=oap.unsupported_limit'; then
            echo "FAIL: explicit PR mutation was routed to the repository evaluator"
            exit 1
        fi
    done
done

if grep -q 'private-marker' "$audit" "$scratch/aport/session-decisions.jsonl"; then
    echo "FAIL: repository prose leaked to audit"
    exit 1
fi

printf 'APORT_GUARDRAIL_MODE=local\nAPORT_ENFORCEMENT=enforce\n' > "$mode"
output="$(printf '%s' '{"tool_name":"Bash","tool_input":{"command":"printf %s '\''gh pr create --repo example/repro'\''"}}' | bash "$root/bin/aport-claude-code-hook.sh")"
test -z "$output"
echo "PASS: real Claude shell payload, typed routing, local zero quota, warn denial and quoted prose"

cp "$passport" "$scratch/with-quota.json"
jq 'del(.limits["code.repository.merge"].max_prs_per_day, .limits["code.repository.merge"].max_pr_size_kb)
    | .limits["code.repository.merge"].allowed_base_branches = ["main"]' \
    "$scratch/with-quota.json" > "$passport"
head_only="$(jq -c '.tool_input.command += " --head main"' <<< "$implicit")"
output="$(printf '%s' "$head_only" | bash "$root/bin/aport-claude-code-hook.sh")"
jq -e '.hookSpecificOutput.permissionDecision == "deny" and
    (.hookSpecificOutput.permissionDecisionReason | contains("oap.missing_required_context"))' <<< "$output" > /dev/null || {
    echo "FAIL: shell head branch cannot satisfy a restrictive base policy"
    exit 1
}
git init -q -b work-branch "$scratch/checkout"
jq '.limits.daily_repo_pushes = 0' "$passport" > "$scratch/push.json"
mv "$scratch/push.json" "$passport"
for verb in create new; do
    request="$(jq -c --arg cwd "$scratch/checkout" --arg verb "$verb" '
        .cwd = $cwd | .tool_input.command |= (sub("pr create"; "pr " + $verb) + " --base main")
    ' <<< "$implicit")"
    for enforcement in enforce warn; do
        printf 'APORT_GUARDRAIL_MODE=local\nAPORT_ENFORCEMENT=%s\n' "$enforcement" > "$mode"
        output="$(printf '%s' "$request" | bash "$root/bin/aport-claude-code-hook.sh")"
        jq -e '.hookSpecificOutput.permissionDecision == "deny" and
            (.hookSpecificOutput.permissionDecisionReason | contains("oap.missing_required_context"))' <<< "$output" > /dev/null || {
            echo "FAIL: gh pr $verb without --head can push in $enforcement"
            exit 1
        }
    done
done
printf 'APORT_GUARDRAIL_MODE=local\nAPORT_ENFORCEMENT=enforce\n' > "$mode"
explicit="$(jq -c '.tool_input.command += " -H feature"' <<< "$request")"
output="$(printf '%s' "$explicit" | bash "$root/bin/aport-claude-code-hook.sh")"
test -z "$output"
echo "PASS: implicit pushes blocked even with known HEAD, explicit -H allowed"
mv "$scratch/with-quota.json" "$passport"

cat > "$scratch/transport.cjs" << 'JS'
const fs = require("node:fs");
globalThis.fetch = async (url, options) => {
    const policy = new URL(url).pathname.split("/").pop();
    const context = JSON.parse(options.body).context;
    fs.appendFileSync(process.env.REPOSITORY_REQUESTS, JSON.stringify({
        policy,
        ...(policy === "code.repository.merge.v1" ? {context} : {}),
    }) + "\n");
    if (policy === "code.repository.merge.v1" && process.env.TEST_REPOSITORY_API === "unavailable") {
        throw new Error("Test transport unavailable");
    }
    const legacy = policy === "code.repository.merge.v1" && process.env.TEST_REPOSITORY_API === "legacy";
    const allow = legacy || policy !== "code.repository.merge.v1" || process.env.TEST_REPOSITORY_API === "allow";
    return new Response(JSON.stringify({
        decision_id: "test-" + policy,
        policy_id: legacy ? "system.command.execute.v1" : policy,
        allow,
        reasons: [{code: allow ? "oap.allowed" : "oap.limit_exceeded", message: "Test decision"}],
    }));
};
JS

printf 'APORT_GUARDRAIL_MODE=api\nAPORT_ENFORCEMENT=enforce\n' > "$mode"
export NODE_OPTIONS="--require=$scratch/transport.cjs"
export REPOSITORY_REQUESTS="$scratch/requests.jsonl"
output="$(printf '%s' "$implicit" | TEST_REPOSITORY_API=allow bash "$root/bin/aport-claude-code-hook.sh")"
jq -e '.hookSpecificOutput.permissionDecision == "deny"' <<< "$output" > /dev/null
jq -es 'map(.policy) == ["system.command.execute.v1"]' "$REPOSITORY_REQUESTS" > /dev/null
: > "$REPOSITORY_REQUESTS"
payload="$(jq -c '.tool_input.command += " --base main"' <<< "$payload")"
for response in allow deny unavailable legacy; do
    output="$(printf '%s' "$payload" | TEST_REPOSITORY_API="$response" bash "$root/bin/aport-claude-code-hook.sh")"
    if [ "$response" = allow ]; then
        if [ -n "$output" ]; then
            echo "FAIL: hosted repository allow did not allow the shell call" >&2
            printf '%s\n' "$output" >&2
            exit 1
        fi
    else
        jq -e '.hookSpecificOutput.permissionDecision == "deny"' <<< "$output" > /dev/null || {
            echo "FAIL: hosted $response did not deny the shell call" >&2
            exit 1
        }
    fi
done
second_payload="$(jq -c '.tool_use_id = "test-call-2" | .tool_input.command |= sub("pr create"; "pr new")' <<< "$payload")"
output="$(printf '%s' "$second_payload" | TEST_REPOSITORY_API=allow bash "$root/bin/aport-claude-code-hook.sh")"
if [ -n "$output" ]; then
    echo "FAIL: hosted allow for a distinct operation did not allow the shell call" >&2
    printf '%s\n' "$output" >&2
    exit 1
fi
jq -es '
    ([.[].policy] == ([range(5) | "system.command.execute.v1", "code.repository.merge.v1"]))
    and ([.[] | .context? | select(. != null)] as $repo
        | all($repo[]; (. | keys) == ["action", "base_branch", "branch", "idempotency_key", "repository"])
          and all($repo[]; .repository == "example/repro" and .action == "pr.create" and .base_branch == "main" and .branch == "feature")
          and ([$repo[0:4][].idempotency_key] | unique | length == 1)
          and $repo[0].idempotency_key != $repo[4].idempotency_key)
' "$REPOSITORY_REQUESTS" > /dev/null || {
    echo "FAIL: hosted policy sequence, repository evidence or per-operation identity"
    exit 1
}

echo "PASS: hosted adapter allow, deny, unavailable, retry and distinct operation"

export APORT_CONFIG_DIR="$scratch"
export APORT_PASSPORT_FILE="$passport"
export APORT_DECISION_FILE="$scratch/aport/direct-decision.json"
unset NODE_OPTIONS
for scenario in 'git.merge pr.merge max_merges_per_day' 'git.merge pr.merge requires_review' 'git.push repo.push daily_repo_pushes'; do
    read -r tool action key <<< "$scenario"
    jq --arg key "$key" '.capabilities += [{id:"repo.push"}]
        | .limits[$key] = (if $key == "requires_review" then true else 0 end)
        | .limits["code.repository.merge"].require_review = false' \
        "$root/tests/fixtures/passport.oap-v1.json" > "$passport"
    if bash "$root/bin/aport-guardrail-bash.sh" "$tool" \
        "$(jq -cn --arg action "$action" '{action:$action,repository:"example/repro",branch:"main"}')"; then
        echo "FAIL: typed $tool allowed a configured $key"
        exit 1
    fi
    jq -e --arg key "$key" '.policy_id == "code.repository.merge.v1" and
        .reasons[0].code == "oap.unsupported_limit" and (.reasons[0].message | contains($key))' \
        "$APORT_DECISION_FILE" > /dev/null
    node --input-type=module - "$root/extensions/openclaw-aport/local-evaluator.js" "$passport" "$tool" "$action" "$key" << 'JS'
import assert from "node:assert/strict";
import {pathToFileURL} from "node:url";
const [modulePath, passportFile, toolName, action, key] = process.argv.slice(2);
const {evaluateLocalDecision} = await import(pathToFileURL(modulePath));
const decision = evaluateLocalDecision({
    passportFile,
    toolName,
    policyName: "code.repository.merge.v1",
    context: {action, repository: "example/repro", branch: "main"},
});
assert.equal(decision.allow, false, `OpenClaw allowed ${key}`);
assert.equal(decision.reasons[0].code, "oap.unsupported_limit");
assert.ok(decision.reasons[0].message.includes(key));
JS
done
echo "PASS: typed merge and push reject legacy root quota and review limits"

jq -cn --arg command 'gh -R example/repro pr create --base=main --head=feature --title "literal ; (.)"' '{command:$command}' \
    | python3 "$root/bin/lib/repository-command.py" \
    | jq -e '.repository == "example/repro" and .base_branch == "main" and .branch == "feature"' > /dev/null

for command in "gh pr create --head feature --repo example/repro -R other/repro" \
    'gh pr create --head feature --repo example/repro --body "$(other)"' \
    "gh pr create --head feature --repo example/repro && other"; do
    jq -cn --arg cmd "$command" '{command:$cmd}' | python3 "$root/bin/lib/repository-command.py" \
        | jq -e 'has("error")' > /dev/null
done
echo "PASS: explicit repository flags and ambiguous forms"
