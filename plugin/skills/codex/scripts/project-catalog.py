import datetime, json, os, sqlite3, sys
sdb, codex_dir = sys.argv[1], sys.argv[2]
# Read only documented/observed project keys; never expose authentication records.
from urllib.parse import quote
from pathlib import Path
warnings = []
gd = {}
gjson = os.path.join(codex_dir, '.codex-global-state.json')
gdb = os.path.join(codex_dir, '.codex-global-state.sqlite')
if os.path.exists(gjson):
  try:
    with open(gjson, encoding='utf-8') as f: gd = json.load(f)
    if not isinstance(gd, dict): gd = {}
  except Exception: warnings.append('Cannot read global project JSON')
if os.path.exists(gdb):
  try:
    with sqlite3.connect(Path(gdb).as_uri() + '?mode=ro', uri=True) as gc:
      for k, v in gc.execute('SELECT key, value FROM settings'):
        if k in ('thread-project-assignments', 'app-server-project-id-by-legacy-project-id-by-host',
                 'projectless-thread-ids', 'remote-projects', 'codex-managed-remote-connections',
                 'thread-project-membership-host-ids'):
          try: gd[k] = json.loads(v)
          except Exception: warnings.append('Invalid project setting: ' + k)
  except Exception: warnings.append('Cannot read global project SQLite; using JSON fallback')
tpa = gd.get('thread-project-assignments', {})
if not isinstance(tpa, dict): tpa = {}
projectless = gd.get('projectless-thread-ids', [])
if not isinstance(projectless, list): projectless = []
legacy_to_app = {}
by_host = gd.get('app-server-project-id-by-legacy-project-id-by-host', {})
if isinstance(by_host, dict):
  # Remote IDs must never be flattened into the local namespace.
  for host, mapping in by_host.items():
    if host in ('local', 'localhost') and isinstance(mapping, dict): legacy_to_app.update(mapping)
conn = sqlite3.connect(Path(sdb).as_uri() + '?mode=ro', uri=True) if os.path.exists(sdb) else sqlite3.connect(':memory:')

cur = conn.cursor()
tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
projects = []
metadata_remotes = []
app_id_to_idx, legacy_id_to_idx, root_to_idx = {}, {}, {}
if {'projects','project_roots'}.issubset(tables):
  p_cols = {r[1] for r in cur.execute('PRAGMA table_info(projects)').fetchall()}
  pr_cols = {r[1] for r in cur.execute('PRAGMA table_info(project_roots)').fetchall()}
  p_ord = 'ORDER BY p.position ASC' if 'position' in p_cols else 'ORDER BY p.name ASC'
  pr_ord = 'ORDER BY pr.position ASC' if 'position' in pr_cols else ''
  meta_expr = "COALESCE(p.metadata, '{}')" if 'metadata' in p_cols else "'{}'"
  p_rows = cur.execute(f'SELECT p.id, p.name, {meta_expr} FROM projects p {p_ord}').fetchall()
  pr_rows = cur.execute(f'SELECT pr.project_id, pr.path FROM project_roots pr {pr_ord}').fetchall()
  roots_by_pid = {}
  for pid, rp in pr_rows:
    if rp: roots_by_pid.setdefault(pid, []).append(rp)
  for pid, name, meta_s in p_rows:
    rps = roots_by_pid.get(pid, [])
    try: meta = json.loads(meta_s or '{}')
    except Exception: meta = {}
    if isinstance(meta, dict) and meta.get('projectKind') == 'remote':
      metadata_remotes.append({'id': pid, 'name': name, 'hostId': meta.get('hostId'), 'remotePath': meta.get('remotePath') or (rps[0] if rps else '')})
      continue
    if not name or not rps: continue
    idx = len(projects)
    projects.append({'id': pid, 'projectKind': 'local', 'name': name, 'path': rps[0], 'sessions': [], '_pos': idx, '_latest': 0})
    app_id_to_idx[pid] = idx
    try:
      lid = json.loads(meta_s or '{}').get('codex.localProjectId')
      if lid: legacy_id_to_idx[lid] = idx
    except Exception: pass
    rp0 = rps[0]
    root_to_idx[rp0.rstrip('\\/')] = idx
    try: root_to_idx[os.path.realpath(rp0).rstrip('\\/')] = idx
    except Exception: pass
# Resolve legacy IDs only to projects present in the local app-server DB.
# Remote assignments below use their separate (host, project) namespace.
if isinstance(by_host, dict):
  for mapping in by_host.values():
    if isinstance(mapping, dict):
      for lid, aid in mapping.items():
        if isinstance(aid, str) and aid in app_id_to_idx: legacy_id_to_idx[lid] = app_id_to_idx[aid]
