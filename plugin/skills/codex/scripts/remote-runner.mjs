import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { codexHome, isRemoteKey, readProjectCatalog, resolveRemoteProject, sshInvocation, remoteCommand } from './remote-projects.mjs';

const LOCAL_FALLTHROUGH = 200;
const statusFile = () => path.join(codexHome(), 'antigravity-codex-status.json');
const now = () => Math.floor(Date.now() / 1000);
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));

function readStore() {
  if (!fs.existsSync(statusFile())) return { schema_version: 2, runs: {} };
  const store = JSON.parse(fs.readFileSync(statusFile(), 'utf8'));
  return store.runs ? store : { schema_version: 2, runs: { [store.workspace || '__default__']: store } };
}

async function mutateStore(fn) {
  fs.mkdirSync(codexHome(), { recursive: true });
  const lock = statusFile() + '.write.lock';
  const deadline = Date.now() + 2500;
  let fd;
  while (fd === undefined) {
    try { fd = fs.openSync(lock, 'wx'); }
    catch (err) {
      if (err.code !== 'EEXIST' || Date.now() > deadline) throw new Error('Cannot acquire Codex status lock');
      try { if (Date.now() - fs.statSync(lock).mtimeMs > 15000) fs.unlinkSync(lock); } catch {}
      await delay(20);
    }
  }
  try {
    const store = readStore();
    fn(store);
    store.schema_version = 2;
    store.updated_at = now();
    const tmp = `${statusFile()}.tmp.${process.pid}`;
    fs.writeFileSync(tmp, JSON.stringify(store, null, 2));
    fs.renameSync(tmp, statusFile());
  } finally { fs.closeSync(fd); fs.unlinkSync(lock); }
}

export function parseArgs(argv) {
  if (argv[0] === '--powershell') {
    const values = JSON.parse(Buffer.from(argv[1], 'base64').toString('utf8'));
    const aliases = { WorkspaceDir: 'workspace', InputFile: 'input', OutputFile: 'output', SyncRunId: 'runid' };
    return Object.fromEntries(Object.entries(values).map(([k, v]) => [aliases[k] || k.toLowerCase(), v]));
  }
  const [mode, ...rest] = argv;
  const out = { mode };
  const positions = [];
  const switches = new Set(['last', 'worktree', 'structured', 'adversarial', 'quitapponlock', 'noqueueonlock', 'noisolate', 'verbose', 'all', 'unassigned', 'force', 'deletebranch', 'excludestate']);
  for (let i = 0; i < rest.length; i++) {
    if (!rest[i].startsWith('--')) { positions.push(rest[i]); continue; }
    let key = rest[i].slice(2).replaceAll('-', '');
    if (key === 'syncrunid') key = 'runid';
    out[key] = switches.has(key) ? true : rest[++i];
  }
  out.workspace ??= positions[0] || '';
  out.input ??= positions[1] || '';
  out.output ??= positions[2] || '';
  return out;
}

export function executionArgs(options, binding = {}) {
  if (!['execute', 'review', 'resume'].includes(options.mode)) throw new Error(`远程模式暂不支持 ${options.mode}；支持 execute / review / resume / set-status / list-sessions`);
  for (const name of ['worktree', 'structured', 'schema', 'image', 'base', 'quitapponlock', 'last']) {
    if (options[name] && (!Array.isArray(options[name]) || options[name].length)) throw new Error(`远程模式尚不支持 ${name}，已拒绝执行`);
  }
  const args = ['exec', '--json', '--color', 'never'];
  if (options.mode !== 'resume') args.push('--sandbox', options.mode === 'review' ? 'read-only' : 'workspace-write');
  const model = options.model || process.env.CODEX_MODEL || binding.model;
  const effort = options.effort || process.env.CODEX_EFFORT || binding.effort;
  const tier = options.tier || process.env.CODEX_TIER || binding.tier;
  if (model === 'antigravity-only' || binding.model === 'antigravity-only') throw new Error('Conversation is antigravity-only; refusing to invoke Codex');
  if (model) args.push('--model', model);
  if (effort) args.push('-c', `model_reasoning_effort=${JSON.stringify(effort)}`);
  if (tier) args.push('-c', `service_tier=${JSON.stringify(tier)}`);
  if (options.mode === 'resume') {
    const session = options.session || binding.session_id;
    if (!session || !/^[a-zA-Z0-9_-]+$/.test(session)) throw new Error('远程 resume 必须指定准确的 --session / -Session（不支持 --last）');
    args.push('resume', session);
  }
  args.push('-');
  return args;
}

