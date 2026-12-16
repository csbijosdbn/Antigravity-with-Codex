// npm install --no-save playwright; npx playwright install chromium
import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { spawn } from 'node:child_process';
import { fixture } from './remote-fixture.mjs';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const { home } = fixture();
const port = 18973;
const server = spawn(process.execPath, ['plugin/sidecars/codex-console/server.mjs'], {
  env: { ...process.env, CODEX_HOME: home, CODEX_CONSOLE_STANDALONE: '1', PORT: String(port) },
  stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true,
});
let browser;
try {
  await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('Server startup timeout')), 10000);
    server.once('error', reject);
    server.once('exit', code => reject(new Error(`Server exited ${code}`)));
    server.stdout.on('data', chunk => { if (String(chunk).includes('listening')) { clearTimeout(timer); resolve(); } });
  });
  browser = await chromium.launch(process.env.TEST_BROWSER_CHANNEL ? { channel: process.env.TEST_BROWSER_CHANNEL } : {});
  const page = await browser.newPage({ viewport: { width: 520, height: 980 } });
  const errors = [];
  page.on('pageerror', err => errors.push(err.message));
  page.on('console', message => { if (message.type() === 'error') errors.push(message.text()); });
  // Only the host integration is simulated; project APIs and status persistence are real.
  await page.route('**/preload.js', route => route.fulfill({ contentType: 'text/javascript', body: `
window.sentMessages = [];
window.sidecar = { conversationId: 'browser-test', getWorkspaceUris: async () => [],
  agent: { sendMessage: async message => window.sentMessages.push(message) } };
` }));
  await page.goto(`http://127.0.0.1:${port}`);
  const artifacts = path.resolve('tests/artifacts'); fs.mkdirSync(artifacts, { recursive: true });
  await page.getByRole('button', { name: /Remote B.*远程/ }).waitFor();
  await page.screenshot({ path: path.join(artifacts, 'remote-project-picker.png'), fullPage: true });
  assert.match(await page.locator('#cfgTree').textContent(), /本地/);
  await page.getByRole('button', { name: /Remote B.*远程/ }).click();
  await page.getByRole('button', { name: /Remote history/ }).click();
  await page.screenshot({ path: path.join(artifacts, 'remote-project-selected.png'), fullPage: true });
  await page.getByRole('button', { name: '应用配置' }).click();
  await page.waitForFunction(() => window.sentMessages.length === 1);
  const status = await (await page.request.get(`http://127.0.0.1:${port}/api/status?conv=conv-browser-test`)).json();
  assert.equal(status.state.project_key, 'remote://host-b/project');
  assert.equal(status.state.workspace, '/home/centos/same path');
  assert.equal(status.state.session_id, 'remote-session');
  assert.equal(status.state.hostId, 'host-b');
  assert.equal(status.state.projectKind, 'remote');
  assert.equal(status.transcript.items.length, 0);
  const message = await page.evaluate(() => window.sentMessages[0]);
  assert.match(message, /remote:\/\/host-b\/project/);
  assert.match(message, /远端历史正文未导入/);
  await page.locator('#projectKv').getByText(/远程 SSH/).waitFor();
  await page.screenshot({ path: path.join(artifacts, 'remote-project-bound.png'), fullPage: true });
  const diff = await (await page.request.get(`http://127.0.0.1:${port}/api/diff?workspace=remote%3A%2F%2Fhost-b%2Fproject`)).json();
  assert.equal(diff.ok, false); assert.match(diff.error, /远程项目/);
  assert.deepEqual(errors, []);
  console.log('PASS: browser picker → remote session → binding → remote status; no console errors.');
} finally {
  await browser?.close();
  server.kill();
}
