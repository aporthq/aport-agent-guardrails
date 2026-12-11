#!/usr/bin/env node
/**
 * Cross-platform APort device installer core (macOS, Linux, Windows).
 * Used by aport-device-deploy/enforce/uninstall (.sh / .ps1) and release bundles.
 *
 * Commands: install | enforce | uninstall
 * Configuration: environment variables (see enterprise-scripts/README.md).
 */

import { spawnSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const COMMAND = process.env.APORT_DEVICE_COMMAND || process.argv[2] || 'install';

function log(msg) {
  console.log(`[aport-device] ${msg}`);
}

function die(msg) {
  log(`ERROR: ${msg}`);
  process.exit(1);
}

function requireCmd(name) {
  let ok = false;
  if (isWin()) {
    ok = spawnSync('where', [name], { stdio: 'ignore', shell: true }).status === 0;
  } else {
    // Use bash: POSIX `command` is a shell builtin (spawnSync('command', …) fails on Linux CI).
    ok =
      spawnSync('bash', ['-c', `command -v ${JSON.stringify(name)}`], {
        stdio: 'ignore',
      }).status === 0;
    if (!ok) {
      ok = spawnSync('which', [name], { stdio: 'ignore' }).status === 0;
    }
  }
  if (!ok) die(`${name} is required`);
}

function isWin() {
  return process.platform === 'win32';
}

function isTruthy(v) {
  return /^(1|true|yes|y|on)$/i.test(String(v || '').trim());
}

/** Prevent command/path injection via APORT_TARGET_USER and passport IDs. */
function assertSafeUsername(user) {
  if (!/^[a-zA-Z0-9._-]+$/.test(user)) {
    die('APORT_TARGET_USER must contain only letters, numbers, dot, underscore, and hyphen');
  }
}

function isSafeAportPassportId(id) {
  return /^(ap|apt|agt_inst|agt_tmpl)_[a-zA-Z0-9_-]+$/.test(id);
}

function assertSafePassportId(id, label) {
  if (!isSafeAportPassportId(id)) {
    die(`${label} must be a valid APort passport id (ap_..., apt_..., agt_inst_..., or agt_tmpl_...)`);
  }
}

function env(name, fallback = '') {
  return (process.env[name] ?? fallback).toString();
}

function managedPath(value) {
  let target = path.resolve(value);
  // Match the existing audit writer's narrow macOS root-alias contract. Never
  // realpath an arbitrary configured path: that would bless a planted link.
  if (process.platform === 'darwin') {
    const alias = target.match(/^\/(etc|tmp|var)(?:\/|$)/)?.[1];
    if (alias && fs.realpathSync(`/${alias}`) === `/private/${alias}`) {
      target = `/private${target}`;
    }
  }
  return target;
}

function assertManagedPath(value, kind) {
  const target = managedPath(value), root = path.parse(target).root;
  const parts = target.slice(root.length).split(path.sep).filter(Boolean);
  let current = root;
  for (let index = 0; index < parts.length; index += 1) {
    current = path.join(current, parts[index]);
    let metadata;
    try { metadata = fs.lstatSync(current); }
    catch (error) { if (error.code === 'ENOENT') break; throw error; }
    if (metadata.isSymbolicLink()) die(`Refusing symlinked managed path: ${current}`);
    const leafFile = index === parts.length - 1 && kind === 'file';
    if (leafFile ? !metadata.isFile() : !metadata.isDirectory()) {
      die(`Unsafe managed path type: ${current}`);
    }
    if (leafFile && metadata.nlink !== 1) die(`Refusing hard linked managed file: ${current}`);
  }
  return target;
}

function preflightManagedPaths(cfg, home) {
  assertManagedPath(cfg.stateDir, 'directory');
  assertManagedPath(cfg.stateFile, 'file');
  assertManagedPath(home, 'directory');
  assertManagedPath(path.join(frameworkConfigDir(home, cfg.framework), 'aport'), 'directory');
  assertManagedPath(path.join(frameworkConfigDir(home, cfg.framework), 'aport', 'guardrail-mode.env'), 'file');
}

function writePrivateManagedFile(value, content) {
  const target = assertManagedPath(value, 'file');
  // Do not truncate until the opened descriptor, current entry and ancestors
  // have all been checked. Keep writes on that descriptor, not a reopened path.
  const descriptor = fs.openSync(target, fs.constants.O_WRONLY | fs.constants.O_CREAT |
    (fs.constants.O_NOFOLLOW || 0), 0o600);
  try {
    const opened = fs.fstatSync(descriptor);
    assertManagedPath(target, 'file');
    const current = fs.lstatSync(target);
    if (!opened.isFile() || opened.nlink !== 1 || current.dev !== opened.dev || current.ino !== opened.ino) {
      die(`Unsafe managed file changed before write: ${target}`);
    }
    fs.fchmodSync(descriptor, 0o600);
    fs.ftruncateSync(descriptor, 0);
    fs.writeFileSync(descriptor, content);
  } finally {
    fs.closeSync(descriptor);
  }
}

function replacePrivateManagedState(value, content) {
  const target = assertManagedPath(value, 'file');
  const temporary = path.join(path.dirname(target), `.${path.basename(target)}.${crypto.randomBytes(12).toString('hex')}.tmp`);
  let descriptor;
  try {
    descriptor = fs.openSync(temporary, fs.constants.O_WRONLY | fs.constants.O_CREAT |
      fs.constants.O_EXCL | (fs.constants.O_NOFOLLOW || 0), 0o600);
    fs.writeFileSync(descriptor, content);
    fs.fsyncSync(descriptor);
    assertManagedPath(temporary, 'file');
    assertManagedPath(target, 'file');
    const opened = fs.fstatSync(descriptor), current = fs.lstatSync(temporary);
    if (!opened.isFile() || opened.nlink !== 1 || current.dev !== opened.dev || current.ino !== opened.ino) {
      throw new Error('Temporary managed state changed before replacement');
    }
    fs.closeSync(descriptor);
    descriptor = undefined;
    // A failed/partial write must leave the previous complete mode and pending
    // marker intact. Same-directory replacement avoids a valid-looking prefix
    // being mistaken for legacy state on the next compliance pass.
    fs.renameSync(temporary, target);
  } finally {
    if (descriptor !== undefined) fs.closeSync(descriptor);
    try { fs.unlinkSync(temporary); } catch (error) { if (error.code !== 'ENOENT') throw error; }
  }
}

function loadConfig() {
  const framework = env('APORT_FRAMEWORK', 'claude-code').toLowerCase();
  const cfg = {
    npxPackage: env('APORT_NPX_PACKAGE', '@aporthq/aport-agent-guardrails'),
    packageVersion: env('APORT_PACKAGE_VERSION', ''),
    framework,
    platformId: env('APORT_PLATFORM_ID', `${framework}-enterprise`),
    apiUrl: env('APORT_API_URL', 'https://api.aport.io').replace(/\/$/, ''),
    apiKey: env('APORT_API_KEY', ''),
    templateId: env('APORT_TEMPLATE_ID', ''),
    targetUser: env('APORT_TARGET_USER', ''),
    targetHome: env('APORT_TARGET_HOME', ''),
    deviceId: env('APORT_DEVICE_ID', ''),
    stateDir: env('APORT_STATE_DIR', ''),
    stateFile: env('APORT_STATE_FILE', ''),
    // An absent management setting preserves the last reviewed enterprise mode.
    // These are the existing runtime/installer configuration names, not a new
    // rollout policy. Canonical values are forwarded to the installer owner.
    enforcementMode: env('APORT_ENFORCEMENT_MODE') || env('APORT_ENFORCEMENT') ||
      env('APORT_GUARDRAIL_ENFORCEMENT') || null,
    skipUserSwitch: isTruthy(env('APORT_SKIP_USER_SWITCH', '')),
    disableDeviceInfo: isTruthy(env('DISABLE_DEVICE_INFO', '')),
  };

  if (cfg.packageVersion) {
    cfg.npxPackage = `@aporthq/aport-agent-guardrails@${cfg.packageVersion}`;
  }

  if (!cfg.stateDir) {
    cfg.stateDir = defaultStateDir(cfg.framework);
  }
  if (!cfg.stateFile) {
    cfg.stateFile = path.join(cfg.stateDir, 'state.env');
  }
  cfg.stateDir = managedPath(cfg.stateDir);
  cfg.stateFile = managedPath(cfg.stateFile);

  return cfg;
}

function defaultStateDir(framework) {
  if (process.platform !== 'win32' && !isRoot()) {
    return path.join(os.homedir(), '.aport', 'enterprise', framework);
  }
  if (process.platform === 'darwin') {
    return path.join('/Library/Application Support/APort', framework);
  }
  if (process.platform === 'win32') {
    const base = process.env.ProgramData || 'C:\\ProgramData';
    return path.join(base, 'APort', framework);
  }
  return path.join('/var/lib/aport', framework);
}

function validateFramework(framework) {
  const ok = new Set([
    'claude-code',
    'cursor',
    'openclaw',
    'langchain',
    'crewai',
    'deerflow',
    'n8n',
  ]);
  if (!ok.has(framework)) die(`Unsupported APORT_FRAMEWORK: ${framework}`);
}

function validateDeployConfig(cfg) {
  validateFramework(cfg.framework);
  if (!cfg.apiKey) die('Set APORT_API_KEY to an APort issue-scoped API key');
  if (!cfg.templateId) die('Set APORT_TEMPLATE_ID to the template passport ID');
  if (!/^apk_[a-zA-Z0-9_-]+$/.test(cfg.apiKey)) {
    die('APORT_API_KEY must be an APort API key (apk_...)');
  }
  assertSafePassportId(cfg.templateId, 'APORT_TEMPLATE_ID');
}

function jsonGet(obj, dotted) {
  let v = obj;
  for (const key of dotted.split('.')) {
    v = v?.[key];
  }
  return v === undefined || v === null ? '' : String(v);
}

function run(cmd, args, options = {}) {
  const result = spawnSync(cmd, args, {
    encoding: 'utf8',
    shell: isWin(),
    ...options,
  });
  return result;
}

function formatHttpError(status, body) {
  const trimmed = String(body || '').trim();
  let message = trimmed;
  try {
    const parsed = JSON.parse(trimmed);
    message =
      parsed?.error?.message ||
      parsed?.error ||
      parsed?.message ||
      parsed?.detail ||
      JSON.stringify(parsed);
  } catch {
    /* Use raw body below. */
  }
  const suffix = message ? `: ${message}` : '';
  return `HTTP ${status}${suffix}`;
}

function curl(args) {
  const marker = '\n__APORT_HTTP_STATUS__:';
  const normalizedArgs = [];
  for (const arg of args) {
    if (arg === '-fsS') {
      normalizedArgs.push('-sS');
      continue;
    }
    if (arg === '-f' || arg === '--fail') continue;
    normalizedArgs.push(arg);
  }

  const result = run('curl', ['-w', `${marker}%{http_code}`, ...normalizedArgs], {
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  if (result.status !== 0) {
    const err = (result.stderr || result.stdout || '').trim();
    throw new Error(err || `curl exited ${result.status}`);
  }
  const stdout = result.stdout || '';
  const idx = stdout.lastIndexOf(marker);
  if (idx === -1) return stdout;
  const body = stdout.slice(0, idx);
  const status = Number(stdout.slice(idx + marker.length).trim());
  if (Number.isFinite(status) && status >= 400) {
    throw new Error(formatHttpError(status, body));
  }
  return body;
}

function targetUser(cfg) {
  if (cfg.targetUser) {
    assertSafeUsername(cfg.targetUser);
    return cfg.targetUser;
  }

  if (process.platform === 'win32') {
    const u = process.env.USERNAME || os.userInfo().username;
    if (!u || u.toLowerCase() === 'system') {
      die('Set APORT_TARGET_USER to the Windows account that runs the agent framework');
    }
    return u;
  }

  if (process.platform === 'darwin') {
    const stat = run('stat', ['-f', '%Su', '/dev/console']);
    const u = (stat.stdout || '').trim();
    if (u && u !== 'root') return u;
  }

  if (process.platform === 'linux') {
    const seat = run('loginctl', ['list-sessions', '--no-legend']);
    if (seat.status === 0 && seat.stdout) {
      const line = seat.stdout.split('\n').find((l) => l.includes('seat0') || l.includes('tty'));
      if (line) {
        const user = line.trim().split(/\s+/)[2];
        if (user && user !== 'root') return user;
      }
    }
    const who = run('who');
    if (who.status === 0 && who.stdout) {
      const u = who.stdout.trim().split(/\s+/)[0];
      if (u && u !== 'root') return u;
    }
  }

  const u = process.env.SUDO_USER || process.env.USER || os.userInfo().username;
  if (!u || u === 'root') {
    die('Set APORT_TARGET_USER to the account that runs the agent framework');
  }
  assertSafeUsername(u);
  return u;
}

function homeForUser(cfg, user) {
  assertSafeUsername(user);
  if (cfg.targetHome) return path.resolve(cfg.targetHome);

  if (process.platform === 'win32') {
    const profile = process.env.USERPROFILE;
    if (user.toLowerCase() === (process.env.USERNAME || '').toLowerCase() && profile) {
      return profile;
    }
    const drive = process.env.SystemDrive || 'C:';
    return path.join(drive, 'Users', user);
  }

  try {
    const passwd = fs.readFileSync('/etc/passwd', 'utf8');
    for (const line of passwd.split('\n')) {
      const parts = line.split(':');
      if (parts[0] === user && parts[5]) return parts[5];
    }
  } catch {
    /* ignore */
  }

  if (process.platform === 'darwin' && user.match(/^[a-zA-Z0-9._-]+$/)) {
    const dscl = run('dscl', ['.', '-read', `/Users/${user}`, 'NFSHomeDirectory']);
    if (dscl.status === 0) {
      const m = (dscl.stdout || '').match(/NFSHomeDirectory:\s*(.+)/);
      if (m) return m[1].trim();
    }
  }

  return path.join('/home', user);
}

function deviceId(cfg) {
  if (cfg.deviceId) return cfg.deviceId;

  if (process.platform === 'darwin') {
    const ioreg = run('ioreg', ['-rd1', '-c', 'IOPlatformExpertDevice']);
    if (ioreg.status === 0) {
      const m = (ioreg.stdout || '').match(/"IOPlatformSerialNumber"\s*=\s*"([^"]+)"/);
      if (m) return m[1];
    }
  }

  if (process.platform === 'linux') {
    for (const p of ['/etc/machine-id', '/var/lib/dbus/machine-id']) {
      try {
        const id = fs.readFileSync(p, 'utf8').trim();
        if (id) return id;
      } catch {
        /* ignore */
      }
    }
  }

  if (process.platform === 'win32') {
    const ps = run('powershell', [
      '-NoProfile',
      '-Command',
      '(Get-CimInstance Win32_BIOS).SerialNumber',
    ]);
    const serial = (ps.stdout || '').trim();
    if (serial) return serial;
  }

  return os.hostname();
}

function deviceIdSource(cfg) {
  if (cfg.deviceId) return 'env';
  const id = deviceId(cfg);
  if (id === os.hostname()) return 'hostname';
  if (process.platform === 'darwin') return 'serial';
  if (process.platform === 'linux') return 'machine-id';
  if (process.platform === 'win32') return 'serial';
  return 'hostname';
}

function collectDeviceInfo(cfg, user) {
  if (cfg.disableDeviceInfo) return '';

  const info = {
    collected_at: new Date().toISOString(),
    collection_source: 'enterprise_script',
    framework: cfg.framework,
    platform_id: cfg.platformId,
    device_id: deviceId(cfg),
    device_id_source: deviceIdSource(cfg),
    hostname: os.hostname(),
    username: user,
    os: {
      name: os.type(),
      version: os.release(),
      arch: os.arch(),
      platform: process.platform,
    },
    runtime: {
      node_version: process.version,
      shell: process.env.SHELL || process.env.ComSpec || '',
    },
  };

  if (process.platform === 'darwin') {
    const sw = run('sw_vers', ['-productVersion']);
    if (sw.status === 0) info.os.version = (sw.stdout || '').trim();
  }

  return JSON.stringify(info);
}

function deriveTenantRef(cfg, user) {
  const id = deviceId(cfg);
  const payload = `${id}:${user}:${cfg.framework}:${cfg.templateId}`;
  const hash = crypto.createHash('sha256').update(payload).digest('hex').slice(0, 32);
  return `${cfg.framework}-${hash}`;
}

function frameworkConfigDir(home, framework) {
  switch (framework) {
    case 'claude-code':
      return path.join(home, '.claude');
    case 'cursor':
      return path.join(home, '.cursor');
    case 'openclaw':
      return path.join(home, '.openclaw');
    case 'langchain':
    case 'crewai':
    case 'deerflow':
      return path.join(home, '.aport', framework);
    case 'n8n':
      return path.join(home, '.n8n');
    default:
      return path.join(home, '.aport', framework);
  }
}

function parseState(content) {
  const out = {};
  for (const line of content.split('\n')) {
    if (!line.trim() || line.startsWith('#')) continue;
    const m = line.match(/^([A-Z_]+)=(.*)$/);
    if (!m || Object.hasOwn(out, m[1])) throw new Error('invalid_state');
    try {
      out[m[1]] = JSON.parse(m[2]);
    } catch {
      // Legacy state allowed unquoted and single-quoted string assignments.
      // A truncated quoted/JSON value must never become a fresh enrollment.
      if (m[2].startsWith("'") && m[2].endsWith("'")) out[m[1]] = m[2].slice(1, -1);
      else if (m[2] && !/^["'\[{]/.test(m[2])) out[m[1]] = m[2];
      else throw new Error('invalid_state');
    }
    if (typeof out[m[1]] !== 'string' || /[\r\n\0]/.test(out[m[1]])) throw new Error('invalid_state');
  }
  if (!isSafeAportPassportId(out.APORT_AGENT_ID || '') ||
      (Object.hasOwn(out, 'APORT_RUNTIME_API_KEY') && !out.APORT_RUNTIME_API_KEY) ||
      (Object.hasOwn(out, 'APORT_INSTALLATION_PENDING') && out.APORT_INSTALLATION_PENDING !== '1')) throw new Error('invalid_state');
  return out;
}

function loadState(cfg) {
  assertManagedPath(cfg.stateDir, 'directory');
  assertManagedPath(cfg.stateFile, 'file');
  let descriptor;
  try {
    descriptor = fs.openSync(cfg.stateFile, fs.constants.O_RDONLY | (fs.constants.O_NOFOLLOW || 0));
    const opened = fs.fstatSync(descriptor);
    assertManagedPath(cfg.stateFile, 'file');
    const current = fs.lstatSync(cfg.stateFile);
    if (!opened.isFile() || opened.nlink !== 1 || opened.size > 65536 ||
        current.dev !== opened.dev || current.ino !== opened.ino) throw new Error('invalid_state');
    const raw = fs.readFileSync(descriptor, 'utf8');
    if (Buffer.byteLength(raw) > 65536) throw new Error('invalid_state');
    return parseState(raw);
  } catch (error) {
    if (error.code === 'ENOENT' && descriptor === undefined) return {};
    die(`Cannot read valid APort state (${error.code || 'invalid_state'}). Inspect the existing state file before retrying; no enrollment or mode change was started.`);
  } finally {
    if (descriptor !== undefined) fs.closeSync(descriptor);
  }
}

function resolveEnterpriseEnforcement(cfg, state) {
  const values = cfg.enforcementMode === null ? [] : [cfg.enforcementMode];
  if (Object.hasOwn(state, 'APORT_ENFORCEMENT_MODE')) values.push(state.APORT_ENFORCEMENT_MODE);
  for (const mode of values) {
    if (!['enforce', 'warn', 'observe'].includes(mode)) {
      die('APORT_ENFORCEMENT_MODE must be enforce, warn, or observe');
    }
  }
  return cfg.enforcementMode ?? state.APORT_ENFORCEMENT_MODE ?? 'enforce';
}

function stateDirPermissionHint(cfg) {
  const defaultDir = defaultStateDir(cfg.framework);
  const sudoExample =
    'curl -fsSL "https://api.aport.io/enterprise/scripts/deploy?version=<version>" | sudo -E bash';
  const nonAdminExample = `APORT_STATE_DIR="${path.join(
    os.homedir(),
    '.aport',
    'enterprise',
    cfg.framework
  )}"`;

  if (cfg.stateDir === defaultDir) {
    return `Default state directory ${cfg.stateDir} is administrator-owned on this OS. Run the whole script as root/admin, for example: ${sudoExample}. Do not use "sudo curl ... | bash" because that only runs curl as root. For a non-admin smoke test, set ${nonAdminExample}.`;
  }

  return `Set APORT_STATE_DIR to a writable directory, or run the whole script as root/admin. Do not use "sudo curl ... | bash" because that only runs curl as root.`;
}

function ensureStateDirWritable(cfg) {
  try {
    assertManagedPath(cfg.stateDir, 'directory');
    assertManagedPath(cfg.stateFile, 'file');
    fs.mkdirSync(cfg.stateDir, { recursive: true, mode: 0o700 });
    assertManagedPath(cfg.stateDir, 'directory');
    fs.accessSync(cfg.stateDir, fs.constants.W_OK);
  } catch (error) {
    die(`Cannot write APort state directory ${cfg.stateDir}: ${error.message}. ${stateDirPermissionHint(cfg)}`);
  }
}

function persistState(cfg, agentId, runtimeCredential, tenantRef, installationPending = false) {
  writeState(cfg, {
    APORT_AGENT_ID: agentId,
    APORT_RUNTIME_API_KEY: runtimeCredential,
    APORT_API_URL: cfg.apiUrl,
    APORT_TEMPLATE_ID: cfg.templateId,
    APORT_FRAMEWORK: cfg.framework,
    APORT_PLATFORM_ID: cfg.platformId,
    APORT_TENANT_REF: tenantRef,
    APORT_ENFORCEMENT_MODE: cfg.enforcementMode,
    ...(installationPending ? { APORT_INSTALLATION_PENDING: '1' } : {}),
  });
}

function writeState(cfg, state) {
  ensureStateDirWritable(cfg);
  const body = Object.entries(state).map(([key, value]) => `${key}=${JSON.stringify(value)}`).join('\n');
  replacePrivateManagedState(cfg.stateFile, `${body}\n`);
}

function findExistingInstance(cfg, tenantRef) {
  const url = `${cfg.apiUrl}/api/check-instance?${new URLSearchParams({
    template_id: cfg.templateId,
    platform_id: cfg.platformId,
    tenant_ref: tenantRef,
  })}`;
  let response;
  try {
    response = curl([
      '-fsS',
      url,
      '-H',
      `Authorization: Bearer ${cfg.apiKey}`,
    ]);
  } catch (error) {
    die(
      `Could not verify whether this device already has a passport instance. Aborting to avoid duplicate issuance. ${error.message}`
    );
  }
  const data = JSON.parse(response);
  const exists = jsonGet(data, 'exists');
  const instanceId = jsonGet(data, 'instance_id') || jsonGet(data, 'data.instance_id');
  if (exists === 'true' && instanceId) return instanceId;
  if (exists === 'false') return '';
  die('Unexpected check-instance response. Aborting to avoid duplicate issuance.');
}

function createInstance(cfg, tenantRef, user, deviceInfoJson) {
  const body = {
    platform_id: cfg.platformId,
    tenant_ref: tenantRef,
    controller_id: env('APORT_CONTROLLER_ID', tenantRef),
    controller_type: env('APORT_CONTROLLER_TYPE', 'org'),
    agent_data: {
      name: env('APORT_AGENT_NAME', `${cfg.framework} on ${user}`),
      role: 'developer_assistant',
      description: `${cfg.framework} protected by APort device deployment`,
      framework: [cfg.framework],
    },
    overrides: { status: 'active' },
  };
  if (deviceInfoJson) body.device_info = JSON.parse(deviceInfoJson);

  let response;
  try {
    response = curl([
      '-fsS',
      '-X',
      'POST',
      `${cfg.apiUrl}/api/passports/${cfg.templateId}/instances`,
      '-H',
      'Content-Type: application/json',
      '-H',
      `Authorization: Bearer ${cfg.apiKey}`,
      '-d',
      JSON.stringify(body),
    ]);
  } catch (error) {
    die(
      `Could not create passport instance from template ${cfg.templateId}. Check that APORT_API_KEY has issue scope and belongs to the org that owns or can issue this template. ${error.message}`
    );
  }
  const data = JSON.parse(response);
  const agentId = jsonGet(data, 'instance_id') || jsonGet(data, 'data.instance_id');
  if (!agentId) die('Instance create response did not include instance_id');
  return agentId;
}

function createRuntimeSetupKey(cfg, agentId) {
  let response;
  try {
    response = curl([
      '-fsS',
      '-X',
      'POST',
      `${cfg.apiUrl}/api/passports/${agentId}/setup-key`,
      '-H',
      'Content-Type: application/json',
      '-H',
      `Authorization: Bearer ${cfg.apiKey}`,
      '-d',
      JSON.stringify({ name: `${cfg.framework} device runtime key for ${agentId}` }),
    ]);
  } catch (error) {
    die(
      `Could not create runtime setup key for ${agentId}. Check that APORT_API_KEY can access this passport and has the required issue permission. ${error.message}`
    );
  }
  const data = JSON.parse(response);
  const key = jsonGet(data, 'key') || jsonGet(data, 'data.key');
  if (!key) die('Setup key response did not include a plaintext key');
  return key;
}

function shellQuote(value) {
  return `'${String(value).replace(/'/g, `'\\''`)}'`;
}

function isRoot() {
  try {
    return process.getuid() === 0;
  } catch {
    return false;
  }
}

function reportingSudoArgs(user, args) {
  const keys = ['APORT_INSTALLATION_HANDOFF_FILE', 'APORT_INSTALLATION_ROTATE',
    'APORT_INSTALLATION_COVERAGE_FILE', 'APORT_REPORT_DECLARED_COVERAGE', 'APORT_REPORTING_DISABLED']
    .filter(key => process.env[key] !== undefined);
  return ['-u', user, '-H', ...(keys.length ? [`--preserve-env=${keys.join(',')}`] : []), ...args];
}

function npxInstall(cfg, user, home, agentId, runtimeCredential) {
  const args = [
    '--yes',
    cfg.npxPackage,
    cfg.framework,
    agentId,
    '--mode=api',
    `--api-url=${cfg.apiUrl}`,
    `--enforcement=${cfg.enforcementMode}`,
    '--non-interactive',
  ];
  const envVars = {
    ...process.env,
    HOME: home,
    APORT_NONINTERACTIVE: '1',
    CI: '1',
    APORT_API_KEY: runtimeCredential,
    APORT_AGENT_ID: agentId,
    APORT_API_URL: cfg.apiUrl,
    APORT_ENFORCEMENT_MODE: cfg.enforcementMode,
    APORT_ENFORCEMENT: cfg.enforcementMode,
  };

  if (!cfg.skipUserSwitch && isRoot() && !isWin()) {
    const result = spawnSync('sudo', reportingSudoArgs(user, ['npx', ...args]), {
      stdio: 'inherit',
      env: { ...envVars, HOME: home, USER: user, LOGNAME: user },
    });
    if (result.status !== 0) process.exit(result.status ?? 1);
    return;
  }

  const result = spawnSync('npx', args, { stdio: 'inherit', env: envVars, shell: false });
  if (result.status !== 0) process.exit(result.status ?? 1);
}

function writeRuntimeConfig(cfg, user, home, agentId, runtimeCredential) {
  const configDir = frameworkConfigDir(home, cfg.framework);
  const aportDir = assertManagedPath(path.join(configDir, 'aport'), 'directory');
  assertManagedPath(path.join(aportDir, 'guardrail-mode.env'), 'file');
  fs.mkdirSync(aportDir, { recursive: true });
  assertManagedPath(aportDir, 'directory');
  const modeFile = path.join(aportDir, 'guardrail-mode.env');
  const content = [
    `APORT_GUARDRAIL_MODE=${shellQuote('api')}`,
    `APORT_API_URL=${shellQuote(cfg.apiUrl)}`,
    `APORT_AGENT_ID=${shellQuote(agentId)}`,
    `APORT_API_KEY=${shellQuote(runtimeCredential)}`,
    `APORT_ENFORCEMENT_MODE=${shellQuote(cfg.enforcementMode)}`,
    `APORT_ENFORCEMENT=${shellQuote(cfg.enforcementMode)}`,
  ].join('\n');
  writePrivateManagedFile(modeFile, `${content}\n`);

  if (isRoot() && !isWin()) {
    spawnSync('chown', ['-R', user, aportDir], { stdio: 'ignore' });
  }
  // Reuse the installed CLI protocol after the local state commits. No device
  // identifiers, enrollment key or verification key enter the reporter.
  if (fs.existsSync(path.join(configDir, '.aport-reporting'))) {
    const args = ['--yes', cfg.npxPackage, 'reporting', 'mode', cfg.framework];
    const options = { stdio: 'ignore', env: { ...process.env, HOME: home }, shell: false };
    try {
      if (!cfg.skipUserSwitch && isRoot() && !isWin()) spawnSync('sudo', reportingSudoArgs(user, ['npx', ...args]), options);
      else spawnSync('npx', args, options);
    } catch { /* Reporting failure cannot undo the committed runtime config. */ }
  }
}

function hookPresent(home, framework) {
  if (framework === 'claude-code') {
    return claudeCodeHookPresent(path.join(home, '.claude', 'settings.json'));
  }
  if (framework === 'cursor') {
    return cursorHookPresent(path.join(home, '.cursor', 'hooks.json'));
  }
  return fs.existsSync(path.join(frameworkConfigDir(home, framework), 'aport', 'guardrail-mode.env'));
}

function readJsonFile(filePath) {
  try {
    return JSON.parse(fs.readFileSync(filePath, 'utf8'));
  } catch {
    return null;
  }
}

function extractHookCommands(entries) {
  const commands = [];
  const visit = (entry) => {
    if (!entry || typeof entry !== 'object') return;
    if (typeof entry.command === 'string') commands.push(entry.command);
    if (Array.isArray(entry.hooks)) entry.hooks.forEach(visit);
  };
  if (Array.isArray(entries)) entries.forEach(visit);
  return commands;
}

function hookScriptPath(command, scriptName) {
  for (const token of String(command || '').match(/"[^"]+"|'[^']+'|\S+/g) || []) {
    const value = token.replace(/^['"]|['"]$/g, '');
    if (value.endsWith(`/${scriptName}`) || value === scriptName) return value;
  }
  return '';
}

function executableHookCommand(command, scriptName) {
  const scriptPath = hookScriptPath(command, scriptName);
  if (!scriptPath || scriptPath === scriptName) return false;
  try {
    fs.accessSync(scriptPath, fs.constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

function claudeCodeHookPresent(settingsPath) {
  const settings = readJsonFile(settingsPath);
  const commands = extractHookCommands(settings?.hooks?.PreToolUse);
  return commands.some((command) => executableHookCommand(command, 'aport-claude-code-hook.sh'));
}

function cursorHookPresent(hooksPath) {
  const config = readJsonFile(hooksPath);
  const hooks = config?.hooks && typeof config.hooks === 'object' ? config.hooks : {};
  const commands = Object.values(hooks).flatMap((entries) => extractHookCommands(entries));
  return commands.some((command) => executableHookCommand(command, 'aport-cursor-hook.sh'));
}

function installAction(cfg) {
  const state = loadState(cfg);
  cfg.enforcementMode = resolveEnterpriseEnforcement(cfg, state);
  requireCmd('curl');
  requireCmd('node');
  requireCmd('npx');

  const user = targetUser(cfg);
  const home = homeForUser(cfg, user);
  if (!home) die(`Could not resolve home directory for ${user}`);
  preflightManagedPaths(cfg, home);
  ensureStateDirWritable(cfg);

  const tenantRef = deriveTenantRef(cfg, user);
  const deviceInfoJson = collectDeviceInfo(cfg, user);

  let agentId = state.APORT_AGENT_ID || '';
  let runtimeCredential = state.APORT_RUNTIME_API_KEY || '';

  if (!agentId) {
    agentId = findExistingInstance(cfg, tenantRef);
    if (agentId) {
      log(`Reusing existing passport instance ${agentId}`);
    } else {
      log(`Creating passport instance for ${cfg.framework} tenant_ref=${tenantRef}`);
      agentId = createInstance(cfg, tenantRef, user, deviceInfoJson);
    }
  } else {
    log(`Using persisted passport instance ${agentId}`);
  }
  assertSafePassportId(agentId, 'instance_id');

  if (!runtimeCredential) {
    log(`Minting read-scoped runtime key for ${agentId}`);
    runtimeCredential = createRuntimeSetupKey(cfg, agentId);
  }

  // Cache enrollment results before invoking an installer that may fail, so
  // installer retries can reuse the saved instance/key. An existing mode changes
  // only after its installer succeeds; a failed promotion must not look applied.
  // Native config may change before an installer fails. Keep a pending marker
  // so compliance retries the installer with the previous mode, rather than
  // declaring success after rewriting only the shared environment file.
  const previousEnforcement = state.APORT_AGENT_ID
    ? state.APORT_ENFORCEMENT_MODE ?? 'enforce'
    : cfg.enforcementMode;
  persistState({ ...cfg, enforcementMode: previousEnforcement }, agentId, runtimeCredential, tenantRef, true);
  npxInstall(cfg, user, home, agentId, runtimeCredential);
  writeRuntimeConfig(cfg, user, home, agentId, runtimeCredential);
  persistState(cfg, agentId, runtimeCredential, tenantRef);
  log(`Install complete for ${cfg.framework} (${agentId}); configured mode=${cfg.enforcementMode}`);
}

function enforceAction(cfg) {
  validateDeployConfig(cfg);
  const user = targetUser(cfg);
  const home = homeForUser(cfg, user);
  if (!home) die(`Could not resolve home directory for ${user}`);
  preflightManagedPaths(cfg, home);

  const state = loadState(cfg);
  cfg.enforcementMode = resolveEnterpriseEnforcement(cfg, state);
  // Framework-specific installers own native mode settings as well as the
  // shared env file. Explicit mode changes must update both through that owner.
  const modeChanged = cfg.enforcementMode !== (state.APORT_ENFORCEMENT_MODE ?? 'enforce');
  const needsInstall =
    !state.APORT_AGENT_ID ||
    !state.APORT_RUNTIME_API_KEY ||
    !hookPresent(home, cfg.framework) ||
    state.APORT_INSTALLATION_PENDING === '1' ||
    modeChanged;

  if (needsInstall) {
    if (!fs.existsSync(cfg.stateFile)) log('State file missing');
    else if (state.APORT_INSTALLATION_PENDING === '1') log(`Retrying incomplete installation with reviewed mode: ${cfg.enforcementMode}`);
    else if (!hookPresent(home, cfg.framework)) log('Framework guardrail configuration missing');
    else if (modeChanged) log(`Applying reviewed enforcement mode: ${cfg.enforcementMode}`);
    return installAction(cfg);
  }

  writeRuntimeConfig(cfg, user, home, state.APORT_AGENT_ID, state.APORT_RUNTIME_API_KEY);
  if (state.APORT_ENFORCEMENT_MODE !== cfg.enforcementMode) {
    writeState(cfg, { ...state, APORT_ENFORCEMENT_MODE: cfg.enforcementMode });
  }
  log(`Configuration check passed for ${cfg.framework} (${state.APORT_AGENT_ID}); configured mode=${cfg.enforcementMode}`);
}

function uninstallAction(cfg) {
  validateFramework(cfg.framework);
  requireCmd('npx');

  const user = targetUser(cfg);
  const home = homeForUser(cfg, user);
  if (!home) die(`Could not resolve home directory for ${user}`);
  preflightManagedPaths(cfg, home);

  const args = ['--yes', cfg.npxPackage, 'reset', cfg.framework, '--yes'];
  const envVars = { ...process.env, HOME: home, APORT_NONINTERACTIVE: '1', CI: '1' };

  if (!cfg.skipUserSwitch && isRoot() && !isWin()) {
    const result = spawnSync('sudo', reportingSudoArgs(user, ['npx', ...args]), {
      stdio: 'inherit',
      env: { ...envVars, HOME: home, USER: user, LOGNAME: user },
    });
    if (result.status !== 0) process.exit(result.status ?? 1);
  } else {
    const result = spawnSync('npx', args, { stdio: 'inherit', env: envVars, shell: false });
    if (result.status !== 0) process.exit(result.status ?? 1);
  }

  try {
    fs.rmSync(cfg.stateDir, { recursive: true, force: true });
  } catch {
    /* ignore */
  }
  log(`Uninstall complete for ${cfg.framework}`);
}

function main() {
  const cfg = loadConfig();

  switch (COMMAND) {
    case 'install':
      validateDeployConfig(cfg);
      installAction(cfg);
      break;
    case 'enforce':
      enforceAction(cfg);
      break;
    case 'uninstall':
      uninstallAction(cfg);
      break;
    default:
      die(`Unknown command: ${COMMAND}. Use install, enforce, or uninstall.`);
  }
}

main();
