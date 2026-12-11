const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const repo = path.resolve(__dirname, '../..');
const suite = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'aport-enterprise-recovery-')));
const dist = path.join(suite, 'dist');
const build = spawnSync('bash', ['scripts/bundle-enterprise-scripts.sh'], {
  cwd: repo, env: { ...process.env, APORT_BUNDLE_DIST_DIR: dist }, encoding: 'utf8',
});
assert.equal(build.status, 0, build.stderr || build.stdout);
test.after(() => fs.rmSync(suite, { recursive: true, force: true }));

function fixture(entry, mode) {
  const root = fs.mkdtempSync(path.join(suite, 'case-'));
  const home = path.join(root, 'home');
  const state = path.join(root, 'state');
  const bin = path.join(root, 'bin');
  const runtime = path.join(home, '.openclaw/aport/guardrail-mode.env');
  const native = path.join(home, '.openclaw/openclaw.json');
  const calls = path.join(root, 'calls');
  const fault = path.join(root, 'state-write-fault.cjs');
  for (const dir of [path.dirname(runtime), state, bin]) fs.mkdirSync(dir, { recursive: true });
  if (mode !== 'fresh') {
    fs.writeFileSync(path.join(state, 'state.env'), 'APORT_AGENT_ID="ap_recovery_fixture"\nAPORT_RUNTIME_API_KEY="runtime_fixture"\n' +
      (mode === 'legacy' ? '' : `APORT_ENFORCEMENT_MODE="${mode}"\n`), { mode: 0o600 });
    fs.writeFileSync(runtime, `APORT_ENFORCEMENT_MODE='${mode === 'legacy' ? 'enforce' : mode}'\n`);
  }
  fs.writeFileSync(native, JSON.stringify({ plugins: { entries: { 'openclaw-aport': { config: { enforcementMode: mode === 'legacy' ? 'enforce' : mode } } } } }));
  // Model the external installer's observable partial effect, rather than
  // returning a failure before it touches the native configuration.
  fs.writeFileSync(path.join(bin, 'npx'), `#!${process.execPath}\n` + String.raw`
const fs = require('node:fs'), path = require('node:path');
const p = path.join(process.env.HOME, '.openclaw/openclaw.json');
const value = JSON.parse(fs.readFileSync(p, 'utf8'));
value.plugins.entries['openclaw-aport'].config.enforcementMode = process.env.APORT_ENFORCEMENT_MODE;
fs.writeFileSync(p, JSON.stringify(value));
fs.appendFileSync(process.env.APORT_TEST_CALLS, 'npx:' + process.env.APORT_ENFORCEMENT_MODE + '\n');
if (process.env.APORT_TEST_BLOCK_RUNTIME === '1') {
  const runtime = path.join(process.env.HOME, '.openclaw/aport/guardrail-mode.env');
  fs.unlinkSync(runtime);
  fs.mkdirSync(runtime);
}
process.exit(process.env.APORT_TEST_PARTIAL_FAILURE === '1' ? 42 : 0);
`, { mode: 0o700 });
  fs.writeFileSync(path.join(bin, 'curl'), `#!${process.execPath}\n` + String.raw`
const fs = require('node:fs'), args = process.argv.slice(2).join(' ');
fs.appendFileSync(process.env.APORT_TEST_CALLS, 'curl\n');
console.log(JSON.stringify(args.includes('/api/check-instance?') ? {exists: true, instance_id: 'ap_recovery_fixture'} : {key: 'runtime_fixture'}));
`, { mode: 0o700 });
  fs.writeFileSync(fault, String.raw`
const fs = require('node:fs'), original = fs.writeFileSync;
fs.writeFileSync = function(descriptor, data, ...args) {
  const body = String(data), phase = process.env.APORT_TEST_STATE_WRITE_FAILURE;
  if (typeof descriptor === 'number' && body.startsWith('APORT_AGENT_ID=') &&
      (phase === 'pending' ? body.includes('APORT_INSTALLATION_PENDING=') : phase === 'completed' && !body.includes('APORT_INSTALLATION_PENDING='))) {
    fs.writeSync(descriptor, body.split('\n').slice(0, 2).join('\n') + '\n');
    throw Object.assign(new Error('simulated bounded state write failure'), { code: 'ENOSPC' });
  }
  return original.call(this, descriptor, data, ...args);
};
`);
  const env = {
    ...process.env, PATH: bin + path.delimiter + process.env.PATH,
    APORT_SKIP_USER_SWITCH: '1', APORT_TARGET_USER: 'testuser', APORT_TARGET_HOME: home,
    APORT_STATE_DIR: state, APORT_DEVICE_ID: 'recovery-fixture',
    APORT_API_KEY: 'apk_enrollment_fixture', APORT_TEMPLATE_ID: 'ap_template_fixture',
    APORT_FRAMEWORK: 'openclaw', DISABLE_DEVICE_INFO: '1', APORT_TEST_CALLS: calls,
  };
  for (const key of ['APORT_STATE_FILE', 'APORT_DEVICE_COMMAND', 'APORT_ENFORCEMENT_MODE', 'APORT_ENFORCEMENT', 'APORT_GUARDRAIL_ENFORCEMENT']) delete env[key];
  return {
    run(action, overrides = {}) {
      const name = action === 'install' ? 'deploy' : 'enforce';
      const script = entry === 'thin' ? path.join(repo, 'enterprise-scripts', `aport-device-${name}.sh`) : path.join(dist, `aport-device-${name}.bundled.sh`);
      const childEnv = { ...env, ...overrides };
      if (overrides.APORT_TEST_STATE_WRITE_FAILURE) childEnv.NODE_OPTIONS = `--require=${fault}`;
      return spawnSync('bash', [script], { cwd: repo, env: childEnv, encoding: 'utf8', timeout: 10000 });
    },
    state: () => Object.fromEntries(fs.readFileSync(path.join(state, 'state.env'), 'utf8').trim().split('\n').map(line => {
      const index = line.indexOf('='); return [line.slice(0, index), JSON.parse(line.slice(index + 1))];
    })),
    nativeMode: () => JSON.parse(fs.readFileSync(native, 'utf8')).plugins.entries['openclaw-aport'].config.enforcementMode,
    runtimeMode: () => fs.readFileSync(runtime, 'utf8').match(/^APORT_ENFORCEMENT_MODE='([^']+)'/m)?.[1],
    repairRuntimePath() { fs.rmdirSync(runtime); fs.writeFileSync(runtime, "APORT_ENFORCEMENT_MODE='warn'\n"); },
    calls: () => fs.existsSync(calls) ? fs.readFileSync(calls, 'utf8').trim().split('\n') : [],
  };
}

