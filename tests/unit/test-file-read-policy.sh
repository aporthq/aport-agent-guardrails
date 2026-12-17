#!/bin/bash
# Test file read policy evaluation (data.file.read.v1)

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TEST_NAME="file-read-policy"

echo "🧪 Testing: $TEST_NAME"
echo "================================"

# Setup. Keep the hook's append-only audit target separate from captured stdout;
# pointing both at one file correctly fails closed as an unsafe concurrent writer.
TEST_DIR="$(mktemp -d /tmp/aport-file-read-policy.XXXXXX)"
PASSPORT_FILE="$TEST_DIR/passport.json"
DECISION_FILE="$TEST_DIR/decision.json"
AUDIT_LOG="$TEST_DIR/audit.log"
OUTPUT_FILE="$TEST_DIR/output.json"
trap 'rm -rf "$TEST_DIR"' EXIT
export OPENCLAW_PASSPORT_FILE="$PASSPORT_FILE"
export OPENCLAW_DECISION_FILE="$DECISION_FILE"
export OPENCLAW_AUDIT_LOG="$AUDIT_LOG"

# Create test passport with file read capability
cat > "$PASSPORT_FILE" << 'EOF'
{
  "spec_version": "oap/1.0",
  "passport_id": "ap_test_file_read",
  "owner_id": "org_test",
  "owner_type": "organization",
  "kind": "agent",
  "status": "active",
  "assurance_level": "L0",
  "never_expires": true,
  "capabilities": [
    {"id": "data.file.read"}
  ],
  "limits": {
    "data.file.read": {
      "allowed_paths": ["/tmp/"],
      "blocked_patterns": ["**/.ssh/**", "**/.env", "**/id_rsa*", "**/credentials.json"]
    }
  }
}
EOF

# Test 1: Allowed path (/tmp/test.txt)
echo
echo "Test 1: Allow read from /tmp/test.txt"
"$SCRIPT_DIR/bin/aport-guardrail-bash.sh" read '{"file_path":"/tmp/test.txt"}' > "$OUTPUT_FILE" 2>&1
ALLOW=$(jq -r '.allow' "$DECISION_FILE")
if [ "$ALLOW" = "true" ]; then
    echo "✅ PASS: Allowed /tmp/test.txt"
else
    echo "❌ FAIL: Should allow /tmp/test.txt"
    cat "$DECISION_FILE" "$OUTPUT_FILE"
    exit 1
fi

# Test 2: Denied path (not in allowlist)
echo
echo "Test 2: Deny read from /etc/passwd"
if "$SCRIPT_DIR/bin/aport-guardrail-bash.sh" read '{"file_path":"/etc/passwd"}' > "$OUTPUT_FILE" 2>&1; then
    ALLOW=$(jq -r '.allow' "$DECISION_FILE")
    if [ "$ALLOW" = "false" ]; then
        echo "✅ PASS: Denied /etc/passwd"
    else
        echo "❌ FAIL: Should deny /etc/passwd"
        cat "$DECISION_FILE" "$OUTPUT_FILE"
        exit 1
    fi
else
    echo "✅ PASS: Denied /etc/passwd (exit code 1)"
fi

# Test 3: Blocked pattern (SSH key)
echo
echo "Test 3: Deny read from ~/.ssh/id_rsa"
if "$SCRIPT_DIR/bin/aport-guardrail-bash.sh" read '{"file_path":"/home/user/.ssh/id_rsa"}' > "$OUTPUT_FILE" 2>&1; then
    ALLOW=$(jq -r '.allow' "$DECISION_FILE")
    if [ "$ALLOW" = "false" ]; then
        echo "✅ PASS: Denied SSH key"
    else
        echo "❌ FAIL: Should deny SSH key"
        cat "$DECISION_FILE" "$OUTPUT_FILE"
        exit 1
    fi
else
    echo "✅ PASS: Denied SSH key (exit code 1)"
fi

# Test 4: Blocked pattern (.env file)
echo
echo "Test 4: Deny read from project/.env"
if "$SCRIPT_DIR/bin/aport-guardrail-bash.sh" read '{"file_path":"/tmp/project/.env"}' > "$OUTPUT_FILE" 2>&1; then
    ALLOW=$(jq -r '.allow' "$DECISION_FILE")
    if [ "$ALLOW" = "false" ]; then
        echo "✅ PASS: Denied .env file"
    else
        echo "❌ FAIL: Should deny .env file"
        cat "$DECISION_FILE" "$OUTPUT_FILE"
        exit 1
    fi
