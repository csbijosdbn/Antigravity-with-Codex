#!/usr/bin/env bash
set -euo pipefail

# One-command installer for antigravity-codex (macOS / Linux)
# Copies the codex-collaborator plugin into ~/.gemini/config/plugins/codex-collaborator
# and replaces <USER_HOME> with the literal absolute home directory path.

export PATH="${PATH}:/opt/homebrew/bin:/usr/local/bin:${HOME}/.npm-global/bin:/Applications/ChatGPT.app/Contents/Resources/codex-cli/codex-path:/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_PLUGIN_DIR="${SCRIPT_DIR}"
USER_HOME="${TARGET_HOME:-${HOME}}"
DEST_PLUGIN_DIR="${USER_HOME}/.gemini/config/plugins/codex-collaborator"

DRY_RUN="0"
UNINSTALL="0"
SYMLINK="0"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN="1"; shift ;;
    --uninstall) UNINSTALL="1"; shift ;;
    --symlink) SYMLINK="1"; shift ;;
    -h|--help)
      cat <<'EOF'
Usage: ./install.sh [--dry-run] [--uninstall] [--symlink]
  --dry-run    Preview planned file changes without modifying disk.
  --uninstall  Remove ~/.gemini/config/plugins/codex-collaborator cleanly.
  --symlink    Dev mode: symlink runtime scripts & sidecar UI to this repo (keeps SKILL.md/AGENTS.md rendered copies).
EOF
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option '$1' (expected --dry-run, --uninstall, or --symlink)" >&2
      exit 2
      ;;
  esac
done

if [[ "$UNINSTALL" == "1" ]]; then
  if [[ "$DRY_RUN" == "1" ]]; then
    echo "[DRY-RUN] Would remove plugin directory: $DEST_PLUGIN_DIR"
    exit 0
  fi
  if [[ -d "$DEST_PLUGIN_DIR" ]]; then
    rm -rf "$DEST_PLUGIN_DIR"
    echo "==> Uninstalled antigravity-codex from: $DEST_PLUGIN_DIR"
  else
    echo "==> Nothing to uninstall (directory not found): $DEST_PLUGIN_DIR"
  fi
  exit 0
fi

if [[ ! -d "$SRC_PLUGIN_DIR" ]]; then
  echo "ERROR: Plugin template directory not found at: $SRC_PLUGIN_DIR" >&2
  exit 1
fi

if [[ "$DRY_RUN" == "1" ]]; then
  echo "[DRY-RUN] Would install antigravity-codex (codex-collaborator) to: $DEST_PLUGIN_DIR"
  echo "[DRY-RUN] Would copy plugin bundle from: $SRC_PLUGIN_DIR"
  echo "[DRY-RUN] Would replace <USER_HOME> with '${USER_HOME}' in SKILL.md and rules/AGENTS.md"
  echo "[DRY-RUN] Would run run-codex.sh sync-options to populate local Codex models and projects"
  exit 0
fi

echo "==> Installing antigravity-codex (codex-collaborator)..."
echo "    Target directory: $DEST_PLUGIN_DIR"

DEST_PARENT="$(dirname "$DEST_PLUGIN_DIR")"
mkdir -p "$DEST_PARENT"
STAGE_DIR="${DEST_PARENT}/.codex-collaborator.stage.$$"
BACKUP_DIR="${DEST_PARENT}/.codex-collaborator.bak.$$"
PRESERVE_BACKUP="0"
rm -rf "$STAGE_DIR" "$BACKUP_DIR"
cleanup_install_dirs() {
  rm -rf "$STAGE_DIR"
  if [[ "$PRESERVE_BACKUP" != "1" ]]; then
    rm -rf "$BACKUP_DIR"
  fi
}
trap cleanup_install_dirs EXIT

mkdir -p "$STAGE_DIR"

# Assemble and validate full plugin bundle in a clean staging directory first
cp -R "${SRC_PLUGIN_DIR}/." "$STAGE_DIR/"
rm -f "${STAGE_DIR}/install.sh" "${STAGE_DIR}/install.ps1"

