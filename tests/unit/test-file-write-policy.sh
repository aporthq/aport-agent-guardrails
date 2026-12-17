#!/bin/bash
# Test file write policy evaluation (data.file.write.v1)

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TEST_NAME="file-write-policy"

echo "🧪 Testing: $TEST_NAME"
echo "================================"

# Setup. Keep the hook's append-only audit target separate from captured stdout;
# pointing both at one file correctly fails closed as an unsafe concurrent writer.
TEST_DIR="$(mktemp -d /tmp/aport-file-write-policy.XXXXXX)"
PASSPORT_FILE="$TEST_DIR/passport.json"
DECISION_FILE="$TEST_DIR/decision.json"
AUDIT_LOG="$TEST_DIR/audit.log"
OUTPUT_FILE="$TEST_DIR/output.json"
trap 'rm -rf "$TEST_DIR"' EXIT
export OPENCLAW_PASSPORT_FILE="$PASSPORT_FILE"
export OPENCLAW_DECISION_FILE="$DECISION_FILE"
export OPENCLAW_AUDIT_LOG="$AUDIT_LOG"

# Create test passport with file write capability
cat > "$PASSPORT_FILE" << 'EOF'
{
  "spec_version": "oap/1.0",
  "passport_id": "ap_test_file_write",
  "owner_id": "org_test",
  "owner_type": "organization",
  "kind": "agent",
  "status": "active",
  "assurance_level": "L0",
  "never_expires": true,
  "capabilities": [
    {"id": "data.file.write"}
  ],
  "limits": {
    "data.file.write": {
      "allowed_paths": ["/tmp/"],
      "blocked_paths": ["/etc/", "/bin/", "/usr/bin/", "/System/"],
      "allowed_extensions": [".txt", ".md", ".json", ".log"]
    }
  }
}
EOF

# Test 1: Allowed path and extension
echo
echo "Test 1: Allow write to /tmp/test.txt"
"$SCRIPT_DIR/bin/aport-guardrail-bash.sh" write '{"file_path":"/tmp/test.txt","content_length":100}' > "$OUTPUT_FILE" 2>&1
ALLOW=$(jq -r '.allow' "$DECISION_FILE")
if [ "$ALLOW" = "true" ]; then
    echo "✅ PASS: Allowed /tmp/test.txt"
else
    echo "❌ FAIL: Should allow /tmp/test.txt"
    cat "$DECISION_FILE" "$OUTPUT_FILE"
    exit 1
fi

# Test 2: Denied path (system directory)
echo
echo "Test 2: Deny write to /etc/hosts"
if "$SCRIPT_DIR/bin/aport-guardrail-bash.sh" write '{"file_path":"/etc/hosts"}' > "$OUTPUT_FILE" 2>&1; then
    ALLOW=$(jq -r '.allow' "$DECISION_FILE")
    if [ "$ALLOW" = "false" ]; then
        echo "✅ PASS: Denied /etc/hosts"
    else
        echo "❌ FAIL: Should deny /etc/hosts"
        cat "$DECISION_FILE" "$OUTPUT_FILE"
        exit 1
    fi
else
    echo "✅ PASS: Denied /etc/hosts (exit code 1)"
fi

# Test 3: Denied path (/bin directory)
echo
echo "Test 3: Deny write to /bin/malicious"
if "$SCRIPT_DIR/bin/aport-guardrail-bash.sh" write '{"file_path":"/bin/malicious"}' > "$OUTPUT_FILE" 2>&1; then
    ALLOW=$(jq -r '.allow' "$DECISION_FILE")
    if [ "$ALLOW" = "false" ]; then
        echo "✅ PASS: Denied /bin/malicious"
    else
        echo "❌ FAIL: Should deny /bin/malicious"
        cat "$DECISION_FILE" "$OUTPUT_FILE"
        exit 1
    fi
else
    echo "✅ PASS: Denied /bin/malicious (exit code 1)"
fi

# Test 4: Denied extension
echo
echo "Test 4: Deny write to /tmp/script.sh (disallowed extension)"
if "$SCRIPT_DIR/bin/aport-guardrail-bash.sh" write '{"file_path":"/tmp/script.sh"}' > "$OUTPUT_FILE" 2>&1; then
    ALLOW=$(jq -r '.allow' "$DECISION_FILE")
    if [ "$ALLOW" = "false" ]; then
        echo "✅ PASS: Denied .sh extension"
    else
        echo "❌ FAIL: Should deny .sh extension"
        cat "$DECISION_FILE" "$OUTPUT_FILE"
        exit 1
    fi
else
    echo "✅ PASS: Denied .sh extension (exit code 1)"
fi

# Test 5: Allowed path with allowed extension
echo
echo "Test 5: Allow write to a nested temporary project path"
"$SCRIPT_DIR/bin/aport-guardrail-bash.sh" write "{\"file_path\":\"$TEST_DIR/project/notes.md\"}" > "$OUTPUT_FILE" 2>&1
ALLOW=$(jq -r '.allow' "$DECISION_FILE")
if [ "$ALLOW" = "true" ]; then
    echo "✅ PASS: Allowed project .md file"
else
    echo "❌ FAIL: Should allow project .md file"
    cat "$DECISION_FILE" "$OUTPUT_FILE"
    exit 1
fi

echo
echo "================================"
echo "✅ All file write tests passed!"
echo
