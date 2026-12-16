import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { spawn, spawnSync, execFileSync } from 'node:child_process';
import { fixture, posixPath } from './remote-fixture.mjs';
import { readProjectCatalog, resolveRemoteProject, remoteCommand, sshInvocation } from '../plugin/skills/codex/scripts/remote-projects.mjs';
import { dispatch, executionArgs } from '../plugin/skills/codex/scripts/remote-runner.mjs';

const { home, globalState } = fixture();
process.env.CODEX_HOME = home;
delete process.env.CODEX_REMOTE_CONFIG;
delete process.env.CODEX_CONV_ID;
const key = 'remote://host-a/project';
const configFile = path.join(home, 'antigravity-codex-remotes.json');
const configure = overrides => fs.writeFileSync(configFile, JSON.stringify({ version: 1, projects: { [key]: overrides } }));
const store = () => JSON.parse(fs.readFileSync(path.join(home, 'antigravity-codex-status.json'), 'utf8'));
const latest = () => { const s = store(); return s.runs[s.active_key]; };
const gitPath = process.platform === 'win32' ? execFileSync('where.exe', ['git'], { encoding: 'utf8' }).split(/\r?\n/)[0] : '';
const bash = process.env.TEST_BASH || (process.platform === 'win32' ? path.join(path.dirname(gitPath), '../bin/bash.exe') : 'bash');
const hasBash = spawnSync(bash, ['--version']).status === 0;

test('desktop catalog preserves remote metadata, host identity and local sessions', () => {
  const catalog = readProjectCatalog();
  assert.equal(catalog.projects.length, 4);
  const a = catalog.projects.find(p => p.key === key);
  const b = catalog.projects.find(p => p.key === 'remote://host-b/project');
  assert.equal(a.path, '/home/centos/same path');
  assert.equal(a.sessions.length, 0);
  assert.equal(b.sessions[0].id, 'remote-session');
  assert.equal(catalog.projects.find(p => p.id === 'local').sessions[0].id, 'local-session');
  assert.equal(catalog.projects.find(p => p.id === 'missing').connection.status, 'unconfigured');
});

test('global SQLite settings override JSON, even without local DB', () => {
  const sqliteHome = path.join(home, 'sqlite-only'); fs.mkdirSync(sqliteHome);
  execFileSync(process.platform === 'win32' ? 'python' : 'python3', ['-c', `
import sqlite3,json,sys
c=sqlite3.connect(sys.argv[1]);c.execute('create table settings (key text,value text)')
for k,v in json.loads(sys.argv[2]).items():c.execute('insert into settings values (?,?)',(k,json.dumps(v)))
c.commit()
`, path.join(sqliteHome, '.codex-global-state.sqlite'), JSON.stringify(globalState)]);
  assert.equal(readProjectCatalog(sqliteHome).projects.length, 3);
});

test('malformed override blocks execution instead of guessing a host', () => {
  fs.writeFileSync(configFile, '{invalid');
  assert.throws(() => resolveRemoteProject(key), /Invalid remote configuration/);
  configure({ target: '-oProxyCommand=bad' });
  assert.throws(() => resolveRemoteProject(key), /SSH target/);
  configure({ workspace: 'C:\\remote' });
  assert.throws(() => resolveRemoteProject(key), /POSIX/);
  configure({});
});

test('SSH options preserve host verification, noninteractive auth and option boundaries', () => {
  const p = resolveRemoteProject(key);
  const call = sshInvocation(p, remoteCommand(p, ['exec', '--json', '-']));
  assert.equal(call.command, 'ssh');
  assert.ok(call.args.includes('BatchMode=yes'));
  assert.ok(call.args.includes('StrictHostKeyChecking=yes'));
  assert.equal(call.args.at(-2), 'test-a');
  assert.ok(call.args.at(-1).includes("cd '/home/centos/same path'"));
  assert.ok(!('cwd' in call));
});

test('local dispatch remains local; remote unsupported features fail closed', async () => {
  assert.equal(await dispatch({ mode: 'execute', workspace: 'C:/local-project' }), 200);
  assert.throws(() => executionArgs({ mode: 'resume', last: true }), /last/);
  assert.throws(() => executionArgs({ mode: 'execute', worktree: true }), /worktree/);
  assert.throws(() => executionArgs({ mode: 'fork' }), /fork/);
  assert.throws(() => executionArgs({ mode: 'execute' }, { model: 'antigravity-only' }), /antigravity-only/);
});

