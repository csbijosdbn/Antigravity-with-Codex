# Changelog

All notable changes to `antigravity-codex` are documented in this file.

## [1.5.0] - 2026-12-16

### Added
- Codex remote project catalog, host-scoped identity and SSH execution for execute/review/resume.
- Remote connection configuration, events/stderr forwarding, session binding and readable error states.
- Independent repository installation guide for Antigravity and cross-platform root bootstrap installers.
- Remote workflow tests and browser verification artifacts; original local runner kept compatible.

### Limitations
- Real SSH/remote Codex integration still requires user environment validation. Remote Diff, fork and confirmed cancellation are not implemented.

## [1.4.0] - 2026-12-01

### Added
- **Interactive Sidecar-First Config Workbench (`Codex 控制台`)**: Retired the static left-side `ask_question` wizard in favor of a live, zero-MCP interactive form right inside the `Codex 控制台` sidecar:
  - Collapsible project & session tree showing `使用当前工作区`, visually separated `项目外独立对话`, and every Codex project (`+ 新建对话` as the first child of each project), dynamically flex-sized so the `应用配置` CTA button is always visible.
  - 2-way execution mode toggle (`Codex 协同` vs. `仅继承上下文 · 纯 Antigravity`), automatically hiding GPT model columns, reasoning effort, and service tier when pure Antigravity mode is selected.
  - GPT models grouped side-by-side by generation (`GPT-6.2`, `GPT-6.1`, `GPT-6`, `GPT-5.6`) sorted strongest-to-lightest (`Astra → Sol → Terra → Luna`), vertical high-to-low reasoning effort, vertical fast-to-slow speed tier, and inline pre-selected defaults with subtle `默认` badges.
