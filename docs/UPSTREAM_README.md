> 上游 README 归档；本分支安装请使用 [INSTALL.md](../INSTALL.md)。

<p align="center">
  <img src="./assets/logo.svg" width="112" height="112" alt="antigravity-codex logo" />
</p>

<h1 align="center">antigravity-codex</h1>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/slogan-dark-v3.svg" />
    <source media="(prefers-color-scheme: light)" srcset="./assets/slogan-light-v3.svg" />
    <img src="./assets/slogan-light-v3.svg" width="590" alt="/codex is all you need." />
  </picture>
</p>

<p align="center">
  <strong>Gemini（Antigravity）聊需求、写方案、把关<br />GPT（Codex）改代码、跑测试<br />让 Codex 老用户在 Antigravity 里无缝衔接原有项目与对话</strong>
</p>

<p align="center">
  简体中文 | <a href="./README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/agy-codex/antigravity-codex/actions/workflows/ci.yml">
    <img src="https://github.com/agy-codex/antigravity-codex/actions/workflows/ci.yml/badge.svg" alt="CI" />
  </a>
  <a href="./LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" />
  </a>
  <img src="https://img.shields.io/badge/Platform-macOS%20%7C%20Linux%20%7C%20Windows-lightgrey.svg" alt="Platforms" />
</p>

> [!NOTE]
> 本项目为独立开源社区作品，与 Google、Antigravity 或 OpenAI 无官方关联或背书。安全边界与版本记录见 [SECURITY.md](./SECURITY.md) 和 [CHANGELOG.md](./CHANGELOG.md)。

---

## 1. 一句话安装

> **前提**：本机已安装 **Google Antigravity** 与 **OpenAI Codex CLI**（已运行 `codex login` 登录）。

> [!TIP]
> **直接打开 Antigravity，复制下面这句话发送即可自动完成安装：**
> ```text
> Gemini，帮我安装一下 github 项目 agy-codex/antigravity-codex
> ```
> 安装完成后，在任意对话里输入 **`/codex`** 即可开始使用。

<details>
<summary>手动终端安装（macOS / Linux / Windows）与升级/回滚命令</summary>

**macOS / Linux：**
```bash
git clone https://github.com/agy-codex/antigravity-codex.git
cd antigravity-codex
../plugin/install.sh --dry-run   # 可选：先预演将修改的文件路径
../plugin/install.sh
# 一键体检：
~/.gemini/config/plugins/codex-collaborator/skills/codex/scripts/run-codex.sh doctor
# 随时一键干净卸载：../plugin/install.sh --uninstall
```

**Windows (PowerShell 7+ / `pwsh`)：**
```powershell
git clone https://github.com/agy-codex/antigravity-codex.git
cd antigravity-codex
.\plugin\install.ps1 -DryRun    # 可选：先预演将修改的文件路径
.\plugin\install.ps1
# 一键体检：
pwsh -NoProfile -File "$HOME\.gemini\config\plugins\codex-collaborator\skills\codex\scripts\run-codex.ps1" doctor
# 随时一键干净卸载：.\plugin\install.ps1 -Uninstall
```

> **升级与回滚**：更新时进入仓库执行 `git pull && ../plugin/install.sh`（Windows 为 `.\plugin\install.ps1`），安装器采用暂存校验后整目录原子替换，绝不改动你的 `~/.codex/config.toml` 或项目源码，也不会残留旧版文件；如需回滚旧版，可 `git checkout <tag>` 后运行对应版本的安装器（`v1.2.0` 及以上为 `../plugin/install.sh`，`v1.1.0` 及以前为 `./install.sh`）。各平台实测状态与依赖矩阵见 [docs/COMPATIBILITY.md](./COMPATIBILITY.md)。

</details>

---

## 2. 为什么要在 Antigravity 里操作 Codex？

**Google Antigravity** 和 **OpenAI Codex** 各有明显长板，组合在一起才是完整闭环：

