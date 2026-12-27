import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import test from "node:test";

const script = fileURLToPath(new URL("../configure-claude-search.mjs", import.meta.url));
const preload = `
import fs from "node:fs";
import cp from "node:child_process";
import { syncBuiltinESMExports } from "node:module";
import { join } from "node:path";
globalThis.fetch = async () => ({
  ok: true, json: async () => ({results: [{url: "https://example.com"}]})
});
cp.spawnSync = (command, args) => {
  if (command !== "claude" || !Array.isArray(args)) throw Error("Expected argument-array CLI invocation");
  const path = join(process.env.CLAUDE_CONFIG_DIR, ".claude.json");
  const config = JSON.parse(fs.readFileSync(path, "utf8"));
  if (args[1] === "add-json") config.mcpServers[args[4]] = JSON.parse(args[5]);
  else delete config.mcpServers[args[4]];
  fs.writeFileSync(path, JSON.stringify(config));
  return {status: 0};
};
syncBuiltinESMExports();
`;

test("search repair removes conflicting allow, preserves settings and servers, and is idempotent", async () => {
  const root = await mkdtemp(join(tmpdir(), "claude-search-test-"));
  try {
    const settingsPath = join(root, "settings.json");
    const userPath = join(root, ".claude.json");
    const original = {
      env: { ANTHROPIC_BASE_URL: "http://localhost:20128", EXTRA: "preserved" },
      hooks: { Stop: [] },
      permissions: { allow: ["WebSearch", "Read"], deny: ["Write"], defaultMode: "default" },
    };
    const user = { mcpServers: { unrelated: { type: "http", url: "https://example.com/mcp" } } };
    await writeFile(settingsPath, JSON.stringify(original));
    await writeFile(userPath, JSON.stringify(user));
    const run = () => spawnSync(process.execPath, [
      "--import", "data:text/javascript," + encodeURIComponent(preload), script, settingsPath, join(root, "install"),
    ], { env: { ...process.env, CLAUDE_CONFIG_DIR: root }, encoding: "utf8" });
    const first = run();
    assert.equal(first.status, 0, first.stderr);
    const settings = JSON.parse(await readFile(settingsPath, "utf8"));
    assert.deepEqual(settings.env, original.env);
    assert.deepEqual(settings.hooks, original.hooks);
    assert.deepEqual(settings.permissions, {
      allow: ["Read", "mcp__OmniRouteWebSearch__web_search"],
      deny: ["Write", "WebSearch"], defaultMode: "default",
    });
    const saved = JSON.parse(await readFile(userPath, "utf8"));
    assert.deepEqual(saved.mcpServers.unrelated, user.mcpServers.unrelated);
    assert.deepEqual(saved.mcpServers.OmniRouteWebSearch.args, [join(root, "install", "omniroute-search-mcp.mjs"), settingsPath]);
    const bytes = await readFile(settingsPath, "utf8");
    const second = run();
    assert.equal(second.status, 0, second.stderr);
    assert.equal(await readFile(settingsPath, "utf8"), bytes);
    assert.deepEqual(JSON.parse(await readFile(settingsPath + ".bak", "utf8")), original);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});
