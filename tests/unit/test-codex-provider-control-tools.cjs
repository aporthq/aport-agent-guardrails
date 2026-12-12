const assert = require('node:assert/strict');
const { mkdtempSync, mkdirSync, copyFileSync, writeFileSync, existsSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { test } = require('node:test');

const root = path.resolve(__dirname, '../..');

function withHook(run) {
  const dir = mkdtempSync(path.join(tmpdir(), 'aport-provider-controls-'));
  const aport = path.join(dir, 'aport');
  mkdirSync(aport);
  copyFileSync(path.join(root, 'tests/fixtures/passport.oap-v1.json'), path.join(aport, 'passport.json'));
  writeFileSync(path.join(aport, 'guardrail-mode.env'), 'APORT_GUARDRAIL_MODE=local\n');
  const env = { ...process.env, APORT_CODEX_CONFIG_DIR: dir, OPENCLAW_CONFIG_DIR: dir,
    OPENCLAW_PASSPORT_FILE: path.join(aport, 'passport.json'),
    OPENCLAW_DECISION_FILE: path.join(aport, 'decision.json'),
    OPENCLAW_AUDIT_LOG: path.join(aport, 'audit.log'), APORT_CODEX_TOOL_FALLBACK: 'off',
    APORT_ENFORCEMENT_MODE: 'enforce' };
  const invoke = (name, args, mode = 'enforce') => {
    const result = spawnSync('bash', [path.join(root, 'bin/aport-codex-hook.sh')], {
      env: { ...env, APORT_ENFORCEMENT_MODE: mode }, encoding: 'utf8', timeout: 20000,
      input: JSON.stringify({ hook_event_name: 'PreToolUse', tool_name: name, tool_input: args }),
    });
    assert.equal(result.error, undefined, `${name}: hook must execute`);
    assert.equal(result.status, 0, `${name}: hook must return structured output: ${result.stderr}`);
    assert.ok(result.stdout.trim(), `${name}: hook must produce a response`);
    return JSON.parse(result.stdout);
  };
  try { run(invoke, aport); } finally { rmSync(dir, { recursive: true, force: true }); }
}

// Shapes reviewed against upstream d8aeba040a06d9853b88ad116496c49d00b79d62.
const controls = [
  ['environment_info', { environment_id: 'local' }],
  ['list_agent_models', {}],
  ['message_user.request_user_input', { questions: [{ id: 'choice', header: 'Continue', question: 'Continue?', options: [{ label: 'Yes', description: 'Continue.' }, { label: 'No', description: 'Stop.' }] }] }],
  ['permissions.request_permissions', { reason: 'Read project files', permissions: { file_system: { read: ['/tmp/project'] } } }],
];

for (const [name, args] of controls) {
  test(`Codex ${name} reaches the real hook as provider control metadata`, () => withHook((invoke, aport) => {
    for (const mode of ['enforce', 'warn', 'observe']) assert.deepEqual(invoke(name, args, mode), {});
    assert.equal(existsSync(path.join(aport, 'session-decisions.jsonl')), false, 'control metadata must not create an authorization receipt');
  }));
}

for (const name of ['permissions.grant_permissions', 'message_user.send_email', 'environment_info_write', 'list_agent_models_delete']) {
  test(`Codex unreviewed neighbor ${name} still fails closed`, () => withHook((invoke) => {
    const response = invoke(name, {});
    assert.equal(response.hookSpecificOutput.permissionDecision, 'deny');
    assert.match(response.hookSpecificOutput.permissionDecisionReason, /oap\.unknown_tool/);
  }));
}

test('a permission prompt does not authorize a later protected command', () => withHook((invoke) => {
  assert.deepEqual(invoke('permissions.request_permissions', controls[3][1]), {});
  const response = invoke('Bash', { command: 'sudo ls' });
  assert.equal(response.hookSpecificOutput.permissionDecision, 'deny');
  assert.match(response.hookSpecificOutput.permissionDecisionReason, /oap\.(command_not_allowed|blocked_command)/);
}));
