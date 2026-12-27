# OmniRoute + Claude Code Setup

Scripts to install [OmniRoute](https://omniroute.dev) and route the default **`claude`**
command through OmniRoute → **GitHub Copilot**, keeping the router running so `claude`
always has a live backend.

The setup scripts currently install **OmniRoute 3.8.55** and require Node.js
**22.22.2** (or a supported Node 24+ release).

On Windows, optional [Claude Desktop setup](#claude-desktop-windows) also installs
the official desktop app and prepares a local gateway profile.

The repo is split by operating system:

| Directory | Platform | Entry point |
| --- | --- | --- |
| [`windows/`](#windows) | Windows 10/11 (x64 / arm64) | `windows\bootstrap.ps1` |
| [`macos/`](#macos)     | macOS (Intel / Apple Silicon) | `macos/bootstrap.sh` |

Both do the same thing: install OmniRoute, route the default `claude` through it via
Claude Code's `settings.json`, start the local server, connect GitHub Copilot, sync
the live model catalog, configure [MCP web search](#claude-code-web-search-windows-and-macos),
and register an autostart agent (Scheduled Task on Windows,
launchd on macOS). Before changing Claude's routing, setup confirms the selected
model is in the live catalog and sends one small inference request (`Reply with
exactly OK.`, up to 16 output tokens). This uses your Copilot account.

If sign-in is incomplete, live model sync fails, or inference is rejected, setup
stops without changing Claude's routing. Complete sign-in or choose an available
model, then re-run setup. `-NoLaunch` / `--no-launch` skips only the interactive
Claude session, not these checks.

## What this changes

- Your default `claude` now routes to GitHub Copilot via OmniRoute (default model
  `github/claude-opus-5.5`).
- Windows and macOS setup set `permissions.defaultMode` to `bypassPermissions`
  in your user `settings.json`, so new Claude Code sessions skip routine permission
  prompts. Existing allow/ask/deny rules are preserved; explicit ask/deny rules and
  managed policies still apply. This is not Auto mode and does not use its classifier.
  To use another mode for one session, run `claude --permission-mode manual`.
  To change the persistent default afterward, edit `permissions.defaultMode` in
  `~/.claude/settings.json`. Re-running setup sets it back to `bypassPermissions`.
- Your prior `settings.json` is backed up to `settings.json.bak` — revert anytime by
  restoring it.
- Other connected providers show up via gateway model discovery, so you can switch
  in-session with `/model <id>` (see [Selecting a Copilot model](#selecting-a-copilot-model)).

---

## Windows

Encodes several hard-won Windows workarounds:

- The direct `npm install -g omniroute` fails because a transitive dep pins
  `yuku-ast@0.6.5`, which is missing from some npm feeds. Setup installs into a staging
  dir with an `overrides` pin, then junctions it into the global `node_modules`.
- Routing lives in Claude Code's supported `settings.json` `env` block (no wrapper), so
  plain `claude` routes through OmniRoute → Copilot. Setup shows a disclaimer and backs
  up your prior `settings.json` first.
- On `win32-arm64` machines, OmniRoute's native deps (`wreq-js`) ship no arm64 binary.
  Setup detects ARM64 and automatically downloads a pinned, portable x64 Node (to
  `~/.omniroute/node-x64`, checksum-verified), runs the OmniRoute install under it, and
  bakes its absolute path into the generated `omniroute` shims.
- Logon startup resolves `omniroute.cmd` on `PATH` before checking the npm prefix,
  so a later prefix change does not break an existing install. PowerShell-only
  launchers are invoked through PowerShell rather than a file association.

### Requirements

- Windows 10/11, PowerShell 7 (`pwsh`) recommended.
- Node.js 22.22.2 or a supported Node 24+ release on `PATH`. On ARM64, setup
  auto-provisions a compatible x64 Node for OmniRoute.
- Claude Code installed (`claude` on `PATH`).
- A GitHub Copilot subscription (connected via the OmniRoute dashboard on first run).

### Contents

| Script | Purpose |
| --- | --- |
| `windows\bootstrap.ps1`                      | One command: run setup then register autostart. Start here. |
| `windows\scripts\setup-omniroute.ps1`        | Install OmniRoute, route the default `claude`, start the server, connect Copilot, show the model catalog. |
| `windows\scripts\refresh-models.ps1`         | Sync live Copilot models; optionally connect and verify a model. `-ListOnly` reads the cached catalog. |
| `windows\scripts\configure-claude-routing.ps1` | Merge the OmniRoute routing `env` block into `settings.json` (idempotent; backs up to `.bak`). |
| `windows\scripts\ensure-x64-node.ps1`        | On ARM64, provision a pinned portable x64 Node (checksum-verified). No-op on x64. |
| `windows\scripts\start-omniroute.ps1`        | Idempotently start the server if it is not already up. |
| `windows\scripts\install-autostart.ps1`      | Register/remove a per-user logon task that keeps the server running. |
| `windows\scripts\setup-claude-desktop.ps1`   | Verify OmniRoute, install Desktop if needed, and prepare an importable gateway profile. |
| `windows\scripts\export-claude-desktop-preferences.ps1` | Export reusable Work IQ connector preferences using your approved OAuth settings. |
| `windows\scripts\install-claude-desktop.ps1` | Install the signature-verified official MSIX, requesting Windows elevation when needed. |
| `windows\scripts\configure-claude-search.ps1` | Verify and configure user-scoped MCP web search for Claude Code. |
| `windows\scripts\configure-claude-connectors.ps1` | Opt-in GitHub and Work IQ MCP setup for Claude Code; preserves existing entries. |
| `windows\scripts\github-mcp-headers.ps1`      | Supply GitHub MCP authentication from GitHub CLI's credential store. |
| `shared\omniroute-search-mcp.mjs`            | Dependency-free search connector shared by Claude Code and Desktop. |
| `windows\scripts\claude-mcp-shim.cmd`        | (Agency users) Stand-in `claude` binary that repairs Agency's MCP config. |
| `windows\scripts\fix-mcp-config.ps1`         | Helper for the shim: strips the invalid string `tools` field Agency adds to http MCP servers. |

### Quick start

```powershell
# One command: install + route claude + start server + register autostart, then launch.
pwsh -File .\windows\bootstrap.ps1
```

Or run the steps individually:

```powershell
pwsh -File .\windows\scripts\setup-omniroute.ps1      # install + route + start
pwsh -File .\windows\scripts\install-autostart.ps1    # autostart at logon
claude                                                # launch (routed)
```

### Common options

```powershell
# Bootstrap with a specific model and no interactive launch.
pwsh -File .\windows\bootstrap.ps1 -Model github/claude-opus-5.5 -NoLaunch

# Also install Desktop and prepare its gateway profile; opens Desktop instead of the CLI.
pwsh -File .\windows\bootstrap.ps1 -Desktop

# Bootstrap setup only, skip the logon task.
pwsh -File .\windows\bootstrap.ps1 -NoAutostart

# Configure inference without the optional web-search workaround.
pwsh -File .\windows\bootstrap.ps1 -NoWebSearch

# Skip the confirmation pause before routing your default claude (unattended installs).
pwsh -File .\windows\bootstrap.ps1 -AcceptRoutingChange

# Pin a different supported x64 Node version on ARM64.
pwsh -File .\windows\bootstrap.ps1 -X64NodeVersion 22.22.2

# Install another OmniRoute release explicitly.
pwsh -File .\windows\bootstrap.ps1 -OmniRouteVersion 3.8.55

# If API authentication is enabled, provide a dedicated inference key without
# putting it on the command line.
$env:OMNIROUTE_API_KEY = "<your OmniRoute API key>"
pwsh -File .\windows\bootstrap.ps1

# Refresh Azure Artifacts feed auth before installing (fixes TLS/401 errors).
pwsh -File .\windows\scripts\setup-omniroute.ps1 -RefreshFeedAuth

# Use a non-default port everywhere.
pwsh -File .\windows\scripts\setup-omniroute.ps1 -Port 20200
pwsh -File .\windows\scripts\install-autostart.ps1 -Port 20200
```

### Claude Code web search (Windows and macOS)

Claude Code setup now includes **OmniRouteWebSearch**, using the same verified
keyless Keenable backend as Desktop. It registers a user-scoped local stdio MCP
server through `claude mcp`, allows its search tool, and denies only the native
`WebSearch` tool that Copilot inference rejects. Existing MCP servers, routing,
other permissions, and unrelated settings are preserved. Existing settings and
user configuration are backed up once to `.bak` before changes.

On an already configured machine, add or repair search without reinstalling
OmniRoute:

```powershell
pwsh -File .\windows\scripts\configure-claude-search.ps1
```

```bash
bash ./macos/scripts/configure-claude-search.sh
```

Start a new `claude` session, check `/mcp`, then ask for current news with source
links. The connector starts with Claude Code, reads the gateway URL/token from
your existing `settings.json`, and sends searches through OmniRoute to Keenable.
No new API key, npm dependency, background service, or listening port is needed.
Custom gateway ports and `CLAUDE_CONFIG_DIR` are respected.

The shared runtime is copied to `~/.omniroute/omniroute-search-mcp.mjs`; keep it
in place. Search verification failures stop configuration instead of installing
a broken connector. Use `-NoWebSearch` on Windows bootstrap/setup or
`--no-web-search` on macOS bootstrap/setup to omit the workaround. That flag
does not remove an already configured connector.

#### Optional GitHub and Work IQ connectors (Windows)

These are separate from inference routing and are not enabled by bootstrap.
With PowerShell 7, add either or both:

```powershell
gh auth login
pwsh -File .\windows\scripts\configure-claude-connectors.ps1 -GitHub
pwsh -File .\windows\scripts\configure-claude-connectors.ps1 `
  -WorkIq -WorkIqClientId "<approved OAuth application client ID>"
```

GitHub uses the official remote MCP endpoint and a `headersHelper` installed in
`~/.omniroute`; tokens are obtained from `gh` at connection time, not embedded
in configuration. Work IQ uses its remote endpoint and your approved OAuth
client ID, with callback port 12798 by default (`-WorkIqCallbackPort` overrides
it). Start a new Claude session and complete OAuth through `/mcp`.
Existing named connectors are skipped, and unrelated servers are preserved.
Neither script copies Agency hooks, plugin marketplaces, personal model
preferences, or permission-bypass settings.

### Claude Desktop (Windows)

Claude Desktop can route both its Claude and Code tabs through OmniRoute using
its supported **third-party inference / Gateway** mode. CLI routing in
`~/.claude/settings.json` does not configure the Desktop app.

For a new machine, run bootstrap with `-Desktop` as shown above. If OmniRoute is
already installed:

```powershell
pwsh -File .\windows\scripts\setup-claude-desktop.ps1

# Prepare without opening the app, or use another model/port/export location.
pwsh -File .\windows\scripts\setup-claude-desktop.ps1 -NoLaunch
# Omit the web-search workaround and prepare an inference-only profile.
pwsh -File .\windows\scripts\setup-claude-desktop.ps1 -NoWebSearch
pwsh -File .\windows\scripts\setup-claude-desktop.ps1 `
  -Model github/claude-opus-5.5 -Port 20200 `
  -ConfigPath "$HOME\.omniroute\desktop-gateway.json"
```

The script starts the existing router if needed, syncs live Copilot models, and
verifies inference. It reuses an installed official MSIX package or downloads the
latest official x64/ARM64 MSIX and verifies its Authenticode signature and
Anthropic publisher before installing. Approve Windows' administrator prompt
using the same Windows account; the MSIX includes a packaged service. It does
not silently fall back to the legacy EXE installer or change Windows policies.

The generated profile defaults to
`$HOME\.omniroute\claude-desktop-gateway.json`. It uses
`http://localhost:20128` (without `/v1`), static Bearer authentication, your
selected model first, and Sonnet/Haiku family routes only when those models are
present in the live catalog. Set `OMNIROUTE_API_KEY` before running if your
gateway requires a real key. The exported JSON contains that key in plaintext:
keep it outside the repository and private. An existing export is backed up
once to `.bak`.

Re-running setup preserves unrelated fields and MCP connectors in the existing
**export**, including `coworkEgressAllowedHosts` and Work IQ OAuth configuration.
It does not read or modify Desktop's encrypted saved-profile library. To bring
settings from a separately exported profile, create a private JSON file containing
only `managedMcpServers` and/or `coworkEgressAllowedHosts`, then run:

```powershell
pwsh -File .\windows\scripts\setup-claude-desktop.ps1 `
  -AdditionalConfigPath "$HOME\.omniroute\desktop-additional.json"
```

To reproduce the configured **Work IQ + OmniRouteWebSearch** connector selection
without copying Desktop's credential storage, generate the additional preferences
using your deployment's approved OAuth client ID and scope:

```powershell
pwsh -File .\windows\scripts\export-claude-desktop-preferences.ps1 `
  -WorkIqClientId "<approved OAuth application client ID>" `
  -WorkIqScope "<approved Work IQ OAuth scope>"
pwsh -File .\windows\scripts\setup-claude-desktop.ps1 `
  -AdditionalConfigPath "$HOME\.omniroute\desktop-additional.json"
```

The exporter preserves other connectors and replaces Work IQ by name. It backs
up existing preferences once to `.bak` and rejects full gateway profiles.
It does not import OAuth tokens or set an egress wildcard. To explicitly supply
an approved egress allowlist, use `-CoworkEgressAllowedHosts`; otherwise the
existing list is preserved. Desktop setup generates OmniRouteWebSearch with
local paths. Complete the Desktop import below and authenticate Work IQ in
Desktop; exporting preferences does not sign in or apply configuration.

#### Skill and plugin preference inventory

[`shared/claude-preferences.json`](shared/claude-preferences.json) records the
configured connector selection, 21 installed Desktop skill names, 10 enabled
Claude Code plugin names, their installed skill names, and the repo-owned
`list-models` skill. It is a reference inventory, **not an importable Desktop
profile or an automatic plugin installer**.

Third-party skill code, private marketplace details, credentials, account IDs,
and machine-specific paths are not included. Desktop's bundled skills remain
app-managed. Custom skills and Claude Code plugins must be installed separately
from their authorized sources; the inventory alone does not enable them.
The repo-owned `list-models` skill is already available to Claude Code when
working in this repository.

Connectors merge by name (additional entries replace matching export entries);
an explicitly supplied egress list replaces the export's list, including an empty
list. Supply only the hosts your tools need. Work IQ's Desktop connector may need
deployment-specific OAuth fields such as `mode`, `clientId`, `authorizationServer`,
`scope`, `omitResource`, `callbackHost`, and `callbackPort`; preserve these from
your approved export rather than copying another user's credentials.
OmniRouteWebSearch is managed by setup, while other disabled built-in tools are
preserved. `-NoWebSearch` removes only the generated search connector and its
`WebSearch` disable entry from the new export.

**Complete the local import in Desktop** (the script prepares the profile; it
does not apply it):

1. On the sign-in screen, do not sign in to Anthropic. Open the app menu, then
   **Help > Troubleshooting > Enable Developer Mode**. Save ongoing work first:
   enabling Developer Mode may restart Desktop.
2. Open **Developer > Configure Third-Party Inference**.
3. In the configuration picker, choose **Import configuration** and select the
   generated JSON. The app handles its own per-user credential storage.
4. Click **Test connection**, then **Apply Changes > Relaunch now**.
5. Confirm the selected model and send `Reply with exactly OMNIROUTE_DESKTOP_OK.`
6. Under **Connectors**, confirm **OmniRouteWebSearch** uses **Local command (stdio)**.
   Ask for current news with source links; enable the connector in the **+** menu
   if it is turned off.

#### Desktop web search

Copilot inference rejects Anthropic's native server-side web-search tool with
`The use of the web search tool is not supported.` Desktop setup therefore
verifies OmniRoute's keyless **Keenable** search backend, copies
the shared runtime as `desktop-search-mcp.mjs` beside the exported JSON, and adds the
**OmniRouteWebSearch** local MCP connector to the profile. It disables only the
unsupported native `WebSearch` tool; use the connector for searches instead.

Desktop launches the connector on demand using the resolved Node executable.
No npm dependencies, additional listening port, scheduled task, or local TLS
certificate is needed. The connector reads the gateway URL and credential from
the exported JSON, including a custom port or `OMNIROUTE_API_KEY`. Keep both
files in place after import. Search queries go through OmniRoute to Keenable's
public search endpoint, which currently accepts requests without a separate
API key. Search backend errors are surfaced rather than returned as empty
successful results.

Existing installations can get the fix by re-running
`setup-claude-desktop.ps1`, importing the newly generated JSON, and applying it
with a relaunch. Check that the connector survived import before testing.
Desktop's built-in **Web search > Custom URL** requires HTTPS, so do not point
it at a plain-HTTP localhost adapter.

Use `-NoWebSearch` on Desktop setup, or `-Desktop -NoWebSearch` on bootstrap, to
omit the workaround and backend check (bootstrap skips search for both apps).
Web Fetch is separate: this fix does not
change its existing egress allowlist. See the
[official web-tools guide](https://claude.com/docs/third-party/claude-desktop/web-tools).

Existing saved Desktop configurations and managed policies are not overwritten.
If an organization already manages Desktop, use its administrator-approved
configuration rather than replacing that policy. Do not copy
`Claude-3p\configLibrary` files between users or machines: saved credentials can
be encrypted for the original Windows account.

Claude Desktop 19.28495.1 was validated on Windows with a real Opus 5.5 chat
through OmniRoute. Workspace/VM features have additional
[device requirements](https://claude.com/docs/third-party/claude-desktop/installation#system-requirements);
this script does not enable Windows virtualization features.
See the [official gateway guide](https://claude.com/docs/third-party/claude-desktop/gateway)
and [local configuration/import guide](https://claude.com/docs/third-party/claude-desktop/in-app-configuration).

Configuration regression checks (no live inference, installation, or sign-in):

```powershell
node --test .\shared\tests\configure-claude-search.test.mjs
pwsh -NoProfile -File .\windows\tests\configuration.tests.ps1
```

### Autostart management

```powershell
Start-ScheduledTask -TaskName "OmniRoute Server"                   # start now
pwsh -File .\windows\scripts\install-autostart.ps1 -Uninstall      # remove the task
```

---

## macOS

> **Note:** the macOS scripts are authored and syntax-checked but pending end-to-end
> validation on Apple hardware. Please report issues.

The macOS port uses native `bash` scripts and mirrors the Windows flow, with a few
platform differences:

- A plain `npm install -g omniroute` (assumes the public npm registry, where the
  dependency resolves — no staging/junction workaround needed).
- Autostart uses a **launchd** LaunchAgent (`~/Library/LaunchAgents/dev.omniroute.server.plist`)
  instead of a Scheduled Task.
- On **Apple Silicon (arm64)**, OmniRoute's native deps may lack arm64 binaries, so setup
  provisions a pinned, checksum-verified portable **x64 Node** (to `~/.omniroute/node-x64`)
  and runs OmniRoute under **Rosetta 2** (`arch -x86_64`). Rosetta must be installed
  (`softwareupdate --install-rosetta --agree-to-license`).

### Requirements

- macOS (Intel or Apple Silicon). On Apple Silicon, Rosetta 2 (setup prompts if missing).
- Node.js 22.22.2 or a supported Node 24+ release plus npm on `PATH`
  (`brew install node`, or nvm).
- Claude Code installed (`claude` on `PATH`).
- A GitHub Copilot subscription (connected via the OmniRoute dashboard on first run).

### Contents

| Script | Purpose |
| --- | --- |
| `macos/bootstrap.sh`                      | One command: run setup then register autostart. Start here. |
| `macos/scripts/setup-omniroute.sh`        | Install OmniRoute, route the default `claude`, start the server, connect Copilot, show the model catalog. |
| `macos/scripts/refresh-models.sh`         | Sync live Copilot models; optionally connect and verify a model. `--list-only` reads the cached catalog. |
| `macos/scripts/configure-claude-routing.sh` | Merge the OmniRoute routing `env` block into `settings.json` (idempotent; backs up to `.bak`). |
| `macos/scripts/configure-claude-search.sh` | Verify and configure user-scoped MCP web search for Claude Code. |
| `macos/scripts/ensure-x64-node.sh`        | On Apple Silicon, provision a pinned portable x64 Node under Rosetta (checksum-verified). No-op on Intel. |
| `macos/scripts/start-omniroute.sh`        | Idempotently start the server if it is not already up. |
| `macos/scripts/install-autostart.sh`      | Install/remove a launchd LaunchAgent that keeps the server running. |
| `macos/scripts/_common.sh`                | Shared logging/arch helpers sourced by the other scripts. |

### Quick start

```bash
# One command: install + route claude + start server + register autostart, then launch.
bash ./macos/bootstrap.sh
```

Or run the steps individually:

```bash
bash ./macos/scripts/setup-omniroute.sh       # install + route + start
bash ./macos/scripts/install-autostart.sh     # autostart at login (launchd)
claude                                         # launch (routed)
```

### Common options

```bash
# Bootstrap with a specific model and no interactive launch.
bash ./macos/bootstrap.sh --model github/claude-opus-5.5 --no-launch

# Bootstrap setup only, skip the launchd agent.
bash ./macos/bootstrap.sh --no-autostart

# Configure inference without the optional web-search workaround.
bash ./macos/bootstrap.sh --no-web-search

# Skip the confirmation pause before routing your default claude (unattended installs).
bash ./macos/bootstrap.sh --accept-routing-change

# Pin a different supported x64 Node version on Apple Silicon.
bash ./macos/bootstrap.sh --x64-node-version 22.22.2

# Install another OmniRoute release explicitly.
bash ./macos/bootstrap.sh --omniroute-version 3.8.55

# If API authentication is enabled, provide a dedicated inference key without
# putting it on the command line.
export OMNIROUTE_API_KEY="<your OmniRoute API key>"
bash ./macos/bootstrap.sh

# Use a non-default port everywhere.
bash ./macos/scripts/setup-omniroute.sh --port 20200
bash ./macos/scripts/install-autostart.sh --port 20200
```

### Autostart management

```bash
launchctl kickstart -k "gui/$(id -u)/dev.omniroute.server"     # start now
bash ./macos/scripts/install-autostart.sh --uninstall          # remove the agent
```

---

## Using Claude Code

```bash
claude                          # opus via OmniRoute -> Copilot
claude -p "prompt"              # headless
# In-session: run /model <id> to switch to any other connected provider.
```

Routing is written into your Claude Code `settings.json` `env` block. To revert, restore
`settings.json.bak` (or remove the OmniRoute keys from the `env` block).

### Selecting a Copilot model

The in-session `/model` **arrow-key menu** shows only Claude Code's built-in entries — it
does not enumerate the connected Copilot catalog. But you can switch to **any** discovered
Copilot model two ways:

```bash
# At launch:
claude --model github/gpt-6.1-sol -p "hello"

# Mid-session: type the full id as an argument to /model (no restart):
#   /model github/gpt-6.1-sol
```

To see the last synced list without changing the catalog or aliases:

```powershell
# Windows
pwsh -File .\windows\scripts\refresh-models.ps1 -ListOnly
```

```bash
# macOS
bash ./macos/scripts/refresh-models.sh --list-only
```

In a Claude Code session in this repo you can also just ask "list models" — the bundled
`list-models` skill runs that for you. A typed `/model` switch applies to the current
session; the OmniRoute routing default in `settings.json` applies on the next launch.

### Refreshing the model list

To fetch the live catalog from each active Copilot connection and synchronize
model availability and aliases through OmniRoute's authenticated management API:

```powershell
# Windows
pwsh -File .\windows\scripts\refresh-models.ps1
```

```bash
# macOS
bash ./macos/scripts/refresh-models.sh
```

These commands use OmniRoute's supported model-sync API; they do not edit SQLite
directly. `-ListOnly` / `--list-only` skips synchronization and reads the cached
provider catalog. A bundled fallback catalog is not treated as live availability.

To re-check inference for a particular model without changing Claude's settings:

```powershell
pwsh -File .\windows\scripts\refresh-models.ps1 -VerifyModel github/claude-opus-5.5
```

```bash
bash ./macos/scripts/refresh-models.sh --verify-model github/claude-opus-5.5
```

## Troubleshooting

- **`claude` starts but no model responds / it hangs:** the OmniRoute server is probably
  down. Run the `start-omniroute` script for your OS (or `omniroute serve`) and retry. The
  server can take up to three minutes to become healthy on a cold start while it warms
  caches and synchronizes metadata.
- **No Copilot models:** open `http://localhost:20128/dashboard/oauth` and connect GitHub
  Copilot, then re-run setup. In unattended installs, setup prints this URL and
  exits rather than waiting for keyboard input.
- **Unsupported Copilot CLI version (HTTP 466):** upgrade OmniRoute, not just Claude
  Code. Re-run bootstrap with `-OmniRouteVersion <version>` on Windows or
  `--omniroute-version <version>` on macOS using a current compatible release.
- **Deprecated or unsupported model:** run the refresh script without the list-only
  flag, then re-run bootstrap with `-Model github/<id>` or `--model github/<id>`
  from the live list. A healthy server or a bundled catalog alone does not prove a
  model can serve requests.
- **Want direct Anthropic access back:** restore `settings.json.bak` over your
  `settings.json`.
- **`better-sqlite3` / native module errors:** run `omniroute runtime repair`, or use a
  newer Node LTS.
- **(macOS, Apple Silicon) install/build errors mentioning arm64:** ensure Rosetta 2 is
  installed (`softwareupdate --install-rosetta --agree-to-license`), then re-run setup —
  it provisions and uses a portable x64 Node.
- **(Windows) `agency claude` fails with `exit code 9009`:** point Agency's
  `AGENCY_CLAUDE_PATH` at `windows\scripts\claude-mcp-shim.cmd` (keep `fix-mcp-config.ps1`
  beside it) — the shim trims blank values and auto-detects the newest `claude.exe`.

## License

MIT — see [LICENSE](LICENSE).
