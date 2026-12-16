import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

export function fixture() {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'codex-remote-test-'));
  const globalState = {
    'remote-projects': [
      { id: 'project', hostId: 'host-a', remotePath: '/home/centos/same path', label: 'Remote A' },
      { id: 'project', hostId: 'host-b', remotePath: '/home/centos/same path', label: 'Remote B' },
      { id: 'missing', hostId: 'host-c', label: 'Needs configuration' },
    ],
    'codex-managed-remote-connections': [{ hostId: 'host-a', alias: 'test-a' }, { hostId: 'host-b', alias: 'test-b' }],
    'thread-project-assignments': { 'remote-session': { projectKind: 'remote', projectId: 'project' } },
    'thread-project-membership-host-ids': { 'remote-session': 'host-b' },
  };
  fs.writeFileSync(path.join(home, '.codex-global-state.json'), JSON.stringify(globalState));
  execFileSync(process.platform === 'win32' ? 'python' : 'python3', ['-c', `
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.executescript("""
CREATE TABLE projects (id TEXT, name TEXT, metadata TEXT);
CREATE TABLE project_roots (project_id TEXT, path TEXT);
CREATE TABLE threads (id TEXT, updated_at INTEGER, cwd TEXT, title TEXT, archived INTEGER, project_id TEXT);
INSERT INTO projects VALUES ('local', 'Local project', '{}');
INSERT INTO project_roots VALUES ('local', 'C:/local-project');
INSERT INTO threads VALUES ('local-session', 1000, 'C:/local-project', 'Local history', 0, 'local');
INSERT INTO threads VALUES ('remote-session', 2000, '/home/centos/same path', 'Remote history', 0, NULL);
""")
c.commit()
`, path.join(home, 'state_5.sqlite')]);
  return { home, globalState };
}

export const posixPath = value => value.replaceAll('\\', '/').replace(/^([A-Za-z]):/, (_, drive) => '/' + drive.toLowerCase());
