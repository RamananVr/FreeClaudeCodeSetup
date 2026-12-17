#!/usr/bin/env bash
#
# Sync GitHub Copilot models through OmniRoute's authenticated management API.
# --list-only reads the last synced catalog without changing it.
#
# Usage: refresh-models.sh [--port <n>] [--stage-dir <path>] [--list-only]
#                         [--connect] [--verify-model <id>]

set -euo pipefail

source "$(dirname "$0")/_common.sh"

PORT=20128
LIST_ONLY=0
CONNECT=0
VERIFY_MODEL=""

while [ $# -gt 0 ]; do
  case "$1" in
    --port)      [ $# -ge 2 ] || die "--port requires a value"; PORT="$2"; shift 2 ;;
    --stage-dir) [ $# -ge 2 ] || die "--stage-dir requires a value"; shift 2 ;;
    --list-only) LIST_ONLY=1; shift ;;
    --connect) CONNECT=1; shift ;;
    --verify-model) [ $# -ge 2 ] || die "--verify-model requires a value"; VERIFY_MODEL="$2"; shift 2 ;;
    *) die "Unknown argument: $1" ;;
  esac
done

command -v omniroute >/dev/null 2>&1 ||
  die "omniroute is not on PATH. Run setup-omniroute.sh first."

if [ "$LIST_ONLY" -eq 1 ] && { [ "$CONNECT" -eq 1 ] || [ -n "$VERIFY_MODEL" ]; }; then
  die "--list-only cannot connect or verify inference."
fi

omni_json() {
  local raw
  raw="$(omniroute --quiet --output json --base-url "http://localhost:$PORT" "$@")" ||
    die "OmniRoute command failed: $*"
  printf '%s' "$raw" | node -e '
    let raw = "";
    process.stdin.on("data", chunk => raw += chunk);
    process.stdin.on("end", () => {
      const start = raw.indexOf("{");
      if (start < 0) throw new Error("OmniRoute returned no JSON object.");
      const body = JSON.parse(raw.slice(start));
      if (body.error) throw new Error(`OmniRoute API error: ${JSON.stringify(body.error)}`);
      if (body.ok === false) throw new Error("OmniRoute rejected the model sync.");
      process.stdout.write(JSON.stringify(body));
    });
  '
}

copilot_connections() {
  omni_json api providers get-api-providers | node -e '
    let raw = "";
    process.stdin.on("data", chunk => raw += chunk);
    process.stdin.on("end", () => {
      const body = JSON.parse(raw);
      if (!Array.isArray(body.connections)) throw new Error("OmniRoute returned no provider inventory.");
      const ids = body.connections
        .filter(c => c.isActive && /^(gh|github)$/.test(c.provider))
        .map(c => c.id);
      process.stdout.write(ids.join("\n"));
    });
  '
}

connections="$(copilot_connections)"
if [ -z "$connections" ] && [ "$CONNECT" -eq 1 ]; then
  warn "Connect GitHub Copilot at http://localhost:$PORT/dashboard/oauth (Providers/OAuth -> GitHub Copilot -> Connect)."
  if [ -t 0 ]; then
    if command -v open >/dev/null 2>&1; then
      open "http://localhost:$PORT/dashboard/oauth" ||
        warn "Could not open the browser. Visit the URL above."
    fi
    read -r -p "Press ENTER after GitHub Copilot is connected..." _
    connections="$(copilot_connections)"
  fi
fi
[ -n "$connections" ] ||
  die "No active GitHub Copilot connection. Connect at http://localhost:$PORT/dashboard/oauth, then re-run."

catalog=""
while IFS= read -r connection; do
  if [ "$LIST_ONLY" -eq 0 ]; then
    info "Syncing live models for Copilot connection $connection..."
    sync="$(omni_json api providers post-api-providers-id-sync-models --id "$connection")"
    printf '%s' "$sync" | node -e '
      let raw = "";
      process.stdin.on("data", chunk => raw += chunk);
      process.stdin.on("end", () => {
        const body = JSON.parse(raw);
        if (body.ok !== true || body.source !== "api")
          throw new Error("Copilot did not return a live model catalog. Check the connection and re-run.");
      });
    '
  fi
  models="$(omni_json api providers get-api-providers-id-models --id "$connection")"
  ids="$(printf '%s' "$models" | node -e '
    let raw = "";
    process.stdin.on("data", chunk => raw += chunk);
    process.stdin.on("end", () => {
      const body = JSON.parse(raw);
      if (!["api", "cache"].includes(body.source))
        throw new Error("Only a bundled model catalog is available. Run refresh-models.sh without --list-only to sync live models.");
      if (!Array.isArray(body.models)) throw new Error("Copilot returned no model inventory.");
      const ids = body.models.map(model => {
        if (!model.id) throw new Error("Copilot returned a model without an id.");
        return "github/" + model.id.replace(/^(gh|github)\//, "");
      });
      process.stdout.write(ids.join("\n"));
    });
  ')"
  catalog="${catalog}${ids}"$'\n'
done <<< "$connections"
catalog="$(printf '%s' "$catalog" | sed '/^$/d' | sort -u)"
[ -n "$catalog" ] || die "No Copilot models were discovered. Check the provider connection."

count="$(printf '%s\n' "$catalog" | wc -l | tr -d ' ')"
if [ "$LIST_ONLY" -eq 1 ]; then
  info "Cached Copilot models ($count):"
else
  info "Live Copilot models ($count):"
fi
while IFS= read -r model; do printf '    %s\n' "$model"; done <<< "$catalog"

if [ -n "$VERIFY_MODEL" ]; then
  VERIFY_MODEL="${VERIFY_MODEL/#gh\//github/}"
  printf '%s\n' "$catalog" | grep -Fx -- "$VERIFY_MODEL" >/dev/null ||
    die "Model '$VERIFY_MODEL' is not in the live Copilot catalog. Re-run setup with --model <id> from the list above."
  info "Sending a minimal inference request to verify $VERIFY_MODEL..."
  PORT="$PORT" VERIFY_MODEL="$VERIFY_MODEL" node --input-type=module -e '
    const key = process.env.OMNIROUTE_API_KEY || "omniroute-no-auth";
    const response = await fetch(`http://localhost:${process.env.PORT}/v1/messages`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "anthropic-version": "2023-06-01",
        Authorization: `Bearer ${key}`,
        "x-api-key": key
      },
      body: JSON.stringify({
        model: process.env.VERIFY_MODEL,
        max_tokens: 16,
        messages: [{ role: "user", content: "Reply with exactly OK." }]
      }),
      signal: AbortSignal.timeout(90000)
    });
    if (!response.ok)
      throw new Error(`Inference failed for ${process.env.VERIFY_MODEL}: HTTP ${response.status} ${await response.text()}`);
    const body = await response.json();
    if (body.type !== "message" || !body.content?.some(item => item.type === "text" && item.text))
      throw new Error(`Inference returned no text for ${process.env.VERIFY_MODEL}. Check the provider and model before retrying setup.`);
  '
  ok "Inference verified for $VERIFY_MODEL."
fi