remote_indices = {}
connections = gd.get('codex-managed-remote-connections', [])
if not isinstance(connections, list): connections = []
connections = {c.get('hostId'): c for c in connections if isinstance(c, dict) and isinstance(c.get('hostId'), str)}
def add_remote(p):
  pid = str(p.get('id') or '')
  host = str(p.get('hostId') or '')
  identity = (host, pid)
  if identity in remote_indices: return remote_indices[identity]
  key = 'remote://' + quote(host, safe='') + '/' + quote(pid, safe='')
  c = connections.get(host, {})
  # identity is a key-file path in managed SSH records, never private-key contents.
  remote = {k: c[k] for k in ('alias', 'hostname', 'sshPort', 'identity', 'username') if isinstance(c.get(k), (str, int))}
  idx = len(projects)
  projects.append({'id': pid, 'hostId': host, 'key': key, 'projectKind': 'remote',
    'name': str(p.get('label') or p.get('name') or pid or 'Unnamed remote project'),
    'path': str(p.get('remotePath') or ''), 'remote': remote, 'sessions': [], '_pos': idx, '_latest': 0})
  remote_indices[identity] = idx
  return idx
remote_records = gd.get('remote-projects', [])
if isinstance(remote_records, dict): remote_records = list(remote_records.values())
if isinstance(remote_records, list):
  for p in remote_records:
    if isinstance(p, dict): add_remote(p)
for p in metadata_remotes:
  add_remote(p)
host_membership = gd.get('thread-project-membership-host-ids', {})
if not isinstance(host_membership, dict): host_membership = {}
has_desktop_projects = len(projects) > 0
home_raw = os.path.expanduser('~').rstrip('\\/')
try: home_real = os.path.realpath(home_raw).rstrip('\\/') if home_raw else ''
except Exception: home_real = home_raw
unassigned = []
if 'threads' in tables:
  cols = {r[1] for r in cur.execute('PRAGMA table_info(threads)').fetchall()}
  title_parts = [f"NULLIF({c}, '')" for c in ('name', 'title', 'preview') if c in cols]
  title_expr = f"COALESCE({', '.join(title_parts)}, '')" if title_parts else "''"
  ts_expr = 'COALESCE(NULLIF(recency_at, 0), updated_at)' if 'recency_at' in cols else 'updated_at'
  pid_expr = "COALESCE(project_id, '')" if 'project_id' in cols else "''"
  flts = []
  if 'model' in cols: flts.append("COALESCE(model, '') != 'codex-auto-review'")
  if 'thread_source' in cols: flts.append("COALESCE(thread_source, '') NOT IN ('guardian_review', 'subagent')")
  if 'source' in cols:
    flts.append("COALESCE(source, '') NOT LIKE '%subagent%'")
    if 'name' in cols: flts.append("(COALESCE(source, '') != 'exec' OR COALESCE(name, '') != '')")
    else: flts.append("COALESCE(source, '') != 'exec'")
  flt_sql = ('AND ' + ' AND '.join(flts)) if flts else ''
  rows = cur.execute(f"SELECT id, {ts_expr}, COALESCE(cwd, ''), {title_expr}, {pid_expr} FROM threads WHERE archived = 0 {flt_sql} ORDER BY {ts_expr} DESC").fetchall()
  for sid, ts, cwd_v, title, t_pid in rows:
    pidx = -1
    a = tpa.get(sid)
    if isinstance(a, dict) and (a.get('projectId') or a.get('projectKind') == 'remote'):
      if a.get('projectKind') == 'remote':
        host = a.get('hostId') or host_membership.get(sid) or ''
        matches = [i for (h, pid), i in remote_indices.items() if pid == a.get('projectId') and (not host or h == host)]
        pidx = matches[0] if len(matches) == 1 else add_remote({'id': a.get('projectId'), 'hostId': host, 'remotePath': cwd_v})
      else:
        pidx = legacy_id_to_idx.get(a['projectId'], app_id_to_idx.get(a['projectId'], -1))
    if pidx < 0 and t_pid:
      pidx = app_id_to_idx.get(t_pid, legacy_id_to_idx.get(t_pid, -1))
    if pidx < 0 and sid not in projectless:
      n1 = (cwd_v or '').rstrip('\\/')
      try: n2 = os.path.realpath(cwd_v).rstrip('\\/') if cwd_v else ''
      except Exception: n2 = n1
      pidx = root_to_idx.get(n1, root_to_idx.get(n2, -1))
      if pidx < 0 and (not has_desktop_projects) and n1 and n1 not in ('/', home_raw, home_real) and n2 not in ('/', home_raw, home_real):
        pname = os.path.basename(n1) or n1
        if pname and not pname.endswith(':'):
          pidx = len(projects)
          projects.append({'name': pname, 'path': n1, 'sessions': [], '_pos': pidx, '_latest': 0})
          root_to_idx[n1] = pidx
          if n2: root_to_idx[n2] = pidx
    dt = datetime.datetime.fromtimestamp(ts).strftime('%m-%d %H:%M') if isinstance(ts, (int, float)) and ts > 0 else ''
    item = {'id': sid, 'time': dt, 'updated_at': ts, 'cwd': cwd_v or '', 'title': ' '.join(str(title or '').split())[:64] or sid[:12]}
    if pidx >= 0:
      projects[pidx]['sessions'].append(item)
      if isinstance(ts, (int, float)) and ts > projects[pidx]['_latest']:
        projects[pidx]['_latest'] = ts
    elif len(unassigned) < 500:
      unassigned.append(item)
projects.sort(key=lambda p: (-(p['_latest'] or 0), p['_pos']))
for p in projects:
  p.pop('_pos', None)
  p.pop('_latest', None)
conn.close()
print(json.dumps({'projects': projects, 'unassigned': unassigned, 'warnings': warnings}, ensure_ascii=False))
