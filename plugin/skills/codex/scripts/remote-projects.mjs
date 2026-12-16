import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';

export const codexHome = () => process.env.CODEX_HOME || path.join(os.homedir(), '.codex');
export const isRemoteKey = value => String(value || '').startsWith('remote://');

export function readProjectCatalog(home = codexHome()) {
  home = path.resolve(home);
  const script = fileURLToPath(new URL('./project-catalog.py', import.meta.url));
  let catalog;
  let lastError;
  for (const python of (process.platform === 'win32' ? ['python', 'python3'] : ['python3', '/usr/bin/python3'])) {
    try {
      catalog = JSON.parse(execFileSync(python, [script, path.join(home, 'state_5.sqlite'), home], {
        encoding: 'utf8', timeout: 5000, maxBuffer: 8 * 1024 * 1024, windowsHide: true,
        env: { ...process.env, PYTHONIOENCODING: 'utf-8' },
      }));
      break;
    } catch (err) { lastError = err; }
  }
  if (!catalog) throw new Error(`Cannot read Codex projects (Python 3/SQLite required): ${lastError?.message}`);
  let config = {};
  let configError = '';
  const configPath = process.env.CODEX_REMOTE_CONFIG || path.join(home, 'antigravity-codex-remotes.json');
  if (fs.existsSync(configPath)) {
    try {
      config = JSON.parse(fs.readFileSync(configPath, 'utf8'));
      if (config.version !== 1 || !config.projects || typeof config.projects !== 'object' || Array.isArray(config.projects)) {
        throw new Error('expected version: 1 and projects object');
      }
    } catch (err) { configError = `Invalid remote configuration: ${err.message}`; }
  }
  for (const project of catalog.projects) {
    project.projectKind ||= 'local';
    if (project.projectKind !== 'remote') { project.key = project.path; continue; }
    const override = config.projects?.[project.key] || {};
    project.path = override.workspace ?? project.path;
    const record = project.remote || {};
    project.remote = {
      target: override.target ?? (record.alias || record.hostname || ''),
      user: override.user ?? record.username ?? '',
      port: override.port ?? record.sshPort ?? null,
      identityFile: override.identityFile ?? record.identity ?? '',
      codexBin: override.codexBin ?? 'codex',
      codexHome: override.codexHome ?? '',
      connectTimeout: override.connectTimeout ?? 10,
    };
    let error = configError;
    try { validateRemoteProject(project); } catch (err) { error ||= err.message; }
    project.connection = { status: error ? 'unconfigured' : 'configured', message: error || 'SSH 已配置，尚未连接验证' };
  }
  return catalog;
}

export function validateRemoteProject(project) {
  if (!project.id || !project.hostId) throw new Error('远程项目缺少 project ID / hostId，无法确定目标主机');
  const remote = project.remote;
  if (!remote?.target || !/^[a-zA-Z0-9_][a-zA-Z0-9_.@:[\]-]*$/.test(remote.target)) {
    throw new Error('缺少或无效的 SSH target；请配置 antigravity-codex-remotes.json');
  }
  if (remote.user && !/^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$/.test(remote.user)) throw new Error('Invalid SSH user');
  if (remote.port !== null && (!Number.isInteger(remote.port) || remote.port < 1 || remote.port > 65535)) throw new Error('Invalid SSH port');
  if (!Number.isInteger(remote.connectTimeout) || remote.connectTimeout < 1 || remote.connectTimeout > 120) throw new Error('Invalid SSH connectTimeout (1–120 seconds)');
  for (const [name, value] of Object.entries({ workspace: project.path, codexBin: remote.codexBin, codexHome: remote.codexHome, identityFile: remote.identityFile })) {
    if (typeof value !== 'string' || /[\x00-\x1f\x7f]/.test(value)) throw new Error(`Invalid remote ${name}`);
  }
  if (!project.path.startsWith('/') || project.path.startsWith('//')) throw new Error('远端工作区必须是绝对 POSIX 路径，如 /home/centos/project');
  if (!remote.codexBin || remote.codexBin.startsWith('-')) throw new Error('Invalid remote codexBin');
  if (remote.codexHome && !remote.codexHome.startsWith('/')) throw new Error('Remote codexHome must be an absolute POSIX path');
}

export function resolveRemoteProject(key, home = codexHome()) {
  const project = readProjectCatalog(home).projects.find(p => p.key === key && p.projectKind === 'remote');
  if (!project) throw new Error(`远程项目不存在或已移除: ${key}`);
  if (project.connection.status === 'unconfigured') throw new Error(project.connection.message);
  return project;
}

export const shellQuote = value => `'${String(value).replaceAll("'", "'\\''")}'`;

export function sshInvocation(project, command) {
  validateRemoteProject(project);
  const r = project.remote;
  const args = ['-T', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o', `ConnectTimeout=${r.connectTimeout}`,
    '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=3'];
  if (r.port) args.push('-p', String(r.port));
  if (r.user) args.push('-l', r.user);
  if (r.identityFile) args.push('-i', r.identityFile);
  args.push('--', r.target, command);
  return { command: 'ssh', args };
}

export function remoteCommand(project, args) {
  const r = project.remote;
  // Only the remote shell validates/cd's the POSIX workspace. Prompt bytes go to stdin.
  return [
    r.codexHome ? `export CODEX_HOME=${shellQuote(r.codexHome)}` : ':',
    `cd ${shellQuote(project.path)} || { printf '%s\\n' 'REMOTE_WORKSPACE: directory missing or inaccessible' >&2; exit 72; }`,
    `command -v ${shellQuote(r.codexBin)} >/dev/null 2>&1 || { printf '%s\\n' 'REMOTE_DEPENDENCY: Codex CLI missing from remote PATH; configure codexBin' >&2; exit 127; }`,
    `exec ${[r.codexBin, ...args].map(shellQuote).join(' ')}`,
  ].join('\n');
}