| 维度 | Google Antigravity | OpenAI Codex CLI | 通过 `/codex` 双脑合体 |
| --- | --- | --- | --- |
| **核心长板** | 发散探路、人话对齐需求、原生交互卡片（`ask_question` / `implementation_plan.md` + **Proceed** 门禁）、多模态审图 | 扎实的多文件工程实现、现场编译/Lint/单测自验证闭环 | **Antigravity 管 `Why & What` 与终审；Codex 管 `How` 与现场自测** |
| **日常痛点** | 两个客户端之间来回切窗口、复制粘贴上下文非常割裂 | 缺少 Antigravity 原生方案卡片与交互式审批体验 | **留在 Antigravity 一个窗口里**，需要时敲 `/codex` 即可召唤 |
| **桥接成本** | 重型 MCP Bridge 需要常驻后台进程，且常放开沙箱权限 | 独立 CLI 不会自动共享跨端项目状态 | **零 MCP 常驻服务、零逆向反代、默认安全沙箱** |

---

## 3. 核心功能

### 1. 让 Gemini 指挥 Codex 干活（双引擎分工协同）
- **平时完全隐形，按需一键唤醒**：日常聊天 100% 由 Antigravity 原生处理；需要时敲 `/codex`，在右侧 **Codex 控制台**直接展开「独立对话 / Codex 项目」两段列表、按同代分列点选 GPT 模型与思考深度/响应速度，点击「应用配置」后 **2 秒极速直连绑定**，同一对话自动锁定，后续无需重复敲 `/codex`。
- **说人话定方案 + 自主写代码自测 + 独立把关**：左侧与 Gemini 聊清需求、定好方案，拍板后自动派活给 Codex 改代码、跑编译与单测；右侧实时同步执行进度（支持运行中一键 **`■ 停止`**、原位续聊与写锁冲突三选一）；完成后由 Gemini 拉取真实 `git diff` 二次把关汇报（纯本地安全沙箱运行，详见 [安全说明](./SECURITY.md) 与 [兼容矩阵](./COMPATIBILITY.md)）。

<p align="center">
  <img src="./assets/codex-picker-preview.png" alt="Codex 控制台动态配置工作台预览" width="96%" />
</p>

### 2. 无缝衔接 Codex 历史项目与对话（支持转交 Antigravity 单独继续）
- **全部历史秒开，停会员也能平滑过渡**：原生读取本机 Codex 桌面端的全部项目（按最新对话时间倒序）与项目外独立对话，并支持毫秒级解压 `.jsonl.zst` 压缩历史，点选即可原位续聊（切回 Codex 桌面端也能同步看到新增回合）；如果 **Codex 额度用完或会员过期**，只需切到 **「仅用 Antigravity」**，自动将超长历史按 `[P0 / P1 / P2]` 分层摘要导入并转交 Antigravity 继续开发，**后续不调用 Codex、不耗 Codex 额度**。
- **右侧「Codex 控制台」实时监控与管理**：无需来回切客户端，右侧面板实时跟随 Antigravity 主题色与字号缩放，完整渲染 **Markdown、表格、离线原生 MathML 数学公式、附件与本地文件路径胶囊**，还支持顶部 **`✎`** 原地给新旧会话同步改名。

<p align="center">
  <img src="./assets/codex-console-preview.png" alt="Antigravity × Codex 实时协同与对话监控预览" width="96%" />
</p>

---

## 4. 具体使用方法

| 你想做什么 | 在 Antigravity 里怎么说 |
| --- | --- |
| **开发新功能 / 跨文件重构** | `/codex` → 右侧选项目与模型档位点「应用配置」→ 聊清方案后交给 Codex 落地自测 |
| **接力 Codex 桌面端老对话** | `/codex` → 右侧展开项目或「历史独立对话」点选会话 → 自动承接历史并原位续聊 |
| **导入 Codex 历史并转交 Antigravity 继续** | `/codex` → 选任意老对话 → 执行方式切到 **「仅用 Antigravity」** → 点「应用配置」（不调用 Codex、不耗 Codex 额度，会员过期也可用） |
| **轻量操作快车道** | 已锁定 `/codex` 的对话里直接发「跑一下测试 / 重启本地服务」（免敲 `/codex`、免审批直达） |
| **红队对抗式代码审查** | `/codex 对抗式审查当前分支相对 main 的改动`（强制 `read-only` + `--adversarial --base main`） |
| **中途切换项目 / 模型 / 会话改名** | 点右侧控制台 **`切换配置 (/codex)`** 随时切换，点会话名旁 **`✎`** 同步重命名 |
| **中止任务 / 退出 `/codex`** | 运行中点底部 **`■ 停止`** 随时中止；发 **`退出 /codex`** 或点右侧退出按钮切回仅用 Antigravity |

