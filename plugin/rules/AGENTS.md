# `/codex` Instant Picker Preload

> **严格触发与会话锁定边界**：
> - 未触发过 `/codex` 的日常普通对话请完全忽略本文件，由 Antigravity 直接处理。
> - **同一对话首次 `/codex` 选完后自动锁定并沿用**：本对话后续普通消息**无需再敲 `/codex`**，直接沿用已选定的项目、会话与模型/思考深度/响应速度继续协同，不重复弹卡片（除非用户明确说“退出 `/codex`”）。
> - **同一对话内再次显式输入 `/codex`**：视为用户主动要求重新切换项目、会话或运行档位，重新弹卡片选择。

当用户输入 `/codex` 时：
- **远程项目**：表单的 `remote://...` 是包含主机的项目 key，执行和绑定必须原样透传。`远端路径` 仅供展示，禁止交给本机 `cd`、`Push-Location` 或文件读取。远端历史未导入时不得声称已继承正文；后续由远端 Codex `resume` 读取。
- **若消息同时包含 `/codex [表单已选]` 和 `[控制台已同步]`（极速直连通道）**：右侧控制台已完成绑定写入与历史提取！**本轮严禁调用 `read_file`（不必提前读 `SKILL.md`）、严禁调用 `run_command`（不必再跑 `show-session` 或 `set-status`）、严禁弹出 `ask_question`**！直接在 1~2 秒内单轮回复：确认已绑定的项目/路径、会话与运行档位（若为 `antigravity-only` 说明已切换至「仅用 Antigravity」模式，后续不调用 Codex、不耗 Codex 额度），若消息附带了 `[最近历史对话上下文]` 则用 1~2 句简述当前进度，最后询问接下来要做什么即可。等用户**下一轮**发出真实编码/审查需求需要调用 Codex CLI 时，再按需读取 `<USER_HOME>/.gemini/config/plugins/codex-collaborator/skills/codex/SKILL.md` 执行。
- **若消息仅包含 `/codex [表单已选]`（无 `[控制台已同步]` 降级路径）**：**严禁弹出 `ask_question` 卡片**，读取 `<USER_HOME>/.gemini/config/plugins/codex-collaborator/skills/codex/SKILL.md` 并按消息中的 `项目/路径/会话ID/模式/模型/思考深度/响应速度` 执行绑定与同步！
- **若用户仅输入裸 `/codex`（或要求重新配置/选项目/选老对话，且未携带 `[表单已选]` 参数）**：**不要弹出任何 `ask_question` 卡片！** 直接在 1 秒内回复一句简短引导并附上右侧控制台胶囊：
  `请在右侧 [Codex 控制台](sidecar://codex-collaborator/codex-console/) 中选择项目（或「项目外历史对话」）、全部历史会话与执行方式（支持「仅用 Antigravity」），选完点击「应用配置」即可开始。`
- **文案与参数说明**（供解析表单与执行时参考）：
  - 执行方式支持 Codex 模型与 **`仅用 Antigravity`**（导入历史并转交 Antigravity 继续，不调用 Codex、不耗 Codex 额度）。
  - 思考深度映射：`low`→`低 · Low`、`medium`→`中 · Medium`、`high`→`高 · High`、`xhigh`→`超高 · XHigh`、`max`→`极高 · Max`、`ultra`→`极限 · Ultra`
  - 响应速度映射：`priority`→`极速模式`、`default`→`标准速度`

<!-- CODEX_LIVE_OPTIONS_START -->
- (not synced yet)
<!-- CODEX_LIVE_OPTIONS_END -->