- **Native `.jsonl.zst` Rollout Decompression**: Both Sidecar (`server.mjs` via Node's built-in `zlib.zstdDecompressSync` with `zstd` CLI fallback) and CLI `show-session` (`run-codex.sh` / `run-codex.ps1`) now transparently decompress Codex Desktop's Zstandard-compressed `.jsonl.zst` archives in ~30 ms, unlocking 100% of local Codex history with zero cloud dependency.
- **Zero-Tool Fast-Path Binding (`POST /api/bind`, 18 s → ~2 s)**: Applying config in the Sidecar writes the binding state, parses history, renders the right-hand transcript in < 0.2 s, and passes a compact context handoff (`[控制台已同步]`) directly to Antigravity so Phase 0 completes in a single LLM turn with zero tool calls.
- **`[P0 / P1 / P2]` Tiered Handoff for Pure Antigravity**: When handing off a long Codex conversation (> 8 turns) to `仅继承上下文 · 纯 Antigravity`, `server.mjs` builds a structured 3-tier summary (initial goal + live Git status + touched files, full user query trajectory + last 5 Codex answers, and local rollout path) with zero Codex quota consumption.
- **Rich Transcript Rendering (Markdown + Offline MathML LaTeX + Attachment/Path Chips)**: Added a zero-dependency XSS-safe Markdown renderer, native Chromium MathML LaTeX renderer (`\[...\]`, `$$...$$`, `\(...\)`, `$...$`), Codex attachment wrapper stripping (`🖼 剪贴板图片` / file pills), clickable inline local file path chips, and clickable full-history expansion (`full=1`) for 400+ event sessions.
- **Live `■ 停止` Run Control & Inline Session Rename (`✎`)**: Added `POST /api/stop` with PID verification to terminate running Codex tasks directly from the live progress bar, plus `POST /api/rename` (`✎`) to rename both new and existing Codex sessions in place (syncing to `state_5.sqlite` `threads.name`).
- **Collapsible Colored Git Diff Preview (`GET /api/diff`)**: Added an on-demand collapsible Diff viewer inside `Codex 控制台` showing changed files, status badges (`M`/`A`/`D`/`?`), `+added / -deleted` line counts, syntax-colored unified patches (including untracked new text files), and a manual `↻` refresh button.
- **Automatic `codex queue --thread` Write-Lock Fallback**: When resuming a thread currently open in Codex Desktop (`already has an active writer`), both `run-codex.sh` and `run-codex.ps1` now automatically queue the turn into Codex Desktop via `codex queue --thread` and wait for rollout `task_complete` — no app restart or thread switching required (gracefully falling back to the 3-option write-lock dialog if `codex queue` is unavailable or `--no-queue-on-lock` is passed).

### Changed
- **Live Antigravity Theme & Typography Sync**: Replaced hardcoded colors and `px` font sizes in `index.html` with Antigravity host CSS tokens (`--background`, `--foreground`, `--card`, `--muted`, `--border`, `--primary`, `--font-sans`, `--font-mono`, `--font-size-base`) and proportional `em` scaling, plus soft-tinted active options visually distinct from the primary CTA button.
- **Authoritative Codex Project Membership**: `readPickerOptions()` now reads `thread-project-assignments`, `app-server-project-id-by-legacy-project-id-by-host`, and `projectless-thread-ids` from `.codex-global-state.sqlite` (falling back to `.codex-global-state.json` and `cwd`), accurately matching Codex Desktop counts even for moved project folders while filtering out `guardian_review`, remote subagents, and unnamed headless `exec` runs.
- **Performance & Reliability Hardening**: Added inline `git diff HEAD` preview, `mtime`-gated detached async options sync, native `>64KB` CLI `--help` caching (with GNU-first `stat -c` for Linux CI), `binding_id`-matched cross-directory child run merging, `conv-*` LRU protection and clean orphan exit recovery, Codex project display-name resolution, and refreshed v1.4.0 preview screenshots & community FAQ (`Q11`–`Q15`).

## [1.3.5] - 2026-11-29

### Added
- **Pick Any Codex Conversation Directly (`直接选历史对话 · 含项目外`)**: Added a top-level entry in `/codex` Question 1 and `list-sessions --all` (`-All` on Windows) so users can browse and resume any active Codex conversation across the entire machine—including standalone threads outside registered projects—without selecting a project first.
- **Paginated Session Picker (`更多对话（还有 N 条）`)**: Added `--offset` (`-Offset` on Windows), remaining-count footer, and `__more__` snapshot metadata in `run-codex.sh` / `run-codex.ps1` and `SKILL.md`, keeping every picker card within 9 options (`1`–`9` shortcuts) while supporting paging through arbitrarily long Codex conversation histories.

## [1.3.4] - 2026-11-29

### Fixed
- **Cross-Workspace Conversation Binding in Sidecar**: Fixed `selectStateFromStore` in `server.mjs` so an exact `conv-<conversationId>` match always renders in the sidecar even when the user opened the chat inside workspace A and explicitly selected Codex project B via `/codex`.
- **Single-Conversation Focus, Faster Load & Date Timestamps**: Removed the cross-project task switcher from Sidecar UI for a strictly 1-chat-to-1-console layout; made `checkCodexAuth()` non-blocking for instant load; merged live child execution progress into the conversation view; added `MM-DD HH:mm` date timestamps; fixed `show-session` sandbox `PermissionError` exit code and `~/.codex/sessions/` rollout fallback scan.

## [1.3.3] - 2026-11-29

### Fixed
- **Antigravity `sidecar_sdk` Flat-Params Parsing Bug (Critical)**: Fixed `extractQueryParams` in `plugin/sidecars/codex-console/server.mjs` to read the flat `{ workspace, key, conv }` object passed by Antigravity's `sidecar_sdk` `app.api()` handlers (previously it only inspected `req.query` and `req.url`, causing all real Sidecar requests to lose `workspace`/`conv`/`key` and stay stuck on the empty "尚未选定工作区或任务" view).
- **Clean Sidecar Restart on Upgrade & `os error 2` Immunity**: `plugin/install.sh` and `plugin/install.ps1` now terminate stale `codex-console/server.mjs` processes on upgrade; `server.mjs` pins `execAsync` `cwd` to `os.homedir()`; duplicate project task buttons now include the session title; `show-session --sync-run-id` combines history loading and console sync into a single short command.

## [1.3.2] - 2026-11-29

### Fixed
- **Single-Write Phase 0 Status Sync**: Merged `SKILL.md` Phase 0 steps 3 & 4 into a single `set-status` call so selecting `antigravity-only` finishes Phase 0 immediately and can never be overwritten by a redundant follow-up `set-status`.
- **Accurate Conversation-Message Counting in Sidecar**: `index.html` now counts only `user`/`assistant` messages (excluding tool/command events) and caps the imported badge at `Math.min(msgCount, 15)` to match `show-session --turns 15`.

## [1.3.1] - 2026-11-29

### Fixed
- **Runner-Level Hard Block for `antigravity-only` Mode**: Both `run-codex.sh` and `run-codex.ps1` now check the owning conversation binding before launching Codex CLI (`execute`, `review`, `resume`, `fork`) and fail closed with `exit 5` whenever the conversation is locked to `antigravity-only` — guaranteeing zero Codex inference calls even if a downstream prompt or Fast Path tries to invoke it. Promoted the `antigravity-only` rule in `SKILL.md` to cover current workspace, new chat, and existing thread entry points uniformly.
- **Honest History Import Count in Sidecar UI**: `Codex 控制台` now inspects `transcript.total` in `antigravity-only` mode, displaying `已导入 N 条历史 · 纯 Antigravity` when messages exist, `未导入历史 · 纯 Antigravity` (with a `未读到历史正文` chip) when the rollout file is missing/empty/zero-message, and `已接手项目 · 纯 Antigravity` when no thread was selected.
- **Windows `show-session` SQLite Schema Parity**: Fixed `run-codex.ps1`'s `show-session` query to check `name`, `title`, `model`, `cwd`, and `rollout_path` dynamically so databases lacking the optional `title` column read cleanly on Windows just like on macOS/Linux.

## [1.3.0] - 2026-11-29

### Added
- **Context-Only Handoff (`仅继承上下文 · 纯 Antigravity`)**: Added a dedicated option in the `/codex` instant picker (and verbal trigger support) allowing users to import an existing Codex project and conversation history (`show-session --turns 15`) and let Antigravity handle all subsequent coding, file edits, and testing independently with zero Codex CLI execution or quota usage.
- **Sidecar UI Badge for Antigravity-Only Mode**: `Codex 控制台` now recognizes `model: "antigravity-only"` and displays dedicated `已继承上下文 · 纯 Antigravity` / `零 Codex 额度` badges while still rendering the imported Codex thread history.

## [1.2.5] - 2026-11-29

### Fixed
- **Full `--conv-id` / `-ConvId` Wiring in `SKILL.md`**: Wired `--conv-id "conv-<conversationId>"` across Fast Path `execute`, Phase 3 `execute`/`review`, and Phase 4 `resume` commands so running executions always attribute cleanly to their owning host conversation (blocking exit on the active chat while allowing an idle sibling chat sharing the same Codex history to exit cleanly).
- **Auto-Backfill `session_id` on Conversation Binding**: When a new conversation's first `execute` captures a Codex `session_id` with `--conv-id`, the owning binding record automatically backfills `session_id`.

## [1.2.4] - 2026-11-29

### Fixed
- **Task-Tab Switch Clear & Chat-Scoped Exit Messaging**: Clicking a Sidecar task tab now increments `workspaceEpoch`, clears stale content immediately, and invalidates in-flight exit receipts from the previous tab; exiting a manually selected task from another host chat no longer posts `退出 /codex` into the current host chat.
- **Active Execution Exit Guard (`--conv-id` / `-ConvId`)**: Execution records (`execute`, `review`, `resume`, `fork`) now link to their owning host conversation (`conv_id`), and both CLI `set-status exited` (`exit 4`) and Sidecar `POST /api/exit` (`HTTP 409`) block exiting a conversation while its live Codex process is still running.
- **Fail-Closed Without Python**: `run-codex.sh set-status` now refuses with `exit 1` and preserves the existing status file when Python is unavailable instead of deleting the shared status file.

## [1.2.3] - 2026-11-29

### Fixed
- **Conversation-Scoped Sidecar Selection**: `index.html` now sends `conv=conv-<conversationId>` to `/api/status` and `server.mjs` prioritizes exact conversation binding, preventing chat A's sidecar from accidentally selecting and exiting a newer chat B in the same repository.
- **Strict `--run-id` Exit Isolation & Explicit Failure Codes**: `set-status --status exited` in both `run-codex.sh` and `run-codex.ps1` now strictly targets the specified `--run-id` without touching sibling conversations sharing the same Codex `session_id`, and returns non-zero exit codes (`3` not found, `4` still running, `1` write failure) instead of silently succeeding.
- **Instant Clear-on-Switch & Stale Exit Receipt Guard**: `index.html` clears the transcript immediately on workspace switch (zero stale A content while B loads) and verifies `workspaceEpoch` + `conversationId` when an in-flight `/api/exit` resolves so a late receipt from A can never hide B or message B's chat.

## [1.2.2] - 2026-11-29

### Fixed
- **Sidecar Workspace Switch & Late Init Race**: Added `workspaceEpoch` tracking in `plugin/sidecars/codex-console/index.html` so an `onWorkspaceChange(B)` event permanently invalidates any late-resolving initial `getWorkspaceUris() -> A` promise, while a 1.5s fallback timeout still accepts a late valid workspace if no switch occurred in the meantime.
- **Strict Exit Confirmation & Consistent Per-Conversation Binding**: Sidecar's exit button now verifies `res.ok && payload.ok === true` before switching to the exited view or posting to chat (showing an inline error and refreshing state on rejection); unified `SKILL.md` top-level and Phase 0 `set-status` commands to always pass a stable per-conversation `--run-id` so even brand-new conversations without a Codex `session_id` stay isolated in the same repository.

## [1.2.1] - 2026-11-29

### Security & Reliability
- **Unconditional `review` File Protection**: Both `run-codex.sh` and `run-codex.ps1` now isolate all internal `review` logs, event streams, and session IDs inside a per-run temporary directory and unconditionally refuse (`exit 2`) to overwrite any existing explicit `OUTPUT_FILE` (including inside system temp paths or alongside sibling `.log`/`.session_id` files), guaranteeing zero modification to pre-existing user files.
- **Sidecar First-Paint Privacy & Race Guard**: `server.mjs` now returns an empty `unscoped` state with zero transcript data when neither a workspace nor an explicit pinned key is provided; `index.html` waits for host workspace resolution before initial fetch and discards out-of-order/stale poll responses via `pollSeq`.
- **Stale `/api/exit` Zero-Impact**: `markWorkspaceExited` in `server.mjs` returns `404` / `{ ok: false, notFound: true }` with zero writes when a requested task key no longer exists, preventing evicted keys from affecting other projects.
- **Same-Repo Multi-Session Ownership & Windows Lock**: `set-status` now keys bindings by workspace + session ID and scopes `exited` updates to `--run-id` or `--session` so exiting one conversation never clobbers another in the same repository; `run-codex.ps1` adds an exclusive `.lock` file guard around all status read-modify-write cycles.
- **Relative `WORKSPACE_DIR` Normalization**: Both runners resolve relative `WORKSPACE_DIR` paths before changing directory so console status keys never duplicate directory names.

## [1.2.0] - 2026-11-29

### Added
- **Read-Only Live Codex Conversation Monitor**: Upgraded `Codex 控制台` (`plugin/sidecars/codex-console/`) to stream the bound thread's history and live execution progress directly inside Antigravity with distinct left/right chat bubbles, collapsed command/file/tool groups (expandable on click), instant `POST /api/exit`, and removal of the noisy desktop-lock card.
- **9-Item Paginated Project Picker**: Enforces ≤ 9 options per `ask_question` card in `plugin/rules/AGENTS.md` and `SKILL.md` so every item keeps `1`–`9` keyboard shortcut badges.

### Security & Reliability
- **Read-Only `review` Output File Guard**: Both `run-codex.sh` and `run-codex.ps1` now refuse to overwrite an existing non-plugin file passed as `OUTPUT_FILE` in `review` mode, preserving user files intact before Codex starts.
- **Per-`run_id` Parallel Isolation & Zero Cross-Project Leak**: Console status slots are now keyed by `run_id` (supporting parallel tasks even in the same repository without clobbering), unmatched workspaces default to a clean empty state instead of displaying another project's transcript, and standalone HTTP mode requires explicit `CODEX_CONSOLE_STANDALONE=1` opt-in.
- **Windows Terminal Status Parity**: `run-codex.ps1` now guarantees writing `error` status on non-zero exit, missing `fork` session ID, or unexpected interruption via `$consoleStatusFinalized` + `finally`.
- **Atomic Staging Installer & Backup Preservation**: `plugin/install.sh` and `plugin/install.ps1` stage, validate, and atomically swap the plugin directory (preventing stale files on rollback) while preserving backup paths if recovery fails.
- **Unified SQLite Schema Parity, Relative Paths & Worktree Exclude**: `doctor`, `list-sessions`, and `show-session` share dynamic column checks (gracefully handling missing `updated_at` or `title` columns); relative input/output paths resolve before `cd`; `init-shared --exclude-state` uses `git rev-parse --git-path info/exclude` for linked worktrees; Phase 4 review checks `git status --short && git diff HEAD`.
- **Cleaned Legacy Install Guide & 162 Regression Tests**: Removed outdated v1.0.0 inline scripts from `docs/INSTALL_WITH_ANTIGRAVITY.md` and expanded the Bash regression suite to 162 assertions across Ubuntu, macOS, and Windows CI.

## [1.1.0] - 2026-11-29

### Added
- **Optional `Codex 控制台` Native Sidecar Panel**: Opt-in Antigravity auxiliary side pane (`plugin/sidecars/codex-console/`) using official `sidecar_sdk`, displaying live `/codex` mode & locked config, bound project & friendly thread title, real-time run timer / telemetry / `git diff --stat`, CLI & desktop lock status, and 1-click `退出 /codex` / `切换配置 (/codex)` actions.
- **Immediate Status Sync (`set-status`)**: New lightweight `set-status` subcommand in `run-codex.sh` and `run-codex.ps1` syncs selected project, session title, and exit state to the console panel immediately after Phase 0 selection.
- **Compatibility, Upgrade & Rollback Guide**: Added `docs/COMPATIBILITY.md` with honest real-device vs. CI verification matrix, capability dependencies, and upgrade/rollback steps.
- **Docs Consistency CI Check**: Added automated CI verification (`tests/check-docs.py`) validating version alignment (`plugin.json` vs `CHANGELOG.md`), local links, and copy-button/code-block consistency on the landing page.

### Improved
- **`doctor` Version & Schema Diagnostics**: `run-codex doctor` now prints installed plugin version and platform, and inspects `state_5.sqlite` schema (`projects`, `project_roots`, `threads`) to clearly distinguish healthy, missing-helper, and schema-incompatible states.
- **Graceful SQLite Schema Degradation**: `emit_projects` and `emit_project_sessions` verify expected tables/columns via `sqlite_master` and `PRAGMA table_info` before querying so future Codex schema changes degrade cleanly to current workspace mode.
- **Faster Workflow Execution**: Broadened Fast Path for single-feature tweaks, removed automatic `init-shared` overhead on ordinary tasks, and streamlined Phase 4 final review.

## [1.0.0] - 2026-11-28

### Added
- **Native Antigravity × OpenAI Codex `/codex` Plugin**: Dual-agent workflow with Bash (`run-codex.sh`) and Windows PowerShell (`run-codex.ps1`) runners, `--ignore-user-config` whitelist isolation, pinned `--json` session capture, and interactive `implementation_plan.md` + **Proceed** approval gate.
- **1-Turn Instant Picker & Session Lock**: Lightweight `/codex`-scoped `plugin/rules/AGENTS.md` preload, bilingual reasoning-depth labels, pre-synced top-6 recent sessions per project in `SKILL.md`, and automatic same-conversation session locking (`exit /codex` / `退出 /codex` to exit).
- **Bidirectional Codex Desktop Handoff**: Read-only SQLite lookup (`list-projects`, `list-sessions` reading Codex sidebar `threads.name` & `recency_at`, `show-session`), `init-shared`, and fail-closed `fork` with WAL `immutable=1` fallback.
- **Opt-In Targeted Lock Release**: `resume` detects `already has an active writer` (`HINT_THREAD_LOCKED`) and supports user-consented `--quit-app-on-lock` / `-QuitAppOnLock` with fail-closed single-owner attribution.
- **Fast Path & Inline Prompts**: `--prompt` / `-Prompt` inline execution for single-feature tweaks and quick operational tasks without unnecessary plan ceremony.
- **Safe Sandbox, Red-Team Review & Lifecycle Tools**: `doctor` health check, `--structured` / `--schema` (`resources/report.schema.json`), `--adversarial` red-team and `--base <branch>` read-only reviews, automatic duration/token telemetry & Git diff summary, and fail-closed `cleanup-worktree` (preserving unreferenced detached commits and unmerged branches).
- **Safe Installer Preview & Uninstall**: `install.sh` (`--dry-run`, `--uninstall`) and `install.ps1` (`-DryRun`, `-Uninstall`), backed by 132 Bash regression assertions and 3-platform GitHub Actions CI (Ubuntu / macOS / Windows).
- **Bilingual Docs, Landing Page & Live Demo**: Default Simplified Chinese `README.md`, `docs/README.en.md`, `docs/SECURITY.md`, GitHub Pages site (`docs/index.html`), and 1080p live demo video.