> **首次放行提示（可选）**：第一次触发 `run-codex.sh`（或 `run-codex.ps1`）弹出命令确认框时，你可以保持**每次手动审批**以确保逐次知情；若已核对脚本内容并希望后续全程无感运行，也可以勾选 **Always Allow（始终允许）**（注意该选项会授予免确认调用该脚本的持久权限）。

---

## 5. 常见问题（FAQ）

<details>
<summary><strong>Q1：平时不用 <code>/codex</code> 的普通对话会变慢或被塞入很多上下文吗？</strong></summary>

几乎无感。普通对话依然 100% 由 Antigravity 原生处理。插件只在 `rules/AGENTS.md` 里预载了少量本机选单快照（具体开销随本机模型与项目数量变化），用于让 `/codex` 第 1 轮直出卡片；完整的 `SKILL.md` 与各项目最近对话列表只在你输入 `/codex` 时才按需加载。
</details>

<details>
<summary><strong>Q2：同一个对话里需要每句都敲 <code>/codex</code> 吗？中途想关掉怎么办？</strong></summary>

不需要。同一对话首次 `/codex` 选定项目、会话与档位后会自动锁定沿用，后续直接发普通消息即可。想换配置时再敲一次 `/codex`；想在本对话里退出协同、改回只用 Antigravity（比如承接完 Codex 老对话历史后只让 Gemini 自己改），发一句 **`退出 /codex`** 即可。如需全局停用，在 Antigravity **自定义（Customizations）** 中关闭 `codex-collaborator` 即可。
</details>

<details>
<summary><strong>Q3：续聊 Codex 老对话时，如果 Codex 桌面端正开着同一条对话怎么办？</strong></summary>

Codex 桌面端运行期间会对最近打开的线程持有独占写锁（`already has an active writer`）。插件会**自动优先尝试 `codex queue --thread`** 将任务直接投递到 Codex 桌面端当前会话并等待完成——**无需关闭桌面端、无需切换对话**。仅当旧版 CLI 不支持 `codex queue` 或投递失败时，才会弹窗让你三选一：**去 Codex 桌面端切到别的对话后原位重试（推荐）**、**优雅关闭 Codex 桌面端并原位续聊**（`--quit-app-on-lock`），或**不关闭桌面端、无损分叉（`fork`）继续**。
</details>

<details>
<summary><strong>Q4：在 Antigravity 里续聊后，Codex 桌面端能看到更新吗？</strong></summary>

能。原位 `resume` 会把新回合直接写回 Codex 原对话，且两边操作的是磁盘上同一份项目源码；配合 `init-shared` 生成的 `.agents/state.md`，切换回独立 Codex 时也能立刻感知最新进展。
</details>

<details>
<summary><strong>Q5：为什么不做成一个常驻 MCP Server？</strong></summary>

保持纯原生插件 + Shell/PowerShell 执行器，意味着**零后台常驻进程**、核心执行（开发/审查/续聊）不依赖 Node 或常驻服务端（仅在读取 Codex 桌面端项目与历史对话时按需使用 Python 3）、脚本行为透明可审计，并且 100% 走官方 `codex exec` 正门通道。
</details>

<details>
<summary><strong>Q6：直接「网页端 Gemini 聊方案 + Codex 执行」不行吗？为什么需要这个插件？</strong></summary>

如果只是聊几句通用概念，网页端确实够用；但一旦进入真实代码仓库，这个插件能直接省掉 4 件事：

- **① 零上下文搬运**：Antigravity 直接读本地仓库，不用反复复制目录、源码和报错日志；
- **② 无缝接力 Codex 桌面端老对话**：选好即可原位续聊，切回桌面端也能同步看到新增记录；
- **③ 右侧实时对话监控**：不切窗口就能上下滑动看历史与进度；
- **④ 本地 `git diff` 独立终审闭环**：改完自动基于本地真实改动做复核与返修。
</details>

