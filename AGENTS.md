# Antigravity-with-Codex repository guide

This repository distributes the `codex-collaborator` plugin. Installation instructions for agents are in [INSTALL.md](INSTALL.md). When asked to install, follow that document and run the platform installer; do not manually rewrite plugin files or install from the upstream repository.

- Windows: PowerShell 7 (`pwsh`), Node.js 22 LTS, Python 3. Unix: Bash, Node.js 22 LTS, Python 3.
- Use `plugin/install.ps1` or `plugin/install.sh` from a checkout. Root `install.ps1` / `install.sh` also support bootstrap downloads.
- Preserve upstream MIT attribution. `docs/UPSTREAM_README.md` is historical upstream documentation, not the current installation guide.
- Remote tasks use `remote://<hostId>/<projectId>` identifiers; never pass their POSIX paths to local filesystem operations. See `docs/REMOTE_PROJECTS.md`.
- Verify only the behavior changed. Existing Windows and remote suites have already been run; do not expand testing unnecessarily.
- Do not commit Codex Home, authentication files, SSH keys, user configuration, or real connection metadata.