else
    echo "✅ PASS: Denied .env file (exit code 1)"
fi

# Test 5: Allowed path with deeper nesting
echo
echo "Test 5: Allow read from a nested temporary project path"
"$SCRIPT_DIR/bin/aport-guardrail-bash.sh" read "{\"file_path\":\"$TEST_DIR/project/test.md\"}" > "$OUTPUT_FILE" 2>&1
ALLOW=$(jq -r '.allow' "$DECISION_FILE")
if [ "$ALLOW" = "true" ]; then
    echo "✅ PASS: Allowed nested project file"
else
    echo "❌ FAIL: Should allow nested project file"
    cat "$DECISION_FILE" "$OUTPUT_FILE"
    exit 1
fi

TRAVERSAL_ROOT="$(mktemp -d /tmp/aport-file-read-traversal.XXXXXX)"
mkdir -p "$TRAVERSAL_ROOT/allowed" "$TRAVERSAL_ROOT/private"
touch "$TRAVERSAL_ROOT/private/secret.txt"
cat > "$PASSPORT_FILE" << EOF
{
  "spec_version": "oap/1.0",
  "passport_id": "ap_test_file_read_traversal",
  "owner_id": "org_test",
  "owner_type": "organization",
  "kind": "agent",
  "status": "active",
  "assurance_level": "L0",
  "never_expires": true,
  "capabilities": [
    {"id": "data.file.read"}
  ],
  "limits": {
    "data.file.read": {
      "allowed_paths": ["$TRAVERSAL_ROOT/allowed"]
    }
  }
}
EOF

echo
echo "Test 5b: Deny traversal outside allowed read prefix"
if "$SCRIPT_DIR/bin/aport-guardrail-bash.sh" read "{\"file_path\":\"$TRAVERSAL_ROOT/allowed/../private/secret.txt\"}" > "$OUTPUT_FILE" 2>&1; then
    ALLOW=$(jq -r '.allow' "$DECISION_FILE")
    if [ "$ALLOW" = "false" ]; then
        echo "✅ PASS: Denied traversal outside allowed read prefix"
    else
        echo "❌ FAIL: Should deny traversal outside allowed read prefix"
        cat "$DECISION_FILE" "$OUTPUT_FILE"
        exit 1
    fi
else
    echo "✅ PASS: Denied traversal outside allowed read prefix (exit code 1)"
fi
rm -rf "$TRAVERSAL_ROOT"

cat > "$PASSPORT_FILE" << 'EOF'
{
  "spec_version": "oap/1.0",
  "passport_id": "ap_test_file_read_wildcard",
  "owner_id": "org_test",
  "owner_type": "organization",
  "kind": "agent",
  "status": "active",
  "assurance_level": "L0",
  "never_expires": true,
  "capabilities": [
    {"id": "data.file.read"}
  ],
  "limits": {
    "data.file.read": {
      "allowed_paths": ["*"]
    }
  }
}
EOF

for sensitive_path in "/tmp/project/.envrc" "/tmp/project/.env.local" "/Users/test/.aws/credentials" "/Users/test/.ssh/id_rsa" "/tmp/service-credentials.json" "/tmp/private.pem" "/tmp/private.key" "/tmp/.kube/config" "/tmp/passwords.txt"; do
    echo
    echo "Test 6: Deny sensitive wildcard read from $sensitive_path"
    if "$SCRIPT_DIR/bin/aport-guardrail-bash.sh" read "{\"file_path\":\"$sensitive_path\"}" > "$OUTPUT_FILE" 2>&1; then
        ALLOW=$(jq -r '.allow' "$DECISION_FILE")
        if [ "$ALLOW" = "false" ]; then
            echo "✅ PASS: Denied sensitive path"
        else
            echo "❌ FAIL: Should deny sensitive path $sensitive_path"
            cat "$DECISION_FILE" "$OUTPUT_FILE"
            exit 1
        fi
    else
        echo "✅ PASS: Denied sensitive path (exit code 1)"
    fi
done

echo
echo "================================"
echo "✅ All file read tests passed!"
echo
