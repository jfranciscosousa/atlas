const assert = require("node:assert/strict");
const test = require("node:test");
const { deploy } = require("./coolify-deploy.cjs");

const APP = "digugtifq3k3sgbtaqfxdeoa";
const SHA = "a".repeat(40);
const DIGEST = `sha256:${"b".repeat(64)}`;
const PIN = `sha256-${"b".repeat(64)}`;

async function run({
  env = {},
  app = {},
  master = SHA,
  queued = { message: "Application atlas deployment queued.", deployment_uuid: "dep1" },
  statuses = ["queued", "in_progress", "finished"],
  health = 204,
  postFails = false,
  patchIgnored = false,
} = {}) {
  const calls = [];
  const logs = [];
  let tag = "old";
  let time = 0;
  const fetch = async (url, { method = "GET", body } = {}) => {
    const path = url.replace("https://coolify.fell-mirach.ts.net/api/v1", "");
    calls.push({ method, path, body: body && JSON.parse(body) });
    if (url.startsWith("https://api.github.com/")) return Response.json({ object: { sha: master } });
    if (url.endsWith("/health")) return new Response(null, { status: health });
    if (method === "PATCH") {
      if (!patchIgnored) tag = JSON.parse(body).docker_registry_image_tag;
      return Response.json({ uuid: APP });
    }
    if (method === "POST") {
      if (postFails) throw new Error("socket closed with secret-token");
      return Response.json({ deployments: [{ resource_uuid: APP, ...queued }] });
    }
    if (path.startsWith("/deployments/")) {
      const status = statuses.length > 1 ? statuses.shift() : statuses[0];
      if (status === 503) return new Response("secret-body", { status });
      return Response.json({ status, logs: "secret-body" });
    }
    return Response.json({
      uuid: APP,
      build_pack: "dockerimage",
      docker_registry_image_name: "ghcr.io/jfranciscosousa/atlas",
      docker_registry_image_tag: tag,
      ...app,
    });
  };
  let error;
  await deploy({
    env: {
      COOLIFY_API_TOKEN: "secret-token",
      GITHUB_TOKEN: "github-token",
      GITHUB_REPOSITORY: "jfranciscosousa/atlas",
      RELEASE_SHA: SHA,
      IMAGE_DIGEST: DIGEST,
      ...env,
    },
    fetch,
    sleep: async (ms) => {
      time += ms;
    },
    now: () => time,
    log: (line) => logs.push(line),
  }).catch((caught) => {
    error = caught.message;
  });
  assert.doesNotMatch([...logs, error].join("\n"), /secret-/);
  const writes = calls.filter((call) => call.method !== "GET");
  return { calls, writes, logs, error };
}

test("pins the published digest, then deploys and verifies it", async () => {
  const { calls, writes, logs, error } = await run({ statuses: ["queued", 503, "finished"] });
  assert.equal(error, undefined);
  assert.deepEqual(writes, [
    { method: "PATCH", path: `/applications/${APP}`, body: { docker_registry_image_tag: PIN } },
    { method: "POST", path: "/deploy", body: { uuid: APP } },
  ]);
  assert.ok(calls.some((call) => call.path.endsWith("/health")));
  assert.ok(logs.at(-1).includes(SHA) && logs.at(-1).includes(DIGEST) && logs.at(-1).includes("dep1"));
});

test("changes nothing when the release is unsafe to deploy", async () => {
  for (const digest of [undefined, "latest", `sha256:${"b".repeat(63)}`]) {
    const { calls, error } = await run({ env: { IMAGE_DIGEST: digest } });
    assert.match(error, /digest/);
    assert.equal(calls.length, 0);
  }
  for (const app of [{ build_pack: "dockercompose" }, { docker_registry_image_name: "nginx" }]) {
    const { writes, error } = await run({ app });
    assert.ok(error);
    assert.deepEqual(writes, []);
  }
  const stale = await run({ master: "c".repeat(40) });
  assert.equal(stale.error, undefined);
  assert.deepEqual(stale.writes, []);
});

test("does not deploy when Coolify did not store the pin", async () => {
  const { writes, error } = await run({ patchIgnored: true });
  assert.match(error, /pin/);
  assert.deepEqual(writes.map((call) => call.method), ["PATCH"]);
});

test("fails without a retry when the deployment request is ambiguous", async () => {
  for (const options of [
    { postFails: true },
    { queued: { message: "Unauthorized to deploy this application." } },
    { queued: { message: "Deployment already queued for this commit.", deployment_uuid: "old" } },
  ]) {
    const { writes, error } = await run(options);
    assert.ok(error);
    assert.equal(writes.filter((call) => call.method === "POST").length, 1);
  }
});

test("fails unless the rollout finishes and the app is healthy", async () => {
  assert.match((await run({ statuses: ["failed"] })).error, /did not finish/);
  assert.match((await run({ statuses: ["in_progress"] })).error, /rollout timed out/);
  assert.match((await run({ health: 200 })).error, /health check timed out/);
});
