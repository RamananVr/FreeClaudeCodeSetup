#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/_common.sh"
SETTINGS_PATH=""
INSTALL_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --settings-path) [ $# -ge 2 ] || die "--settings-path requires a value"; SETTINGS_PATH="$2"; shift 2 ;;
    --install-dir) [ $# -ge 2 ] || die "--install-dir requires a value"; INSTALL_DIR="$2"; shift 2 ;;
    *) die "Unknown argument: $1" ;;
  esac
done
if ! node "$SCRIPT_DIR/../../shared/configure-claude-search.mjs" "$SETTINGS_PATH" "$INSTALL_DIR"; then
  die "Claude Code search setup failed. Resolve the error above, or use --no-web-search for an inference-only install."
fi