<details>
<summary><strong>Q7：右侧「Codex 控制台」不小心关掉了怎么重开？点「退出 /codex」后边栏为什么不会自己消失？</strong></summary>

- **重新打开**：往上翻点一下历史消息里的蓝色 **`Codex 控制台`** 胶囊即可重新展开（也可点窗口右上角 `+` 重新选，或在对话里说“打开 Codex 控制台”）。
- **退出后边栏不自动关闭**：目前 Antigravity 宿主尚未向插件开放「强制关闭侧栏容器」的 API；但点击 **`退出 /codex`** 后，面板会在 0.1 秒内清空并收起为极简已退出卡片，后续随时可手动关闭标签页。即使侧栏已关闭，直接在聊天框发送 **`退出 /codex`** 也能随时退出协同模式。
</details>

<details>
<summary><strong>Q8：配置好项目、模型或对话后，中途想修改怎么办？</strong></summary>

不需要先退出。直接在当前对话里**再发一次 `/codex`**（或点击右侧控制台的 **`切换配置 (/codex)`** 按钮），就会重新弹出选单并覆盖当前锁定配置；如果只想临时改单个参数（如切换模型或思考深度），也可以直接在对话里口头说明。
</details>

<details>
<summary><strong>Q9：没装 Codex 桌面端（只装了 <code>codex</code> CLI），能正常用吗？</strong></summary>

可以。插件检测到没有桌面端数据库时，会自动平滑降级为「使用当前工作区 + 新建任务」，核心编码、审查与自测闭环完全不受影响。
</details>

<details>
<summary><strong>Q10：同时开两个对话或两个项目会串状态吗？安全边界是什么？</strong></summary>

- **状态隔离与源码隔离**：控制台状态按独立 `run_id` 与会话 ID 隔离（同一仓库并行跑两个任务或单独退出某条会话都互不串台）；打开一个尚未开启 `/codex` 的工作区时，侧栏默认保持干净空态，**绝不跨项目自动展示其他仓库的对话记录**。注意：`run_id` 隔离的是任务状态而非代码文件本身——如需在**同一仓库同时修改代码**，请开启 `--worktree` 做 Git 工作树隔离以避免文件写冲突。
- **安全与权限边界**：纯本地脚本驱动、无第三方中转；写代码与只读审查均走默认安全沙箱，`review` 模式将内部日志/事件隔离在独立临时目录并无条件拒绝覆盖任何已存在的显式输出文件。详细说明见 [docs/SECURITY.md](./SECURITY.md) 与 [docs/COMPATIBILITY.md](./COMPATIBILITY.md)。
</details>

<details>
<summary><strong>Q11：这样协同使用会有封号风险吗？</strong></summary>

单人正常使用几乎没有封号风险。插件全程 100% 走 **Antigravity 官方插件接口** + **OpenAI 官方 `codex` CLI**（`codex exec` / `resume` / `fork`），**不逆向私有协议、不抽取或反代任何 OAuth Token / 登录凭证、也不做高频并发刷量**；读取历史记录仅限访问你本机的 `~/.codex/` 文件，不产生额外外部网络请求。
</details>

<details>
<summary><strong>Q12：额度怎么消耗？底层是常驻子智能体吗？</strong></summary>

底层不是常驻子智能体，而是按需触发的 Skill + 本地脚本。额度消耗分两种情况：
- **平时不敲 `/codex`**，或选 **「仅用 Antigravity」**：**不调用 Codex、不耗 Codex 额度**，仅消耗正常的 Antigravity（Gemini）额度；
- **选「Codex 协同」**：会同时用到 Gemini（聊方案、把关）与 Codex（改代码、跑测试）两边额度，与手动双开两个客户端基本持平，核心价值是省去来回切窗口与复制粘贴。
</details>

<details>
<summary><strong>Q13：Codex 额度用完了，甚至会员过期不续费了，还能用吗？</strong></summary>

**历史导入功能依然完全可用。** 只要本机 `~/.codex/` 目录下的历史文件仍在，插件直接本地读取 `state_5.sqlite` 及 `.jsonl` / `.jsonl.zst` 归档（无需联网或有效会员），在右侧选择 **「仅用 Antigravity」** 即可导入 Codex 历史并转交 Antigravity 继续，不耗 Codex 额度。仅在使用「Codex 协同」派活写代码时，才需要有效的 Codex 额度。
</details>

