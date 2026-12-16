# Codex 远程项目（SSH）

控制台现在同时保留本地与 `projectKind == 'remote'` 项目。远程任务由本机 OpenSSH 客户端连接远端，在远端工作区运行远端 Codex CLI。不会挂载目录，也不会把 `/home/...` 交给 Windows `Push-Location`。

## 原链路与改造

原链路：`server.mjs` 内嵌 Python 读取 `state_5.sqlite` 及全局状态 → `index.html` 选择项目/会话 → `/api/bind` 写入 `antigravity-codex-status.json` → Antigravity 调用 `run-codex.ps1` 或 `run-codex.sh` → 本地 Codex CLI。后端原先丢弃远程会话分配记录，两个执行器都会验证/切换本地目录；历史、Diff、重命名、停止也依赖本机。

现在项目目录解析集中到 `project-catalog.py`。控制台与两个脚本共用 `remote-projects.mjs`；脚本在任何本地目录操作或 CLI 查找之前调用 `remote-runner.mjs` 分流，本地项目继续原有执行流程。

数据来源是本机实际观测到的 Codex 记录，不是稳定公开 API：

- `.codex-global-state.json`，及新版本 `.codex-global-state.sqlite` 的 `settings` 表（SQLite 同名键优先，读取失败回退 JSON）。
- `remote-projects`：`id / hostId / remotePath / label`。
- `codex-managed-remote-connections`：`hostId / alias / hostname / sshPort / identity`，可选 `username`。
- `thread-project-assignments`：`projectKind / projectId`；结合 `thread-project-membership-host-ids` 分配到正确主机。
- `state_5.sqlite` 的 `projects / project_roots / threads`，以及项目 `metadata` 中明确标注的远程类型。

远程项目 key 为 `remote://<URL 编码的 hostId>/<URL 编码的 projectId>`，路径单独保存。同一路径、同一项目 ID 在不同主机上不会被合并。缺失字段的项目仍显示为“未配置”，执行时给出具体错误，不猜测主机、不降级到本机执行。

## 依赖与配置

本机：Node.js 18+、Python 3（标准库 SQLite）、OpenSSH `ssh`。远端：POSIX shell、可用的 Codex CLI，支持 `exec --json`、`-C`、`--sandbox`，续聊还需支持 `exec resume`。远端应单独完成 `codex login`，并按需信任工作区。插件不会复制本机凭据、插件配置或 SSH 私钥。

默认直接使用已记录的 SSH alias；alias 对应本机 `~/.ssh/config`，可在其中设置 `HostName / User / IdentityFile / ProxyJump`。`identity` 仅按本机密钥文件路径解释；其它格式请显式覆盖。

可创建 `$CODEX_HOME/antigravity-codex-remotes.json`（默认 `~/.codex/antigravity-codex-remotes.json`）：

```json
{
  "version": 1,
  "projects": {
    "remote://your-host-id/your-project-id": {
      "target": "my-linux-host",
      "user": "centos",
      "port": 22,
      "identityFile": "C:/Users/you/.ssh/id_ed25519",
      "workspace": "/home/centos/my project",
      "codexBin": "/home/centos/.local/bin/codex",
      "codexHome": "/home/centos/.codex",
      "connectTimeout": 10
    }
  }
}
```

所有覆盖项均可省略。`target` 默认取 alias/hostname，`codexBin` 默认 `codex`，`connectTimeout` 默认 10 秒（允许 1–120）。`codexHome` 省略时使用远端自己的默认位置。`workspace` 必须为绝对 POSIX 路径，不展开 `~` 或环境变量；`codexBin` 是一个可执行文件名或绝对路径，不能在其中附加参数。使用 nvm 等安装时，非交互 SSH 的 PATH 可能没有 Codex，宜配置绝对路径。

| 配置项/环境变量 | 作用 |
|---|---|
| `CODEX_REMOTE_CONFIG`（新增） | 覆盖上述 JSON 配置文件的本机路径 |
| `CODEX_HOME`（已有） | 本机 Codex 记录和控制台状态目录，不自动传到远端 |
| `CODEX_MODEL / CODEX_EFFORT / CODEX_TIER`（已有） | 远端执行也支持；显式参数优先，其次环境变量，再次会话绑定 |
| `CODEX_CONV_ID`（已有） | 未传 `--conv-id / -ConvId` 时的绑定标识 |
| `--project-key / -ProjectKey`（新增） | 显式选择远程 key；也可直接把 key 放在工作区位置 |

SSH 使用参数数组启动，不经过本机 shell；启用 `BatchMode=yes` 和 `StrictHostKeyChecking=yes`。请先在自己的终端完成主机指纹确认和密钥/agent 配置。不支持在控制台交互输入 SSH 密码，不自动接受未知指纹。

## 调用示例

先通过控制台选择远程项目并应用配置，或使用 `list-projects` 查看 key：

```powershell
pwsh -NoProfile -File plugin/skills/codex/scripts/run-codex.ps1 list-projects
pwsh -NoProfile -File plugin/skills/codex/scripts/run-codex.ps1 execute 'remote://host-id/project-id' -Prompt '检查项目并修复指定问题' -ConvId 'conv-your-chat-id'
pwsh -NoProfile -File plugin/skills/codex/scripts/run-codex.ps1 resume 'remote://host-id/project-id' -Session 'exact-session-id' -Prompt '继续修复' -ConvId 'conv-your-chat-id'
```

```bash
bash plugin/skills/codex/scripts/run-codex.sh review 'remote://host-id/project-id' --prompt '只读审查当前改动' --conv-id 'conv-your-chat-id'
```

