import { constants } from "node:fs";
import { copyFile, mkdir, readFile, realpath, rename, rm, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { isDeepStrictEqual } from "node:util";

const name = "OmniRouteWebSearch";
const configDir = process.env.CLAUDE_CONFIG_DIR || join(homedir(), ".claude");
const settingsPath = resolve(process.argv[2] || join(configDir, "settings.json"));
const installDir = resolve(process.argv[3] || join(homedir(), ".omniroute"));
const userConfigPath = join(process.env.CLAUDE_CONFIG_DIR || homedir(), ".claude.json");
const installedScript = join(installDir, "omniroute-search-mcp.mjs");

async function readObject(path, optional = false) {
  let raw;
  try { raw = await readFile(path, "utf8"); }
  catch (error) {
    if (optional && error.code === "ENOENT") return {};
    throw error;
  }
  let value;
  try { value = JSON.parse(raw.replace(/^\uFEFF/, "")); }
  catch { throw new Error(`Invalid JSON in ${path}; refusing to overwrite it.`); }
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error(`Expected a JSON object in ${path}; refusing to overwrite it.`);
  }
  return value;
}

async function backupOnce(path) {
  try { await copyFile(path, path + ".bak", constants.COPYFILE_EXCL); }
  catch (error) {
    if (error.code !== "EEXIST" && error.code !== "ENOENT") throw error;
  }
}

function register(action, config) {
  // Only fixed commands enter the shell; paths and server options travel as stdin JSON.
  const command = action === "add"
    ? "claude mcp add-json --scope user OmniRouteWebSearch -"
    : "claude mcp remove --scope user OmniRouteWebSearch";
  const result = spawnSync(command, {
    shell: true, input: config ? JSON.stringify(config) : undefined,
    encoding: "utf8", windowsHide: true, timeout: 30000,
  });
  if (result.error || result.status !== 0) {
    throw new Error(`Claude MCP ${action} failed${result.status === null ? "" : ` (exit ${result.status})`}. Ensure Claude Code is installed and its user configuration is writable.`);
  }
}

function searchPermissions(value) {
  const permissions = value ?? {};
  if (!permissions || typeof permissions !== "object" || Array.isArray(permissions) ||
      ["allow", "deny"].some((key) => permissions[key] !== undefined &&
        (!Array.isArray(permissions[key]) || permissions[key].some((rule) => typeof rule !== "string")))) {
    throw new Error("Invalid permissions in Claude settings; refusing to overwrite them.");
  }
  return {
    ...permissions,
    allow: [...new Set([...(permissions.allow || []), "mcp__OmniRouteWebSearch__web_search"])],
    deny: [...new Set([...(permissions.deny || []), "WebSearch"])],
  };
}

const settings = await readObject(settingsPath);
const settingsWritePath = await realpath(settingsPath);
const userConfig = await readObject(userConfigPath, true);
const settingsChanged = !isDeepStrictEqual(settings.permissions, searchPermissions(settings.permissions));
if (userConfig.mcpServers !== undefined &&
    (!userConfig.mcpServers || typeof userConfig.mcpServers !== "object" || Array.isArray(userConfig.mcpServers))) {
  throw new Error("Invalid mcpServers in Claude user configuration; refusing to overwrite them.");
}
const previous = userConfig.mcpServers?.[name];
if (previous !== undefined && (!previous || typeof previous !== "object" || Array.isArray(previous))) {
  throw new Error("Invalid OmniRouteWebSearch entry; refusing to overwrite it.");
}
if (previous && previous.type !== undefined && previous.type !== "stdio") {
  throw new Error("OmniRouteWebSearch already names a non-stdio server. Rename it before running setup.");
}
if (settingsPath === installedScript) throw new Error("Settings path must not overwrite the search connector.");
const gateway = new URL(settings.env?.ANTHROPIC_BASE_URL);
if (!["http:", "https:"].includes(gateway.protocol) ||
    !["localhost", "127.0.0.1", "[::1]"].includes(gateway.hostname)) {
  throw new Error("Configure Claude routing to a loopback OmniRoute gateway before setting up search.");
}
const key = settings.env?.ANTHROPIC_AUTH_TOKEN || "omniroute-no-auth";
console.log("[*] Verifying the keyless web-search backend through OmniRoute...");
const response = await fetch(new URL("/v1/search", gateway), {
  method: "POST",
  headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}`, "x-api-key": key },
  body: JSON.stringify({ query: "NASA Artemis news", provider: "keenable-search", max_results: 1 }),
  signal: AbortSignal.timeout(20000),
});
if (!response.ok) throw new Error(`Search verification failed (HTTP ${response.status}); configuration was not changed.`);
const search = await response.json();
if (!Array.isArray(search.results) || !search.results.some((entry) => entry && /^https?:\/\//i.test(entry.url))) {
  throw new Error("Search verification returned no source URLs; configuration was not changed.");
}

await mkdir(installDir, { recursive: true });
const source = fileURLToPath(new URL("omniroute-search-mcp.mjs", import.meta.url));
if (source !== installedScript) await copyFile(source, installedScript);
const desired = { ...previous, type: "stdio", command: process.execPath, args: [installedScript, settingsPath] };
const registrationChanged = !isDeepStrictEqual(previous, desired);
if (registrationChanged) await backupOnce(userConfigPath);
if (settingsChanged || registrationChanged) await backupOnce(settingsPath);
let removed = false;
let added = false;
const temporary = settingsWritePath + `.search-${process.pid}.tmp`;
try {
  if (registrationChanged) {
    if (previous) { register("remove"); removed = true; }
    register("add", desired);
    added = true;
    const saved = await readObject(userConfigPath);
    if (!isDeepStrictEqual(saved.mcpServers?.[name], desired)) {
      throw new Error("Claude did not persist the expected user-scoped search connector.");
    }
  }
  // Claude's configuration commands can migrate preferences into settings.json.
  const latest = await readObject(settingsPath);
  const updatedPermissions = searchPermissions(latest.permissions);
  if (!isDeepStrictEqual(latest.permissions, updatedPermissions)) {
    await mkdir(dirname(settingsPath), { recursive: true });
    await writeFile(temporary, JSON.stringify({ ...latest, permissions: updatedPermissions }, null, 2) + "\n", { flag: "wx", mode: 0o600 });
    await rename(temporary, settingsWritePath);
  }
} catch (error) {
  try {
    if (added) register("remove");
    if (removed) register("add", previous);
  } catch (rollbackError) {
    throw new AggregateError([error, rollbackError], "Search setup failed and the prior MCP registration could not be restored. See the user configuration backup.");
  }
  throw error;
} finally {
  await rm(temporary, { force: true });
}
console.log("[+] Claude Code web search configured as user-scoped OmniRouteWebSearch.");
console.log("[+] Existing routing and unrelated MCP servers/settings were preserved. Start a new Claude session to use search.");