<details>
<summary><strong>Q14：直接让 Antigravity 裸调 <code>codex</code> 命令，或者换用多 Agent 聚合客户端不就行了吗？</strong></summary>

- **对比裸喊 `codex exec`**：裸调只能跑单次黑盒命令，插件补齐了 4 项关键体验——**完整读取 Codex 桌面版项目树与 `.jsonl.zst` 压缩历史**（支持原位续聊，停会员后也能导入历史转交 Antigravity 继续，不耗 Codex 额度）、**右侧可视化 `Codex 控制台`**（点选档位、实时看步骤与 Markdown/公式、一键 `■ 停止` 与行内改名）、**写锁冲突三选一与只读审查等工程兜底**，以及同对话自动锁定配置。
- **对比独立多 Agent 聚合客户端（如 Orca / OpenBot）**：它们适合重型多 Agent 并行总控但需要换用新客户端；本插件主打**留在 Antigravity 内轻量化运行**，专精双引擎按需协同与 Codex 老用户无痛过渡。
</details>

<details>
<summary><strong>Q15：可以通过它让 Antigravity 调用 DeepSeek 等其他兼容模型吗？</strong></summary>

理论上可行（暂未做官方适配）。由于插件底层直接调用本机 `codex` CLI，只要在环境变量中配置好对应 API Key，并在 `~/.codex/config.toml` 中将 `model_provider` 配置为对应 OpenAI 兼容服务即可尝试调用（部分模型选单与桌面端历史特性以官方 Codex 为准）。
</details>

---

## 6. 进阶命令与仓库结构

<details>
<summary><strong>展开查看 <code>run-codex</code> 子命令与完整目录树</strong></summary>

### `run-codex.sh` / `run-codex.ps1` 全部子命令
- `doctor` — 一键体检（CLI、登录态、支持参数、缓存、`state_5.sqlite`、`git` 与 `SKILL.md` 同步状态）
- `list-options` / `sync-options` — 查看或刷新本机模型、推理强度、Codex 项目与最近对话快照
- `list-projects` / `list-sessions` / `show-session` — 只读查询 Codex 桌面端项目列表与历史对话内容
- `init-shared <ws> [--exclude-state]` — 初始化 `AGENTS.md`、`.agents/state.md` 与 `SessionStart` Hook
- `execute` / `resume` / `fork` — 在 `workspace-write` 沙箱执行任务（支持 `--prompt`、`--worktree`、`--structured`、`--quit-app-on-lock`、`--no-isolate`、`--verbose`）
- `review` — 严格 `read-only` 代码审查（支持 `--adversarial`、`--base <branch>`、`--structured`）
- `cleanup-worktree <path> [--delete-branch] [--force]` — 安全清理临时 worktree 与已合并分支

### 仓库目录结构
```text
antigravity-codex/
├── README.md                                  # 简体中文主文档
├── LICENSE                                    # MIT 开源协议
├── docs/
│   ├── README.en.md                           # English documentation
│   ├── COMPATIBILITY.md                       # 平台实测矩阵、能力依赖与升级回滚
│   ├── SECURITY.md                            # 沙箱与安全策略说明
│   ├── CHANGELOG.md                           # 版本更新日志
│   ├── INSTALL_WITH_ANTIGRAVITY.md            # 拖入 Antigravity 自动部署指南
│   ├── SHARED_WORKSPACE.md                    # 双端共享工作区详细说明
│   └── assets/                                # Logo、Slogan 与预览截图
├── plugin/                                    # 干净的插件模板（无任何个人路径）
│   ├── install.sh                             # macOS / Linux 安装器（支持 --dry-run / --uninstall）
│   ├── install.ps1                            # Windows PowerShell 安装器（支持 -DryRun / -Uninstall）
│   ├── plugin.json
│   ├── README.md
│   ├── assets/logo.svg
│   ├── rules/AGENTS.md                        # 极轻量 /codex 1 轮选单预热规则
│   ├── sidecars/codex-console/                # 右侧「Codex 控制台」与实时对话监控面板
│   └── skills/codex/
│       ├── SKILL.md                           # /codex 协同技能定义
│       ├── resources/
│       │   ├── implementation-task.md
│       │   ├── bugfix-task.md
│       │   ├── review-task.md
│       │   ├── adversarial-review-task.md
│       │   └── report.schema.json
│       └── scripts/
│           ├── run-codex.sh                   # macOS / Linux 执行器（兼容 Bash 3.2）
│           └── run-codex.ps1                  # Windows PowerShell 执行器
└── tests/
    ├── test-run-codex.sh                      # 162 项 Bash 回归测试套件
    ├── test-run-codex.ps1                     # Windows PowerShell 回归测试套件
    └── check-docs.py                          # 文档与版本号一致性校验
```
</details>

