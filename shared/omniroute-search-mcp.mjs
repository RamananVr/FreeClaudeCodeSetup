import { readFile } from "node:fs/promises";
import { createInterface } from "node:readline";

if (!process.argv[2]) throw new Error("Provide the OmniRoute gateway profile path.");
const profile = JSON.parse((await readFile(process.argv[2], "utf8")).replace(/^\uFEFF/, ""));
const gateway = new URL(profile.inferenceGatewayBaseUrl || profile.env?.ANTHROPIC_BASE_URL);
if (!["http:", "https:"].includes(gateway.protocol) ||
    !["localhost", "127.0.0.1", "[::1]"].includes(gateway.hostname)) {
  throw new Error("The search connector requires a loopback HTTP(S) OmniRoute gateway.");
}
const endpoint = new URL("/v1/search", gateway);
const key = profile.inferenceGatewayApiKey || profile.env?.ANTHROPIC_AUTH_TOKEN || "omniroute-no-auth";
const tools = [{
  name: "web_search",
  description: "Search the public web for current information. Returns source titles, URLs, and snippets to cite.",
  inputSchema: {
    type: "object",
    properties: {
      query: { type: "string", minLength: 1, maxLength: 4096 },
      max_results: { type: "integer", minimum: 1, maximum: 10, default: 5 },
    },
    required: ["query"],
    additionalProperties: false,
  },
}];

function send(id, result, error) {
  process.stdout.write(JSON.stringify({ jsonrpc: "2.0", id, ...(error ? { error } : { result }) }) + "\n");
}

async function handle(request) {
  if (!Object.hasOwn(request, "id")) return;
  switch (request.method) {
    case "initialize":
      send(request.id, {
        protocolVersion: ["2024-11-05", "2025-03-26", "2025-06-18"].includes(request.params?.protocolVersion)
          ? request.params.protocolVersion : "2024-11-05",
        capabilities: { tools: { listChanged: false } },
        serverInfo: { name: "omniroute-web-search", version: "1.0.0" },
      });
      return;
    case "ping":
      send(request.id, {});
      return;
    case "tools/list":
      send(request.id, { tools });
      return;
    case "tools/call": {
      const args = request.params?.arguments;
      if (request.params?.name !== "web_search" ||
          typeof args?.query !== "string" || !args.query.trim() || args.query.length > 4096 ||
          (args.max_results !== undefined &&
            (!Number.isInteger(args.max_results) || args.max_results < 1 || args.max_results > 10))) {
        send(request.id, null, { code: -32602, message: "Expected web_search with query and optional max_results (1-10)" });
        return;
      }
      try {
        const upstream = await fetch(endpoint, {
          method: "POST",
          headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}`, "x-api-key": key },
          body: JSON.stringify({ query: args.query, provider: "keenable-search", max_results: args.max_results ?? 5 }),
          signal: AbortSignal.timeout(12000),
        });
        if (!upstream.ok) throw new Error(`OmniRoute search returned HTTP ${upstream.status}`);
        const result = await upstream.json();
        if (!Array.isArray(result.results)) throw new Error("OmniRoute returned no search result array");
        const results = result.results
          .filter((entry) => entry && typeof entry.url === "string" && /^https?:\/\//i.test(entry.url))
          .slice(0, args.max_results ?? 5)
          .map((entry) => ({
            title: typeof entry.title === "string" ? entry.title : entry.url,
            url: entry.url,
            snippet: typeof entry.snippet === "string" ? entry.snippet.slice(0, 600) : "",
          }));
        console.error(`${new Date().toISOString()} web search completed: ${results.length} results`);
        send(request.id, { content: [{ type: "text", text: JSON.stringify({ results }) }] });
      } catch (error) {
        console.error(`${new Date().toISOString()} web search failed: ${error.message}`);
        send(request.id, { isError: true, content: [{ type: "text", text: "Web search failed: " + error.message }] });
      }
      return;
    }
    default:
      send(request.id, null, { code: -32601, message: "Method not found" });
  }
}

const lines = createInterface({ input: process.stdin, crlfDelay: Infinity });
for await (const line of lines) {
  let request;
  try {
    request = JSON.parse(line);
  } catch {
    send(null, null, { code: -32700, message: "Invalid JSON" });
    continue;
  }
  if (!request || typeof request !== "object" || Array.isArray(request) ||
      request.jsonrpc !== "2.0" || typeof request.method !== "string") {
    send(null, null, { code: -32600, message: "Invalid JSON-RPC request" });
    continue;
  }
  await handle(request);
}
