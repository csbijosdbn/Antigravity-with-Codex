> Current distribution: [csbijosdbn/Antigravity-with-Codex](https://github.com/csbijosdbn/Antigravity-with-Codex). Follow [INSTALL.md](../INSTALL.md) for installation and remote setup.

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
  <strong>Gemini (Antigravity) plans in plain language &amp; reviews<br />GPT (Codex) codes &amp; tests<br />Seamlessly continue your existing Codex projects &amp; threads inside Antigravity</strong>
</p>

<p align="center">
  <a href="../README.md">简体中文</a> | English
</p>

<p align="center">
  <a href="https://github.com/agy-codex/antigravity-codex/actions/workflows/ci.yml">
    <img src="https://github.com/agy-codex/antigravity-codex/actions/workflows/ci.yml/badge.svg" alt="CI" />
  </a>
  <a href="../LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" />
  </a>
  <img src="https://img.shields.io/badge/Platform-macOS%20%7C%20Linux%20%7C%20Windows-lightgrey.svg" alt="Platforms" />
</p>

> [!NOTE]
> Independent community project. Not affiliated with or endorsed by Google, Antigravity, or OpenAI. See [SECURITY.md](./SECURITY.md) and [CHANGELOG.md](./CHANGELOG.md).

---

## 1. One-Sentence Install

> **Prerequisites**: **Google Antigravity** and **OpenAI Codex CLI** installed (`codex login` signed in).

> [!TIP]
> **Just open Antigravity and paste this one sentence to install automatically:**
> ```text
> Gemini, install GitHub repo agy-codex/antigravity-codex for me.
> ```
> Once installed, type **`/codex`** in any conversation to start.

<details>
<summary>Manual terminal install (macOS / Linux / Windows), upgrade & rollback</summary>

**macOS / Linux:**
```bash
git clone https://github.com/csbijosdbn/Antigravity-with-Codex.git
cd Antigravity-with-Codex
./plugin/install.sh --dry-run   # optional: preview planned changes first
./plugin/install.sh
# Health check:
~/.gemini/config/plugins/codex-collaborator/skills/codex/scripts/run-codex.sh doctor
# Clean uninstall anytime: ./plugin/install.sh --uninstall
```

**Windows (PowerShell 7+ / `pwsh`):**
```powershell
git clone https://github.com/csbijosdbn/Antigravity-with-Codex.git
cd Antigravity-with-Codex
.\plugin\install.ps1 -DryRun    # optional: preview planned changes first
.\plugin\install.ps1
# Health check:
pwsh -NoProfile -File "$HOME\.gemini\config\plugins\codex-collaborator\skills\codex\scripts\run-codex.ps1" doctor
# Clean uninstall anytime: .\plugin\install.ps1 -Uninstall
```

> **Upgrade & Rollback**: Run `git pull && ./plugin/install.sh` (`.\plugin\install.ps1` on Windows) to upgrade — the installer stages, validates, and atomically replaces the plugin folder with zero stale files while leaving `~/.codex/config.toml` and workspace files untouched. To roll back, run `git checkout <tag>` and execute that tag's installer (`./plugin/install.sh` for `v1.2.0+`, or `./install.sh` for `v1.1.0` and earlier). See [COMPATIBILITY.md](./COMPATIBILITY.md) for the platform verification & dependency matrix.

</details>

---

## 2. Why Use Codex Inside Antigravity?

Both **Google Antigravity** and **OpenAI Codex** are strong on their own — and even stronger when each owns what it does best:

| Dimension | Google Antigravity | OpenAI Codex CLI | Together via `/codex` |
| --- | --- | --- | --- |
| **Core Strength** | Divergent brainstorming, plain-language alignment, native UI gates (`ask_question`, `implementation_plan.md` + `Proceed`), visual/UI review | Idiomatic multi-file engineering, autonomous build/lint/test self-verification loops | **Antigravity owns `Why & What` + Final Review; Codex owns `How` + Self-Test** |
| **Day-to-Day Friction** | Switching back and forth between two apps and copy-pasting context breaks flow | No native Antigravity plan card or interactive approval UI | **Stay in one Antigravity window** — type `/codex` only when you want Codex |
| **Bridge Overhead** | Heavy MCP bridges require background servers and often disable sandboxes | Standalone CLI doesn't share state automatically | **Zero MCP servers, zero reverse proxies, safe sandbox by default** |

---

## 3. Core Capabilities

### 1. Let Gemini Direct Codex (Dual-Engine Collaboration)
- **Invisible until needed, instant `/codex` launch**: Everyday chats stay 100% native Antigravity. Type `/codex` to open the live **Codex Console** on the right, pick any standalone thread or Codex project, choose GPT models grouped by generation plus reasoning effort & speed tier, and bind in **~2 seconds with zero tool calls** — settings stay locked for the rest of the conversation.
- **Plan in plain language, build & test autonomously, review independently**: Antigravity (Gemini) aligns goals and specifications in plain language; Codex (GPT) implements changes and runs local builds/tests (with live **`■ Stop`** cancellation, in-place `resume`, and 3-option write-lock handling); Antigravity then verifies the real `git diff` before reporting back (safe local sandboxes — see [SECURITY.md](./SECURITY.md) & [COMPATIBILITY.md](./COMPATIBILITY.md)).

<p align="center">
  <img src="./assets/codex-picker-preview.png" alt="Codex Console Interactive Config Workbench Preview" width="96%" />
</p>

### 2. Seamless Codex Project & History Continuity (Even with Zero Codex Quota)
- **Full local history in milliseconds — works even after Codex subscription expires**: Reads all local Codex Desktop projects (sorted by latest conversation recency) and standalone threads, natively decompressing `.jsonl.zst` archives in ~30 ms for instant in-place `resume` (new turns sync right back to Codex Desktop). When **Codex hits quota limits or expires**, switch to **"Context Only · Antigravity Only"** to hand off long conversations via deterministic `[P0 / P1 / P2]` tiered summaries to Gemini with **zero Codex latency and zero Codex quota usage**.
- **Built-in Live Codex Console**: Adapts live to your Antigravity theme and font scale, renders **Markdown, tables, offline native MathML LaTeX formulas, attachment pills, and clickable file-path chips**, and supports inline **`✎`** session renaming synced to Codex Desktop.

<p align="center">
  <img src="./assets/codex-console-preview.png" alt="Antigravity × Codex Live Collaboration & Monitor Preview" width="96%" />
</p>

---

## 4. How to Use

| What you want to do | What to do in Antigravity |
| --- | --- |
| **Build a feature / refactor** | `/codex` → pick project & model in the right Codex Console → align plan with Gemini → Codex builds & self-tests |
| **Continue a Codex Desktop thread** | `/codex` → expand a project or **Standalone Threads** → pick the thread → loads history and resumes in-place |
| **Zero-quota Antigravity handoff** | `/codex` → pick any Codex thread → switch mode to **"Context Only · Antigravity Only"** → click Apply (0 Codex quota; works even if Codex membership expired) |
| **Quick operational task (Fast Path)** | Inside an active `/codex` chat, just say `Run the test suite and fix any lint warning` (no `/codex` prefix or plan gate needed) |
| **Red-team branch review** | `/codex Run an adversarial review against main` (strict `read-only` via `--adversarial --base main`) |
| **Switch settings / rename session** | Click **Switch Config (`/codex`)** in the right console, or click **`✎`** beside the session name to rename in-place |
| **Stop task / exit `/codex`** | Click **`■ Stop`** on the live progress bar to abort; say `exit /codex` or click **Exit `/codex`** to return to pure Antigravity |

> **First-time permission tip (optional)**: The first time Antigravity asks to run `run-codex.sh` (or `run-codex.ps1`), you can keep **per-run manual approval** for stricter control, or click **Always Allow** after reviewing the script if you prefer seamless hands-free runs (note that Always Allow grants persistent permission to invoke the runner without further prompts).

---

## 5. FAQ

<details>
<summary><strong>Q1: Does this slow down or bloat my normal (non-<code>/codex</code>) Antigravity chats?</strong></summary>

Negligible overhead. Everyday chats stay 100% native Antigravity. Only a compact local picker snapshot is preloaded in `rules/AGENTS.md` (size depends on your local model and project count) so `/codex` can open the picker in 1 turn; the full `SKILL.md` and per-project session snapshots are lazy-loaded only when you invoke `/codex`.
</details>

<details>
<summary><strong>Q2: Do I have to type <code>/codex</code> on every message? How do I turn it off mid-chat?</strong></summary>

No. Once you pick a project, thread, and settings on the first `/codex` in a conversation, they stay locked for the rest of that chat. To switch settings, type `/codex` again; to return to native Antigravity, simply say `exit /codex` (or `退出 /codex`). To disable the plugin globally, toggle `codex-collaborator` off in Antigravity's **Customizations** page.
</details>

<details>
<summary><strong>Q3: What happens when resuming a Codex thread that is currently open in Codex Desktop?</strong></summary>

Codex Desktop holds an exclusive write lock on threads it has loaded in memory (`already has an active writer`). The plugin **automatically tries `codex queue --thread` first** to queue your turn directly into the open Codex Desktop thread and wait for completion — **no app restart or thread switching required**. Only if your CLI version lacks `codex queue` or queueing fails does it fall back to the 3-choice prompt: **switch to another thread in Codex Desktop and retry in-place (Recommended)**, **gracefully close Codex Desktop (`--quit-app-on-lock`)**, or **non-destructively `fork` the thread**.
</details>

<details>
<summary><strong>Q4: When I continue a Codex thread in Antigravity, does Codex Desktop see the update?</strong></summary>

Yes. In-place `resume` appends new turns directly to the original Codex thread, and both tools edit the exact same workspace files on disk. When `init-shared` is enabled, `.agents/state.md` also keeps both sides aligned on recent milestones.
</details>

<details>
<summary><strong>Q5: Why not build a persistent MCP Server instead?</strong></summary>

Keeping `antigravity-codex` as a native plugin + shell/PowerShell runner means zero background processes, no Node/daemon server required for core execution (`execute`/`review`/`resume`/`fork`, while optional Codex Desktop project/thread lookup uses Python 3), instant auditability, and 100% official `codex exec` CLI compatibility.
</details>

<details>
<summary><strong>Q6: Why not just chat with Gemini in a browser and paste into Codex?</strong></summary>

For generic Q&A, a browser works fine — but inside a real codebase, this plugin eliminates four daily frictions:

- **Zero context copy-pasting**: Antigravity reads your local repo directly;
- **Seamless Codex Desktop thread handoff**: Resume existing threads in-place with full sync back to Codex Desktop;
- **Built-in live side console**: Monitor history and live progress without switching apps;
- **Independent local `git diff` review & fix loops**: Verify real local changes and iterate in one window.
</details>

<details>
<summary><strong>Q7: How do I reopen the "Codex Console" if I closed it? Why doesn't the pane close itself on exit?</strong></summary>

- **Reopen anytime**: Click the **`Codex 控制台`** pill in any previous reply, click `+` in the side-pane header, or simply say "open Codex Console".
- **Why the pane stays open on exit**: Antigravity's `sidecar_sdk` does not currently expose an API for plugins to force-close the host side pane. However, clicking **`退出 /codex`** clears and collapses the console state in ~0.1s, and you can also exit anytime by typing `exit /codex` in chat even if the pane is closed.
</details>

<details>
<summary><strong>Q8: How do I change the project, model, or thread mid-conversation?</strong></summary>

No need to exit first — simply type **`/codex`** again (or click **`切换配置 (/codex)`** in the side console) to re-open the picker and overwrite the locked setup. For quick one-off tweaks (e.g., switching model or reasoning depth), you can also just mention it naturally in your next message.
</details>

<details>
<summary><strong>Q9: Does it work without Codex Desktop (CLI only)?</strong></summary>

Yes. If `state_5.sqlite` is absent or incompatible, the plugin degrades cleanly to "current workspace + new task" while keeping all core coding and review flows working.
</details>

<details>
<summary><strong>Q10: Will parallel conversations or multiple projects overwrite each other? What are the privacy boundaries?</strong></summary>

- **State isolation vs. source isolation**: Console state is keyed by `run_id` and session ID so parallel runs or exiting one session in the same repository never clobber each other; workspaces without an active task default to a clean empty state and never auto-display another project's transcript. Note that `run_id` isolates task state rather than working-tree files — if two tasks edit code **simultaneously in the same repository**, pass `--worktree` for Git worktree isolation.
- **Local-only & sandboxed**: Pure local scripts with zero third-party relays; `review` isolates internal logs/events in a dedicated temp directory and unconditionally refuses to overwrite any existing explicit output file. See [SECURITY.md](./SECURITY.md) and [COMPATIBILITY.md](./COMPATIBILITY.md) for full details.
</details>

<details>
<summary><strong>Q11: Is there any account ban or ToS violation risk?</strong></summary>

Negligible for normal personal use. The plugin uses 100% official **Antigravity plugin APIs** and the official **OpenAI `codex` CLI** (`codex exec` / `resume` / `fork`) — zero private API reverse-engineering, zero OAuth token extraction/proxying, and zero automated bulk abuse. History reading is strictly local under `~/.codex/` with zero extra external network requests.
</details>

<details>
<summary><strong>Q12: How is quota consumed? Is it running a persistent sub-agent in the background?</strong></summary>

No persistent sub-agent — it is an on-demand Skill + local script runner. Quota usage depends on mode:
- **Normal chats (without `/codex`)** or **Context-Only · Pure Antigravity mode**: **zero Codex quota**; only standard Antigravity (Gemini) usage applies.
- **Codex Collaboration mode**: uses both Gemini (planning & review) and Codex (coding & testing), comparable to running both apps side-by-side manually, while eliminating window switching and copy-pasting.
</details>

<details>
<summary><strong>Q13: Can I still use it if my Codex quota runs out or my Codex subscription expires?</strong></summary>

**Yes — history continuity keeps working completely.** As long as your local `~/.codex/` files remain on disk, the plugin reads `state_5.sqlite` and `.jsonl` / `.jsonl.zst` archives locally (no login or active subscription required). Pick **Context-Only · Pure Antigravity** to hand off all legacy projects and threads to Gemini with zero Codex usage. An active Codex quota is only needed when dispatching coding tasks in Codex Collaboration mode.
</details>

<details>
<summary><strong>Q14: Why install a plugin instead of asking Antigravity to run raw <code>codex</code> CLI, or switching to a multi-agent desktop hub?</strong></summary>

- **vs. raw `codex exec` calls**: Raw CLI calls are one-off black-box runs. This plugin adds full **Codex Desktop project tree & `.jsonl.zst` history continuity** (in-place resume + zero-quota Antigravity handoff), a **visual side-pane Codex Console** (click-to-pick settings, live progress, Markdown/LaTeX rendering, `■ Stop`, inline rename), and **engineering safeguards** (3-option write-lock handling, strict `read-only` review, `--worktree` isolation).
- **vs. standalone multi-agent hubs (e.g. Orca / OpenBot)**: Those target heavy multi-agent orchestration in a separate app; `antigravity-codex` stays lightweight **inside Antigravity** and focuses on on-demand dual-engine collaboration plus seamless transition for Codex Desktop users.
</details>

<details>
<summary><strong>Q15: Can it invoke DeepSeek or other OpenAI-compatible providers?</strong></summary>

Theoretically yes (not officially tested). Since the runner delegates directly to your local `codex` CLI, configuring the provider's API key in your environment and setting `model_provider` in `~/.codex/config.toml` should route requests through the same workflow (note that dynamic model pickers and Desktop history features target official Codex).
</details>

---

## 6. Advanced Reference & Repository Structure

<details>
<summary><strong>Runner Subcommands & Repository Tree</strong></summary>

### `run-codex.sh` / `run-codex.ps1` Subcommands
- `doctor` — Check `codex` CLI, auth status, flags, caches, `state_5.sqlite`, `git`, and `SKILL.md` sync
- `list-options` / `sync-options` — Inspect or refresh local models, efforts, projects, and recent threads
- `list-projects` / `list-sessions` / `show-session` — Read-only lookup of Codex Desktop projects and thread history
- `init-shared <ws> [--exclude-state]` — Initialize `AGENTS.md`, `.agents/state.md`, and `SessionStart` hook
- `execute` / `resume` / `fork` — Run Codex in `workspace-write` sandbox (`--prompt`, `--worktree`, `--structured`, `--quit-app-on-lock`, `--no-isolate`, `--verbose`)
- `review` — Run Codex in strict `read-only` sandbox (`--adversarial`, `--base <branch>`, `--structured`)
- `cleanup-worktree <path> [--delete-branch] [--force]` — Safe linked worktree and branch teardown

### Repository Structure
```text
antigravity-codex/
├── README.md                                  # Chinese documentation (default)
├── LICENSE                                    # MIT License
├── docs/
│   ├── README.en.md                           # English documentation
│   ├── COMPATIBILITY.md                       # Verification matrix, dependencies & rollback
│   ├── SECURITY.md                            # Sandbox & security policy
│   ├── CHANGELOG.md                           # Release history
│   ├── INSTALL_WITH_ANTIGRAVITY.md            # Agent-native drag-and-drop install SOP
│   ├── SHARED_WORKSPACE.md                    # Bidirectional shared workspace guide
│   └── assets/                                # Logo, slogan & preview screenshots
├── plugin/                                    # Clean plugin template (zero personal paths)
│   ├── install.sh                             # macOS / Linux installer (--dry-run / --uninstall)
│   ├── install.ps1                            # Windows PowerShell installer (-DryRun / -Uninstall)
│   ├── plugin.json
│   ├── README.md
│   ├── assets/logo.svg
│   ├── rules/AGENTS.md                        # Lightweight /codex 1-turn picker preload
│   ├── sidecars/codex-console/                # Side-pane Codex Console & live monitor
│   └── skills/codex/
│       ├── SKILL.md                           # /codex workflow skill definition
│       ├── resources/
│       │   ├── implementation-task.md
│       │   ├── bugfix-task.md
│       │   ├── review-task.md
│       │   ├── adversarial-review-task.md
│       │   └── report.schema.json
│       └── scripts/
│           ├── run-codex.sh                   # macOS / Linux runner (Bash 3.2 safe)
│           └── run-codex.ps1                  # Windows PowerShell runner
└── tests/
    ├── test-run-codex.sh                      # 162-assertion Bash regression suite
    ├── test-run-codex.ps1                     # Windows PowerShell regression suite
    └── check-docs.py                          # Docs & version consistency checks
```
</details>

---

## Acknowledgements & References

`antigravity-codex` stands on the shoulders of the open-source Antigravity & Codex community. Several design ideas were inspired by or adapted from these projects:

- [xinqinnain/antigravity-codex-commander](https://github.com/xinqinnain/antigravity-codex-commander) — quiet log-summary output, concise output discipline, and visual/UI ownership separation.
- [Silhouette-my/codex-in-anti](https://github.com/Silhouette-my/codex-in-anti) — `--ignore-user-config` whitelist isolation and `--worktree` branch isolation.
- [lbc9168/antigravity-codex-worker](https://github.com/lbc9168/antigravity-codex-worker) — scenario-specific task templates (`implementation` / `bugfix` / `review`), strict `read-only` audit mode, `--image` reference-screenshot forwarding, standalone Codex CLI path fallback, and unsolicited `git commit` / `git reset --hard` guardrails.
- [JAY201368/codex-castor](https://github.com/JAY201368/codex-castor) — `doctor` environment health check, structured `--output-schema` delivery report (`report.schema.json`), automatic post-run duration/token telemetry & Git diff summary, safe `cleanup-worktree` teardown, plus Codex quota display, zero-token `PreInvocation` telemetry hook, Windows process-tree cleanup, and `--symlink` dev install mode.
- [vacuityv/codex-plugin-antigravity](https://github.com/vacuityv/codex-plugin-antigravity) — red-team `--adversarial` review mode and `--base <branch>` branch-diff review workflow.
- [crazyzhang277/codex-antigravity-bridge](https://github.com/crazyzhang277/codex-antigravity-bridge) — installer dry-run preview (`--dry-run` / `-DryRun`) and clean uninstall workflow.
- [IlleJiViN/codex-antigravity-subagent](https://github.com/IlleJiViN/codex-antigravity-subagent) — independent community project disclaimer and `SECURITY.md` / `CHANGELOG.md` governance structure.
- [basicmachines-co/basic-memory](https://github.com/basicmachines-co/basic-memory) — optional cross-agent long-term memory MCP recommended in [SHARED_WORKSPACE.md](./SHARED_WORKSPACE.md).
- [xzha0637-design/token-tracker](https://github.com/xzha0637-design/token-tracker) — live `■ Stop` run-cancellation control in the sidecar console and `[P0 / P1 / P2]` tiered handoff context summarization when handing off long Codex sessions to pure Antigravity.
- [DoubleQuartzer/antigravity-codex-bridge](https://github.com/DoubleQuartzer/antigravity-codex-bridge) — using `codex queue --thread` to dispatch turns into an open Codex Desktop session without hitting write-lock conflicts.
- [CraneBW/codex-relay](https://github.com/CraneBW/codex-relay) — collapsible syntax-colored `git diff` preview inside the side-pane console.

## Contact

If you have any questions, suggestions, or feedback, feel free to open a [GitHub Issue](https://github.com/agy-codex/antigravity-codex/issues) or reach out directly at [wgq25@mails.tsinghua.edu.cn](mailto:wgq25@mails.tsinghua.edu.cn).

## License

[MIT](../LICENSE)
