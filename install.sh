#!/usr/bin/env bash
set -euo pipefail

# Accepts the underlying installer's --dry-run / --uninstall / --symlink flags.
# For a standalone downloaded bootstrap, --symlink is disallowed: the checkout is temporary.
for dependency in node python3; do
  command -v "$dependency" >/dev/null 2>&1 || { echo "ERROR: Install $dependency first (Node.js 22 LTS / Python 3)." >&2; exit 127; }
done
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "${script_dir}/plugin/install.sh" ]]; then
  exec bash "${script_dir}/plugin/install.sh" "$@"
fi
for dependency in curl unzip; do
  command -v "$dependency" >/dev/null 2>&1 || { echo "ERROR: Install $dependency first." >&2; exit 127; }
done
for arg in "$@"; do
  if [[ "$arg" == --symlink ]]; then echo 'ERROR: Clone the repository before using --symlink.' >&2; exit 2; fi
done
ref="${ANTIGRAVITY_CODEX_REF:-main}"
if [[ ! "$ref" =~ ^[A-Za-z0-9_.-]+$ ]]; then echo 'ERROR: Invalid ref.' >&2; exit 2; fi
bootstrap_dir="$(mktemp -d "${TMPDIR:-/tmp}/antigravity-with-codex.XXXXXXXX")"
trap 'rm -rf -- "$bootstrap_dir"' EXIT
curl --fail --location --silent --show-error "https://github.com/csbijosdbn/Antigravity-with-Codex/archive/${ref}.zip" -o "${bootstrap_dir}/source.zip"
unzip -q "${bootstrap_dir}/source.zip" -d "$bootstrap_dir"
installers=("${bootstrap_dir}"/*/plugin/install.sh)
if [[ ${#installers[@]} != 1 || ! -f "${installers[0]}" ]]; then echo 'ERROR: Plugin installer missing in archive.' >&2; exit 1; fi
bash "${installers[0]}" "$@"
echo 'In Antigravity: reload the window, enable codex-collaborator under Customize / Plugins, then type /codex.'
