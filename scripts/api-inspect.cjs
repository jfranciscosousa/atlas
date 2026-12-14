const { readFileSync } = require("node:fs");
const { join } = require("node:path");

const read = file => readFileSync(join(__dirname, "../packages/api-client/src", file), "utf8");
const rpc = read("ash_rpc.ts");
const schemas = read("ash_types.ts");

// AshTypescript groups each action's types immediately before its function.
function inspectAction(name) {
  const type = name[0].toUpperCase() + name.slice(1);
  const signature = `export async function ${name}`;
  const start = rpc.search(new RegExp(`^export type (?:Infer)?${type}(?:Input|Fields|Result)\\b`, "m"));
  const end = rpc.indexOf(" {\n  const payload", start);
  const contract = rpc.slice(start, end);
  if (start < 0 || end < 0 || !contract.includes(signature)) {
    throw new Error(`Cannot read the generated contract for ${name}`);
  }
  const schema = contract.match(/UnifiedFieldSelection<(\w+)>/)?.[1];
  if (!schema) return contract;
  const definition = schemas.match(new RegExp(`^export type ${schema} = \\{[^]*?^\\};`, "m"));
  if (!definition) throw new Error(`Missing generated schema: ${schema}`);
  return `${contract}\n\n${definition[0]}`;
}

const actions = [...rpc.matchAll(/^export async function (\w+)[<(]/gm)]
  .map(match => match[1])
  .filter(name => name !== "executeActionRpcRequest");

if (require.main === module) {
  const name = process.argv[2];
  if (!actions.includes(name)) {
    console.error(`Usage: pnpm api:inspect <action>\n${actions.join(" ")}`);
    process.exitCode = 1;
  } else {
    console.log(inspectAction(name));
  }
}

module.exports = { actions, inspectAction };
