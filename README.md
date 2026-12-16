# Antigravity with Codex

让 Antigravity 负责需求与协作，通过 `/codex` 调用 Codex，在同一控制台选择本地项目或通过 SSH 操作远程项目。

这是基于 [agy-codex/antigravity-codex](https://github.com/agy-codex/antigravity-codex) 的独立扩展版本，保留 MIT 许可和上游贡献历史。当前版本 **1.5.0**。

## 让 Antigravity 安装

复制下面这段话到 Antigravity：

> 请读取 https://github.com/csbijosdbn/Antigravity-with-Codex 的 INSTALL.md，按照我的系统安装这个仓库的 codex-collaborator 插件，检查必要依赖并运行安装器，完成后告诉我如何启用和使用 /codex。不要从上游仓库安装旧版。

[完整安装说明](INSTALL.md) 包含 Windows、macOS/Linux 下载入口、升级与卸载方式。安装器部署到 `~/.gemini/config/plugins/codex-collaborator`；安装完成后重载 Antigravity，在自定义 / Plugins 中启用插件。Codex 登录和宿主权限确认仍由用户完成。

## 从仓库安装

```bash
git clone https://github.com/csbijosdbn/Antigravity-with-Codex.git
cd Antigravity-with-Codex
```

Windows（PowerShell 7）：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

macOS / Linux：

```bash
bash ./install.sh
```

依赖：Node.js 22 LTS、Python 3；Windows 需要 PowerShell 7，Unix 需要 Bash。本地执行需要本机 Codex CLI 和登录；远程执行需要本机 OpenSSH、远端 Codex CLI 和远端登录。独立下载安装脚本还会使用系统的下载/解压工具，详见安装说明。

## 远程项目

- 保留 Codex 桌面的 `projectKind == 'remote'` 项目记录与主机标识。
- 控制台区分本地/远程，展示主机、POSIX 工作区路径及连接状态。
- 两个平台执行器在本地目录操作前分流，通过 SSH 在远端运行 Codex CLI。
- 支持远程 execute / review / resume，回传 stdout JSONL、stderr、退出码、摘要与 session ID。
- 本地流程继续使用原有执行器。

[远程配置、配置文件示例与限制](docs/REMOTE_PROJECTS.md)。远程 Diff、fork、确认停止等功能暂不提供；本机缓存不包含远端历史正文。此版本没有进行真实 SSH/远端 Codex 联调。

## 项目结构

| 路径 | 用途 |
|---|---|
| `INSTALL.md` | 给 Antigravity 的可执行安装指南 |
| `install.ps1` / `install.sh` | 仓库安装与独立下载安装入口 |
| `plugin/` | 插件包、平台安装器、技能、控制台及执行器 |
| `docs/REMOTE_PROJECTS.md` | 远程设计、配置、限制和验收记录 |
| `tests/` | 原有回归测试与远程流程测试 |
| `docs/UPSTREAM_README.md` | 上游功能说明归档 |

## 验证记录

Windows 原有回归测试 94 项通过，新增远程测试 8 组通过；Edge 验证项目选择和远程会话绑定，无控制台错误。远程测试使用 SSH 传输替身和真实子进程，不代表真实远端验证。Linux/macOS 由 CI 运行；Git Bash + Windows Python 的 Unix 路径问题可在原上游代码复现。

测试命令和详细范围见 [远程说明](docs/REMOTE_PROJECTS.md)，发布变化见 [CHANGELOG](docs/CHANGELOG.md)。

## 来源与许可

上游：[agy-codex/antigravity-codex](https://github.com/agy-codex/antigravity-codex)。本仓库扩展远程项目支持并提供 Antigravity 安装入口。保留原 [MIT License](LICENSE)。这是社区插件，与 Google/OpenAI 无官方隶属关系。