export async function dispatch(options, { spawnProcess = spawn } = {}) {
  const conv = options.convid || process.env.CODEX_CONV_ID || options.runid || '';
  if (!['execute', 'review', 'resume', 'fork', 'set-status', 'list-sessions', 'show-session', 'init-shared', 'cleanup-worktree'].includes(options.mode)) return LOCAL_FALLTHROUGH;
  const binding = conv ? (readStore().runs[conv] || {}) : {};
  let key = options.projectkey || (isRemoteKey(options.workspace) ? options.workspace : '');
  if (!key && binding.projectKind === 'remote' && binding.status !== 'exited') {
    if (options.workspace && options.workspace !== binding.workspace) throw new Error('Workspace does not match the bound remote project; reselect the project');
    key = binding.project_key || binding.ws_key;
  }
  // A bare POSIX path on Windows can never select a known remote implicitly.
  if (!key && process.platform === 'win32' && String(options.workspace || '').startsWith('/')) {
    const matches = readProjectCatalog().projects.filter(p => p.projectKind === 'remote' && p.path === options.workspace);
    if (matches.length) throw new Error(`远程路径必须用项目 key 选择，不能作为本地目录: ${matches.map(p => p.key).join(', ')}`);
  }
  if (!key) return LOCAL_FALLTHROUGH;
  if (!isRemoteKey(key)) throw new Error('project-key must be remote://<hostId>/<projectId>');
  if (binding.projectKind === 'remote' && binding.status !== 'exited' && binding.project_key !== key && options.mode !== 'set-status') {
    throw new Error('Remote project does not match this conversation binding');
  }
  const runKey = `run-${now()}-${process.pid}`;
  let entry = { projectKind: 'remote', project_key: key, ws_key: key, workspace: binding.workspace || '',
    project_name: binding.project_name || key, conv_id: conv, binding_id: binding.binding_id || '', run_id: runKey,
    mode: options.mode, session_id: options.mode === 'execute' || options.mode === 'review' ? '' : (options.session || binding.session_id || ''), started_at: now(), updated_at: now(),
    model: options.model || process.env.CODEX_MODEL || binding.model || '', effort: options.effort || binding.effort || '', tier: options.tier || binding.tier || '' };
  async function update(fields) {
    entry = { ...entry, ...fields, updated_at: now() };
    await mutateStore(store => {
      store.runs[runKey] = entry;
      const parent = store.runs[conv];
      if (parent && parent.binding_id === entry.binding_id && parent.project_key === key && parent.status !== 'exited') {
        if (entry.session_id && !parent.session_id) parent.session_id = entry.session_id;
        parent.connection = entry.connection;
      }
      store.active_key = runKey;
    });
  }
  try {
    const project = resolveRemoteProject(key);
    entry = { ...entry, workspace: project.path, hostId: project.hostId, project_id: project.id, project_name: project.name, remote_target: project.remote.target };
    if (options.mode === 'set-status') {
      if (!conv) throw new Error('Remote set-status requires --run-id / -RunId');
      await mutateStore(store => {
        if (Object.values(store.runs).some(r => r.conv_id === conv && ['running', 'stopping'].includes(r.status))) throw new Error('Task is still running');
        store.runs[conv] = { ...entry, run_id: conv, status: options.status || 'ready', connection: project.connection,
          session_title: options.sessiontitle || '', binding_id: `bind-${Date.now()}-${process.pid}` };
        store.active_key = conv;
      });
      return 0;
    }
    if (options.mode === 'list-sessions') {
      console.log(JSON.stringify({ project: key, sessions: project.sessions, note: '仅列出本机缓存的远端会话；远端 resume 使用准确 session ID' }, null, 2));
      return 0;
    }
    const args = executionArgs(options, binding);
    // resume otherwise reuses the saved session cwd, even after the shell cd.
    args.splice(1, 0, "-C", project.path);
    if (options.prompt && options.input && options.input !== '-') throw new Error('Input file and prompt are mutually exclusive');
    let prompt = options.prompt || (options.input ? fs.readFileSync(options.input, 'utf8') : '');
    if (!prompt.trim()) throw new Error('Missing prompt or local input file');
    prompt = `${options.mode === 'review' ? (options.adversarial ? 'Perform an adversarial read-only code review. Do not modify files.' : 'Perform a read-only code review. Do not modify files.') : 'Implement the requested task and run relevant checks.'} Do not commit or push unless explicitly requested.\n\n${prompt}`;
    const output = options.output ? path.resolve(options.output) : path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'codex-remote-')), 'last_message.md');
    if (options.mode === 'review' && fs.existsSync(output)) throw new Error('Refusing to overwrite existing output in review mode');
    fs.mkdirSync(path.dirname(output), { recursive: true });
    const artifactOutput = options.mode === 'review' ? path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'codex-remote-review-')), 'last_message.md') : output;
    const base = artifactOutput.replace(/\.[^./\\]+$/, '');
    const events = base + '.events.jsonl';
    const log = base + '.log';
    const sessionFile = base + '.session_id';
    fs.writeFileSync(events, ''); fs.writeFileSync(log, '');
    // Never leave a stale success summary/session sidecar after a failed invocation.
    if (options.mode !== 'review') fs.writeFileSync(output, '');
    fs.writeFileSync(sessionFile, '');
    await mutateStore(store => {
      if (Object.values(store.runs).some(r => r.project_key === key && r.status === 'running' && ((conv && r.conv_id === conv) || (entry.session_id && r.session_id === entry.session_id)))) {
        throw new Error('Remote task/session is already running');
      }
      entry = { ...entry, status: 'running', runner_pid: process.pid, events_file: events, connection: { status: 'connecting', message: '正在建立 SSH 连接' } };
      const parent = store.runs[conv];
      if (parent && parent.binding_id === entry.binding_id && parent.project_key === key && options.mode !== 'resume') parent.session_id = '';
      store.runs[runKey] = entry; store.active_key = runKey;
    });
    const invocation = sshInvocation(project, remoteCommand(project, args));
    let stderrTail = '', lineBuffer = '', summary = '', usage = '', failedEvent = '';
    let connected = false, completed = false;
    const child = spawnProcess(invocation.command, invocation.args, { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });
    child.stdout.setEncoding('utf8'); child.stderr.setEncoding('utf8');
    const consume = line => {
      try {
        const event = JSON.parse(line);
        connected = true;
        if (event.type === 'thread.started' && typeof event.thread_id === 'string') entry.session_id = event.thread_id;
        if (event.type === 'item.completed' && event.item?.type === 'agent_message') summary = event.item.text || summary;
        if (event.type === 'turn.completed') { completed = true; usage = JSON.stringify(event.usage || {}); }
        if (event.type === 'turn.failed' || event.type === 'error') failedEvent = event.error?.message || event.message || event.type;
      } catch { /* Unknown/non-JSON stdout remains available in the event log. */ }
    };
    child.stdout.on('data', chunk => {
      fs.appendFileSync(events, chunk);
      lineBuffer += chunk;
      const lines = lineBuffer.split('\n'); lineBuffer = lines.pop(); lines.forEach(consume);
      if (options.verbose || options.verboseoutput || process.env.CODEX_VERBOSE === '1') process.stdout.write(chunk);
    });
    child.stderr.on('data', chunk => { fs.appendFileSync(log, chunk); stderrTail = (stderrTail + chunk).slice(-12000); process.stderr.write(chunk); });
    child.stdin.on('error', () => {}); // Early SSH refusal can close stdin before the prompt is sent.
    let progressError;
    let heartbeatBusy = false;
    const heartbeat = setInterval(async () => {
      if (heartbeatBusy) return;
      heartbeatBusy = true;
      try { await update({ connection: { status: connected ? 'connected' : 'connecting', message: connected ? '远端 Codex 正在执行' : '正在建立 SSH 连接' } }); }
      catch (err) { progressError = err; }
      finally { heartbeatBusy = false; }
    }, 2000);
    let spawnError;
    const result = new Promise(resolve => {
      child.once('error', err => { spawnError = err; });
      child.once('close', (code, signal) => resolve({ code, signal }));
    });
    child.stdin.end(prompt, 'utf8');
    const { code, signal } = await result;
    clearInterval(heartbeat);
    while (heartbeatBusy) await delay(20);
    if (lineBuffer) consume(lineBuffer);
    const exitCode = spawnError ? 127 : (code ?? 1);
    if (exitCode === 0 && !completed) failedEvent ||= '远端未返回 turn.completed 事件；请确认 CLI 支持 exec --json';
    const error = spawnError ? `SSH client failed: ${spawnError.message}` : exitCode === 255
      ? `SSH 连接失败或中断：请检查主机、known_hosts、密钥/agent 和网络。远端任务是否仍运行需在远端确认。\n${stderrTail}`
      : (exitCode !== 0 || failedEvent) ? `远端 Codex 执行失败 (exit ${exitCode}${signal ? ', ' + signal : ''})；检查远端路径、CLI 依赖及 codex login 状态。\n${failedEvent || stderrTail}` : '';
    if (entry.session_id) fs.writeFileSync(sessionFile, entry.session_id + '\n');
    if (!error && summary) fs.writeFileSync(output, summary + '\n');
    await update({ status: error ? 'error' : 'done', runner_pid: null, finished_at: now(), duration_s: now() - entry.started_at,
      exit_code: exitCode || (failedEvent ? 1 : 0), usage, summary_preview: (error || summary).slice(0, 4000),
      connection: { status: error ? 'error' : 'completed', message: error || '远端执行完成（SSH 已关闭）' } });
    if (progressError) console.error(`Status update warning: ${progressError.message}`);
    if (error) console.error(error); else console.log(summary || '远端任务完成，详情见事件日志。');
    console.log(`Artifacts: ${output}\nEvents: ${events}\nStderr: ${log}`);
    return exitCode === LOCAL_FALLTHROUGH ? 1 : (exitCode || (failedEvent ? 1 : 0));
  } catch (err) {
    await update({ status: 'error', runner_pid: null, finished_at: now(), exit_code: 2, summary_preview: err.message,
      connection: { status: 'error', message: err.message } });
    throw err;
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    if (process.argv[2] === '--list-remote') {
      for (const p of readProjectCatalog().projects.filter(p => p.projectKind === 'remote')) {
        console.log(`- [remote] ${p.name} | ${p.key} | ${p.path} | ${p.connection.message}`);
      }
    } else process.exitCode = await dispatch(parseArgs(process.argv.slice(2)));
  } catch (err) { console.error(`ERROR: ${err.message}`); process.exitCode = 2; }
}