# In --symlink dev mode, link static runtime files back to the repo working tree
# while keeping rendered SKILL.md and rules/AGENTS.md as isolated copies.
if [[ "$SYMLINK" == "1" ]]; then
  for REL_FILE in \
    "plugin.json" \
    "hooks.json" \
    "sidecars/codex-console/server.mjs" \
    "sidecars/codex-console/index.html" \
    "skills/codex/scripts/run-codex.sh" \
    "skills/codex/scripts/run-codex.ps1" \
    "skills/codex/scripts/remote-runner.mjs" \
    "skills/codex/scripts/remote-projects.mjs" \
    "skills/codex/scripts/project-catalog.py" \
    "skills/codex/scripts/telemetry-hook.mjs"; do
    if [[ -f "${SRC_PLUGIN_DIR}/${REL_FILE}" ]]; then
      rm -f "${STAGE_DIR}/${REL_FILE}"
      ln -s "${SRC_PLUGIN_DIR}/${REL_FILE}" "${STAGE_DIR}/${REL_FILE}"
    fi
  done
  echo "    Mode: --symlink (dev live-link enabled for scripts & sidecar UI)"
fi

# Replace <USER_HOME> placeholder with literal absolute path in SKILL.md and rules/AGENTS.md
ESCAPED_HOME="$(printf '%s\n' "$USER_HOME" | sed 's/[&/\]/\\&/g')"
for TARGET_MD in "${STAGE_DIR}/skills/codex/SKILL.md" "${STAGE_DIR}/rules/AGENTS.md"; do
  if [[ -f "$TARGET_MD" ]]; then
    TMP_MD="${TARGET_MD}.tmp"
    sed "s|<USER_HOME>|${ESCAPED_HOME}|g" "$TARGET_MD" > "$TMP_MD"
    mv "$TMP_MD" "$TARGET_MD"
  fi
done

# Make runner script executable and verify syntax before replacing target directory
STAGED_RUNNER="${STAGE_DIR}/skills/codex/scripts/run-codex.sh"
if [[ -f "$STAGED_RUNNER" ]]; then
  chmod +x "$STAGED_RUNNER"
  bash -n "$STAGED_RUNNER"
fi

# Atomically swap staging directory into place so stale files from other versions never remain
if [[ -d "$DEST_PLUGIN_DIR" ]]; then
  mv "$DEST_PLUGIN_DIR" "$BACKUP_DIR"
fi
if ! mv "$STAGE_DIR" "$DEST_PLUGIN_DIR"; then
  if [[ -d "$BACKUP_DIR" ]]; then
    if ! mv "$BACKUP_DIR" "$DEST_PLUGIN_DIR"; then
      PRESERVE_BACKUP="1"
      echo "ERROR: Failed to restore previous plugin installation. Backup preserved at: $BACKUP_DIR" >&2
    fi
  fi
  echo "ERROR: Failed to replace plugin directory at $DEST_PLUGIN_DIR" >&2
  exit 1
fi
rm -rf "$BACKUP_DIR"

# Sync live Codex model & project catalog
RUNNER_SCRIPT="${DEST_PLUGIN_DIR}/skills/codex/scripts/run-codex.sh"
if [[ -x "$RUNNER_SCRIPT" ]]; then
  "$RUNNER_SCRIPT" sync-options || true
fi

# Stop any stale sidecar server still running from the replaced plugin directory
if command -v pkill >/dev/null 2>&1; then
  pkill -f "${DEST_PLUGIN_DIR}/sidecars/codex-console/server.mjs" >/dev/null 2>&1 || true
fi

echo "==> Plugin files installed and validated successfully!"
echo ""

# Check OpenAI Codex CLI status
if command -v codex >/dev/null 2>&1; then
  CODEX_PATH="$(command -v codex)"
  CODEX_VER="$(codex --version 2>/dev/null || echo 'unknown')"
  echo "==> Detected Codex CLI: ${CODEX_VER} (${CODEX_PATH})"
  if CODEX_AUTH="$(codex login status 2>&1)"; then
    echo "==> Codex auth status: ${CODEX_AUTH}"
  else
    echo "!!  Codex CLI is not logged in yet. Run 'codex login' once in your terminal."
  fi
else
  echo "!!  'codex' CLI was not found in PATH."
  echo "    Install it via: npm install -g @openai/codex   (or: brew install codex)"
  echo "    Then run:       codex login"
fi

echo ""
echo "Done! Next steps:"
echo "  1. In Antigravity, normal messages still run directly with Gemini."
echo "  2. Type '/codex <your request>' whenever you want to invoke the Gemini x Codex workflow."
echo "  3. On the first run of run-codex.sh, click 'Always Allow' for seamless future runs."
