#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const command = process.argv[2];
const frameworks = new Set(['claude-code', 'cursor', 'openclaw', 'langchain', 'crewai', 'deerflow', 'n8n']);

function assertLocalPath(file, expectedType) {
  if (!path.isAbsolute(file) || path.normalize(file) !== file) {
    throw new Error('invalid_local_path');
  }
  const parent = path.dirname(file);
  if (parent !== file) assertLocalPath(parent, 'directory');
  const stat = fs.lstatSync(file, { throwIfNoEntry: false });
  if (!stat) return;
  if (stat.isSymbolicLink() || (expectedType === 'directory' ? !stat.isDirectory() : !stat.isFile())) {
    throw new Error('unsafe_local_path');
  }
  return stat;
}

function localCleanup() {
  const { APORT_FRAMEWORK: framework, APORT_TARGET_USER: user, APORT_TARGET_HOME: home,
    APORT_STATE_DIR: stateDir, APORT_RESET_SCRIPT: resetScript } = process.env;
  if (!frameworks.has(framework)) throw new Error('invalid_framework');
  const account = os.userInfo();
  if (user !== account.username || home !== account.homedir || account.uid === 0 ||
      /^(system|administrator)$/i.test(user)) {
    throw new Error('run_as_explicit_target_user');
  }
  if (process.env.APORT_STATE_FILE) throw new Error('custom_state_file_requires_manual_cleanup');
  if (!resetScript || !assertLocalPath(resetScript, 'file') ||
      path.basename(resetScript) !== 'aport-reset-framework.sh') {
    throw new Error('reviewed_local_reset_script_required');
  }
  const stateFile = path.join(stateDir || path.join(home, '.aport', 'enterprise', framework), 'state.env');
  if (stateDir && (!path.isAbsolute(stateDir) || path.normalize(stateDir) !== stateDir)) {
    throw new Error('invalid_local_path');
  }
  const state = assertLocalPath(stateFile, 'file');
  if (state) {
    if (state.nlink !== 1 || state.size > 8192 || (account.uid >= 0 && state.uid !== account.uid)) {
      throw new Error('unsafe_legacy_state');
    }
    const lines = fs.readFileSync(stateFile, 'utf8').split(/\r?\n/);
    const selections = lines.filter(line => line.startsWith('APORT_FRAMEWORK='));
    if (selections.length !== 1 || selections[0] !== `APORT_FRAMEWORK="${framework}"`) {
      throw new Error('legacy_state_framework_mismatch');
    }
  }

  const resetEnv = { ...process.env, HOME: home };
  for (const key of ['APORT_API_KEY', 'APORT_RUNTIME_API_KEY', 'APORT_INSTALLATION_HANDOFF_FILE',
    'APORT_INSTALLATION_ROTATE', 'BASH_ENV', 'ENV']) {
    delete resetEnv[key];
  }
  const result = spawnSync('bash', [resetScript, framework, '--global', '--yes'], {
    cwd: home, env: resetEnv, stdio: ['ignore', 'inherit', 'inherit'],
    timeout: 120_000,
  });
  if (result.status !== 0) throw new Error('local_reset_failed');
  if (state) {
    const current = assertLocalPath(stateFile, 'file');
    if (current) {
      if (current.ino !== state.ino || current.dev !== state.dev || current.uid !== state.uid ||
          current.nlink !== 1) throw new Error('legacy_state_changed');
      fs.unlinkSync(stateFile);
    }
  }
  console.log('[aport-device] local=reset_complete remote=unresolved capability=legacy_local_only');
}

try {
  switch (command) {
    case 'install':
    case 'enforce':
      if (process.env.APORT_API_KEY || process.env.APORT_TEMPLATE_ID) {
        throw new Error('legacy_issuance_credentials_rejected');
      }
      throw new Error('managed_enrollment_unavailable: released Agent Passport contracts required');
    case 'uninstall':
      localCleanup();
      break;
    default:
      throw new Error('invalid_command');
  }
} catch (error) {
  console.error(`[aport-device] ${error.code || error.message}`);
  process.exitCode = 1;
}