---

## 致谢与参考项目

`antigravity-codex` 在开发过程中受益于多个优秀的开源社区项目，以下设计思路借鉴或参考自这些仓库：

- [xinqinnain/antigravity-codex-commander](https://github.com/xinqinnain/antigravity-codex-commander) — 静默日志摘要输出、精简输出纪律与前端视觉分工思路。
- [Silhouette-my/codex-in-anti](https://github.com/Silhouette-my/codex-in-anti) — `--ignore-user-config` 白名单隔离与 `--worktree` 分支隔离思路。
- [lbc9168/antigravity-codex-worker](https://github.com/lbc9168/antigravity-codex-worker) — 分场景任务模板（`implementation` / `bugfix` / `review`）、严格 `read-only` 只读审查模式、`--image` 参考截图透传、独立版 Codex CLI 路径兜底及防擅自 `git commit / git reset --hard` 护栏思路。
- [JAY201368/codex-castor](https://github.com/JAY201368/codex-castor) — `doctor` 环境一键体检、结构化 `--output-schema` 交付报告（`report.schema.json`）、执行后自动耗时/Token 遥测与 Git Diff 摘要、`cleanup-worktree` 安全清理，以及右侧 Codex 剩余额度查询、零 Token `PreInvocation` 遥测钩子、Windows 进程树清理与 `--symlink` 开发安装思路。
- [vacuityv/codex-plugin-antigravity](https://github.com/vacuityv/codex-plugin-antigravity) — 红队对抗式审查（`--adversarial`）与 `--base <branch>` 分支 Diff 审查思路。
- [crazyzhang277/codex-antigravity-bridge](https://github.com/crazyzhang277/codex-antigravity-bridge) — 安装脚本预演模式（`--dry-run` / `-DryRun`）与一键干净卸载思路。
- [IlleJiViN/codex-antigravity-subagent](https://github.com/IlleJiViN/codex-antigravity-subagent) — 独立社区项目合规声明与 `SECURITY.md` / `CHANGELOG.md` 规范。
- [basicmachines-co/basic-memory](https://github.com/basicmachines-co/basic-memory) — [docs/SHARED_WORKSPACE.md](./SHARED_WORKSPACE.md) 中推荐的可选跨端长期记忆 MCP 方案。
- [xzha0637-design/token-tracker](https://github.com/xzha0637-design/token-tracker) — 右侧控制台运行中 `■ 停止` 实时中止控制，以及超长 Codex 历史会话转交 Antigravity 时的 `[P0 / P1 / P2]` 分层上下文摘要设计思路。
- [DoubleQuartzer/antigravity-codex-bridge](https://github.com/DoubleQuartzer/antigravity-codex-bridge) — 利用 `codex queue --thread` 向已打开的 Codex 桌面端线程投递消息、避免写锁冲突的思路。
- [CraneBW/codex-relay](https://github.com/CraneBW/codex-relay) — 右侧控制台内嵌可折叠着色 `git diff` 改动预览的设计思路。

## 联系方式

如果您对本项目有任何问题、建议或使用反馈，欢迎提交 [GitHub Issue](https://github.com/agy-codex/antigravity-codex/issues)，或直接通过 [wgq25@mails.tsinghua.edu.cn](mailto:wgq25@mails.tsinghua.edu.cn) 联系我。

## 开源协议

[MIT](./LICENSE)

### 远程项目支持

控制台支持选择 Codex 远程项目，通过 SSH 在远端运行 Codex CLI，并保留现有本地执行流程。依赖、配置示例、限制与验证步骤见 [远程项目说明](./REMOTE_PROJECTS.md)。