for (const entry of ['thin', 'bundled']) {
  for (const phase of ['pending', 'completed']) {
    test(`${entry} preserves complete state on partial ${phase} commit failure`, () => {
      const f = fixture(entry, 'warn');
      const failed = f.run('compliance', { APORT_ENFORCEMENT_MODE: 'enforce', APORT_TEST_STATE_WRITE_FAILURE: phase });
      assert.notEqual(failed.status, 0, 'partial state save must fail');
      assert.match(failed.stdout + failed.stderr, /ENOSPC/, 'bounded write fault must be reached');
      assert.equal(f.state().APORT_ENFORCEMENT_MODE, 'warn', 'partial state commit must preserve the complete previously reviewed mode');
      assert.equal(f.state().APORT_INSTALLATION_PENDING, phase === 'completed' ? '1' : undefined,
        'failed completion retains pending state; failed first save preserves the prior record');
      assert.equal(f.calls().filter(line => line.startsWith('npx:')).length, phase === 'completed' ? 1 : 0);
      const retry = f.run('compliance');
      assert.equal(retry.status, 0, retry.stdout + retry.stderr);
      assert.equal(f.nativeMode(), 'warn', 'retry restores consistent native mode');
      assert.equal(f.runtimeMode(), 'warn', 'partial state never becomes a false legacy enforce default');
      assert.equal(f.state().APORT_INSTALLATION_PENDING, undefined);
      assert.equal(f.calls().filter(line => line === 'curl').length, 0, 'existing enrollment survives failed state saves');
    });
  }
  for (const mode of ['warn', 'observe', 'legacy', 'fresh']) {
    test(`${entry} reconciles partially applied ${mode} installation before compliance success`, () => {
      const f = fixture(entry, mode);
      const prior = mode === 'fresh' ? 'warn' : mode === 'legacy' ? 'enforce' : mode;
      const requested = mode === 'fresh' ? 'warn' : prior === 'enforce' ? 'observe' : 'enforce';
      const failed = f.run(mode === 'fresh' ? 'install' : 'compliance', {
        APORT_ENFORCEMENT_MODE: requested, APORT_TEST_PARTIAL_FAILURE: '1',
      });
      assert.equal(failed.status, 42, failed.stdout + failed.stderr);
      assert.equal(f.nativeMode(), requested, 'fixture must reach the installer and change native mode before failure');
      assert.equal(f.state().APORT_ENFORCEMENT_MODE, prior, 'failed install retains previously reviewed mode');
      const enrollmentCalls = f.calls().filter(line => line === 'curl').length;
      const retried = f.run('compliance');
      assert.equal(retried.status, 0, retried.stdout + retried.stderr);
      assert.equal(f.nativeMode(), prior, 'compliance must reconcile native mode through the installer after partial failure');
      assert.equal(f.runtimeMode(), prior, 'native and shared runtime mode agree after recovery');
      assert.equal(f.state().APORT_ENFORCEMENT_MODE, prior);
      assert.equal(f.state().APORT_INSTALLATION_PENDING, undefined, 'only completed recovery clears the pending marker');
      assert.equal(f.calls().filter(line => line.startsWith('npx:')).length, 2, 'recovery cannot skip the installer');
      assert.equal(f.calls().filter(line => line === 'curl').length, enrollmentCalls, 'recovery reuses cached passport and key');
      const before = f.calls().length;
      const healthy = f.run('compliance');
      assert.equal(healthy.status, 0, healthy.stdout + healthy.stderr);
      assert.equal(f.calls().length, before, 'completed recovery returns to idempotent compliance');
    });
  }
  test(`${entry} keeps pending state across failed recovery and clears after successful reviewed retry`, () => {
    const f = fixture(entry, 'warn');
    assert.equal(f.run('compliance', { APORT_ENFORCEMENT_MODE: 'enforce', APORT_TEST_PARTIAL_FAILURE: '1' }).status, 42);
    assert.equal(f.state().APORT_INSTALLATION_PENDING, '1', 'persist incomplete installation before executing installer');
    assert.equal(f.run('compliance', { APORT_TEST_PARTIAL_FAILURE: '1' }).status, 42, 'pending recovery must call installer again');
    assert.equal(f.state().APORT_INSTALLATION_PENDING, '1', 'failed reconciliation remains pending');
    assert.equal(f.state().APORT_ENFORCEMENT_MODE, 'warn');
    const retry = f.run('compliance', { APORT_ENFORCEMENT_MODE: 'enforce' });
    assert.equal(retry.status, 0, retry.stdout + retry.stderr);
    assert.equal(f.nativeMode(), 'enforce');
    assert.equal(f.runtimeMode(), 'enforce');
    assert.equal(f.state().APORT_ENFORCEMENT_MODE, 'enforce', 'explicit successful retry commits reviewed change');
    assert.equal(f.state().APORT_INSTALLATION_PENDING, undefined);
  });
  test(`${entry} keeps pending state when shared configuration fails after native install succeeds`, () => {
    const f = fixture(entry, 'warn');
    const failed = f.run('compliance', { APORT_ENFORCEMENT_MODE: 'enforce', APORT_TEST_BLOCK_RUNTIME: '1' });
    assert.notEqual(failed.status, 0, 'shared configuration failure cannot report completion');
    assert.match(failed.stdout + failed.stderr, /Unsafe managed path type/);
    assert.equal(f.nativeMode(), 'enforce', 'installer completed its native effect');
    assert.equal(f.state().APORT_ENFORCEMENT_MODE, 'warn');
    assert.equal(f.state().APORT_INSTALLATION_PENDING, '1', 'successful installer alone cannot clear pending state');
    f.repairRuntimePath();
    const retry = f.run('compliance');
    assert.equal(retry.status, 0, retry.stdout + retry.stderr);
    assert.equal(f.nativeMode(), 'warn');
    assert.equal(f.runtimeMode(), 'warn');
    assert.equal(f.state().APORT_INSTALLATION_PENDING, undefined);
  });
}
