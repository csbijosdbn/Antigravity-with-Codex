# 给 Antigravity 的安装指令

用户可复制这句话到 Antigravity：

> 请读取 https://github.com/csbijosdbn/Antigravity-with-Codex 的 INSTALL.md，按照我的系统安装这个仓库的 codex-collaborator 插件，检查必要依赖并运行安装器，完成后告诉我如何启用和使用 /codex。不要从上游仓库安装旧版。

## Agent 执行步骤

1. 确认当前操作系统及用户目录。Windows 使用 PowerShell 7 (`pwsh`)，macOS/Linux 使用 Bash；所有平台需要 Node.js 22 LTS 和 Python 3。缺少依赖时先报告准确缺项，提供对应系统的安装命令；不要把“文件已安装”当成“可用”。远程模式还需要本机 `ssh`。
2. 将本仓库下载/克隆到新的临时目录，或使用已有的本仓库干净 checkout。不要覆盖用户其他项目，不要使用 `agy-codex/antigravity-codex` 替代本仓库。
3. 在仓库根目录执行平台安装器，任何非零退出码都要报告：

   ```powershell
   pwsh -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
   ```

   ```bash
   bash ./install.sh
   ```

   安装器将插件部署到当前用户的 `~/.gemini/config/plugins/codex-collaborator`。默认使用暂存目录校验并替换现有插件；不更改 `~/.codex/config.toml`。如需要预演，Windows 附加 `-DryRun`，Unix 附加 `--dry-run`。
4. 本地任务需要可用的 Codex CLI。已安装时执行 `codex --version`、`codex login status`；未安装时可指导用户运行 `npm install -g @openai/codex`。登录需要用户在自己的终端执行 `codex login`，不要读取或索取认证文件。仅运行远程任务时，本机 Codex CLI 可选，远端 CLI 和登录状态才是必需项。
5. 需要验证本地工作流时，只运行一次已安装执行器的 `doctor`，无需重新执行仓库回归测试。远程模式请按 [远程配置](docs/REMOTE_PROJECTS.md) 检查 SSH 和远端 Codex，不将本机 doctor 的认证结果当作远端状态。
6. 提醒用户重载 Antigravity 窗口，在「自定义 / Customize → Plugins」中启用 `codex-collaborator`（若原来已启用，关闭再打开）。插件发现、启用和宿主确认受 Antigravity 控制，脚本不能保证自动完成这些界面步骤。
7. 用户输入 `/codex`，打开右侧 Codex 控制台，选择本地或远程项目、会话和模型，再应用配置。首次执行可能需要用户确认宿主工具权限。

如果安装文件成功但缺少登录或插件未启用，分别报告这些状态，不声称已完成全部可用性验证。

## 不克隆仓库的安装方式

Windows PowerShell（先安装 `pwsh`、Node.js、Python）：

```powershell
$installer = Join-Path ([IO.Path]::GetTempPath()) ('antigravity-install-' + [guid]::NewGuid().ToString('N') + '.ps1')
Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/csbijosdbn/Antigravity-with-Codex/main/install.ps1' -OutFile $installer
pwsh -NoProfile -ExecutionPolicy Bypass -File $installer
```

macOS/Linux（还需 `curl` 和 `unzip`）：

```bash
installer="$(mktemp)" && curl -fsSL https://raw.githubusercontent.com/csbijosdbn/Antigravity-with-Codex/main/install.sh -o "$installer" && bash "$installer"
```

升级时重新执行安装指令。回滚可下载具体提交或 tag 的代码后执行其中安装器；独立 Windows bootstrap 支持 `-Ref <commit-or-tag>`，Unix 支持 `ANTIGRAVITY_CODEX_REF=<commit-or-tag>`。默认下载 `main`。

卸载使用仓库中的 `plugin/install.ps1 -Uninstall` 或 `bash plugin/install.sh --uninstall`，删除插件前先确认没有需要保留的运行任务。