test('PowerShell routes a remote key before checking local workspace/CLI', { skip: process.platform !== 'win32' }, () => {
  const result = spawnSync('pwsh', ['-NoProfile', '-File', 'plugin/skills/codex/scripts/run-codex.ps1', 'execute', 'remote://host-c/missing', '-Prompt', 'hello'], { encoding: 'utf8' });
  assert.equal(result.status, 2);
  assert.match(result.stderr, /SSH target/);
  assert.doesNotMatch(result.stderr, /Workspace directory does not exist|Push-Location|codex.*not found/);
});

test('remote process streams events/stderr, persists summary and resumes the same host session', { skip: !hasBash }, async () => {
  const workspace = path.join(home, "workspace ' Unicode 测试"); fs.mkdirSync(workspace);
  const executable = path.join(home, 'mock-codex');
  fs.writeFileSync(executable, `#!/bin/sh
printf '%s\\n' "$@" > args.txt
cat > prompt.txt
printf '%s\\n' '{"type":"thread.started","thread_id":"remote-session-123"}'
printf '%s\\n' 'diagnostic on stderr' >&2
printf '%s\\n' '{"type":"item.completed","item":{"type":"agent_message","text":"Remote finished 中文"}}'
printf '%s\\n' '{"type":"turn.completed","usage":{"input_tokens":5,"output_tokens":7}}'
`, { mode: 0o755 });
  configure({ workspace: posixPath(workspace), codexBin: posixPath(executable) });
  const transport = { spawnProcess: (command, args, opts) => {
    assert.equal(command, 'ssh');
    return spawn(bash, ['-c', args.at(-1)], opts);
  } };
  const output = path.join(home, 'result.md');
  await dispatch({ mode: 'set-status', workspace: key, runid: 'conv-remote' });
  const prompt = 'hello 中文\n$(touch injected) `touch injected2` ; "quotes"';
  assert.equal(await dispatch({ mode: 'execute', workspace: key, convid: 'conv-remote', prompt, output }, transport), 0);
  assert.match(fs.readFileSync(output, 'utf8'), /Remote finished 中文/);
  assert.ok(fs.readFileSync(path.join(workspace, 'prompt.txt'), 'utf8').includes(prompt));
  assert.equal(fs.existsSync(path.join(workspace, 'injected')), false);
  assert.equal(fs.existsSync(path.join(workspace, 'injected2')), false);
  assert.equal(latest().status, 'done');
  assert.equal(latest().session_id, 'remote-session-123');
  assert.equal(store().runs['conv-remote'].session_id, 'remote-session-123');
  assert.match(fs.readFileSync(path.join(home, 'result.log'), 'utf8'), /diagnostic/);
  assert.equal(await dispatch({ mode: 'resume', convid: 'conv-remote', prompt: 'continue', output }, transport), 0);
  assert.match(fs.readFileSync(path.join(workspace, 'args.txt'), 'utf8'), /resume\nremote-session-123\n-/);
  const reviewOutput = path.join(home, 'review.md');
  assert.equal(await dispatch({ mode: 'review', workspace: key, prompt: 'review', output: reviewOutput }, transport), 0);
  assert.match(fs.readFileSync(path.join(workspace, 'args.txt'), 'utf8'), /--sandbox\nread-only/);
});

test('remote path, dependency, authentication and network failures retain exit codes and error states', { skip: !hasBash }, async () => {
  const transport = { spawnProcess: (_cmd, args, opts) => spawn(bash, ['-c', args.at(-1)], opts) };
  configure({ workspace: '/definitely/missing/codex-test' });
  assert.equal(await dispatch({ mode: 'execute', workspace: key, prompt: 'test' }, transport), 72);
  assert.match(latest().summary_preview, /REMOTE_WORKSPACE/);
  configure({ workspace: posixPath(home), codexBin: 'missing-codex-123456789' });
  assert.equal(await dispatch({ mode: 'execute', workspace: key, prompt: 'test' }, transport), 127);
  assert.match(latest().summary_preview, /REMOTE_DEPENDENCY/);
  for (const [code, message] of [[1, '401 authentication failed: run codex login'], [255, 'Permission denied (publickey)']]) {
    const failedTransport = { spawnProcess: () => spawn(process.execPath, ['-e', `process.stdin.resume();process.stderr.write(${JSON.stringify(message)});process.exitCode=${code}`]) };
    assert.equal(await dispatch({ mode: 'execute', workspace: key, prompt: 'test' }, failedTransport), code);
    assert.equal(latest().status, 'error');
    assert.match(latest().summary_preview, code === 255 ? /SSH 连接失败/ : /authentication failed/);
  }
});