任务文件和输出文件参数始终是**本机文件**；只有项目路径属于远端。提示词通过 SSH stdin 传输，远端 shell 对路径及 CLI 参数分别做 POSIX 单引号转义。远端先 `cd` 校验目录、查找 Codex，再 `exec codex exec -C <远端目录> --json ... -`；`-C` 也防止 resume 误用会话原来保存的其他目录。

执行模式采用 `workspace-write`，审查采用 `read-only`，resume 沿用会话权限。远端加载远端自己的 Codex 配置；本机隔离开关不用于传送本机配置。stdout JSONL、stderr、最终摘要和 session ID 分别保存为 `.events.jsonl / .log / .md / .session_id`，控制台实时读取本机事件缓存。连接状态区分已配置、连接中、执行中、完成和错误；“已配置”不代表已验证认证。

## 限制

- 这是 SSH 上运行 Codex CLI 的通道，不是 Codex Desktop 私有远程控制协议；托管环境若不能通过 SSH 访问，需要另行适配。
- 远端会话必须位于相同主机、用户和远端 `CODEX_HOME`，与远端 CLI 格式兼容。列表仅展示本机已缓存的远端会话；不会下载远端历史正文或扫描远端 SQLite。新任务的 session ID 会回填绑定，之后可原位续聊。
- 不自动处理远端桌面的 active-writer 锁，也不执行本机 `queue`、退出桌面或 fork 回退。发生冲突须在远端释放写锁后重试。
- 远程 `fork / --last / --worktree / --image / --schema / --structured / --base / --quit-app-on-lock / init-shared / cleanup-worktree / show-session` 明确拒绝，避免把本机文件参数混入远端。`--adversarial` 仅强化只读审查提示词。
- 控制台不读取本机 Git 目录来显示远端 Diff；可请求远端任务运行 `git diff`。重命名只修改本机控制台标题，不写本机同 ID 的线程记录。额度/认证不展示成本机凭据的结果。
- 不提供“已确认停止”的远端取消操作。SSH 中断不保证远端进程被杀死；连接错误会提示到远端确认任务是否仍运行。需取消时请在远端终端操作。
- `antigravity-only` 继续禁止调用 Codex；选择远程项目不赋予 Antigravity 本地工具访问远端文件的能力。

## 自测与真实联调

```text
node --test tests/remote-projects.test.mjs
pwsh -NoProfile -File tests/test-run-codex.ps1
bash tests/test-run-codex.sh                 # 在 Linux/macOS 运行
python tests/check-docs.py
node tests/remote-console.browser.mjs        # 需 Playwright + Chromium
```

浏览器测试可用 `TEST_BROWSER_CHANNEL=msedge` 或 `chrome`，截图保存在 `tests/artifacts/`。远程测试在独立临时 Codex Home 创建真实 SQLite/JSON 记录，用真实子进程和 POSIX shell 验证转义、stdin、输出、续聊和失败状态；仅 SSH 网络传输和模型执行使用替身。Windows 的 POSIX shell 测试需 Git Bash，可用 `TEST_BASH` 指定路径。

真实远端仍需确认：SSH 密钥/agent/ProxyJump、主机指纹、非交互 PATH、CLI 版本、远端登录过期、目录权限、原有桌面会话续聊和写锁冲突、断网后的远端进程行为。最小烟测：先 review 一句只读目录摘要，再 execute 创建一个临时验收文件，最后使用返回的 session ID resume，核对远端文件与本机日志，并在远端清理验收文件。

## 文件清单

- `plugin/skills/codex/scripts/project-catalog.py`：统一读取项目和缓存会话。
- `plugin/skills/codex/scripts/remote-projects.mjs`：配置、标识、校验、SSH 参数和远端命令。
- `plugin/skills/codex/scripts/remote-runner.mjs`：远程策略、事件、状态、摘要和错误处理。
- `plugin/skills/codex/scripts/run-codex.ps1`、`run-codex.sh`：提前分流，保留本地实现。
- `plugin/sidecars/codex-console/server.mjs`、`index.html`：选择、绑定、显示、历史/Diff/重命名/停止边界。
- `plugin/install.ps1`、`install.sh`：开发链接模式包含新增运行文件。
- `plugin/skills/codex/SKILL.md`、`plugin/rules/AGENTS.md`：让宿主沿用远程 key 和绑定，避免执行本地目录操作。
- `tests/remote-fixture.mjs`、`remote-projects.test.mjs`、`remote-console.browser.mjs`：回归验证；`.github/workflows/ci.yml`：自动运行远程测试。

## 本机验收记录（2026-12-16）

- Windows 原有回归套件：94 项通过，0 失败。
- 新增远程测试：8 组通过，0 失败；最终输出见 `tests/artifacts/remote-tests.txt`。
- Edge 浏览器实测：项目选择、远程会话绑定、主机/路径/状态展示通过，无 console/page 错误；3 张截图位于 `tests/artifacts/`。
- JavaScript、Python、PowerShell、Bash 语法检查和 Git whitespace 检查通过。
- Git Bash + Windows Python 运行 Unix 套件时有 7 个路径相关断言失败，并在 worktree 路径转换处提前退出；未修改的 main 分支在同一环境复现相同 7 项及退出点，因此不作为 Linux/macOS 已通过的证据。原生 Linux/macOS 仍需 CI 运行。
- 未连接真实远端或调用真实模型。按用户要求停止扩大测试范围；真实 SSH/认证/远端会话联调项保留在上述清单。
