#!/usr/bin/env node
// Rolls the published Atlas image out through the Coolify 4.7.13 API.
// Error messages must never contain the tokens or API response bodies.
const { appendFileSync } = require("node:fs");
const { setTimeout: delay } = require("node:timers/promises");

const COOLIFY = "https://coolify.fell-mirach.ts.net/api/v1";
const APP = "digugtifq3k3sgbtaqfxdeoa";
const IMAGE = "ghcr.io/jfranciscosousa/atlas";
const HEALTH = "https://atlas.jfranciscosousa.com/health";
const POLL_MS = 5_000;
const ROLLOUT_MS = 15 * 60_000;
const HEALTH_MS = 2 * 60_000;

async function deploy({
  env,
  fetch = globalThis.fetch,
  sleep = delay,
  now = Date.now,
  log = console.log,
}) {
  const { COOLIFY_API_TOKEN, GITHUB_TOKEN, GITHUB_REPOSITORY, RELEASE_SHA, IMAGE_DIGEST } = env;
  if (!COOLIFY_API_TOKEN) throw new Error("The COOLIFY_API_TOKEN secret is not set.");
  if (!/^[0-9a-f]{40}$/.test(RELEASE_SHA ?? "")) throw new Error("Malformed release SHA.");
  const hex = /^sha256:([0-9a-f]{64})$/.exec(IMAGE_DIGEST ?? "")?.[1];
  if (!hex) throw new Error("Missing or malformed image digest.");
  const pin = `sha256-${hex}`;

  async function request(label, url, { token, method = "GET", body } = {}) {
    let response;
    try {
      response = await fetch(url, {
        method,
        redirect: "error",
        signal: AbortSignal.timeout(30_000),
        headers: {
          accept: "application/json",
          authorization: `Bearer ${token}`,
          ...(body && { "content-type": "application/json" }),
        },
        body: body && JSON.stringify(body),
      });
    } catch {
      throw Object.assign(new Error(`${label}: no response.`), { transient: true });
    }
    if (!response.ok) {
      throw Object.assign(new Error(`${label}: HTTP ${response.status}.`), {
        transient: response.status === 429 || response.status >= 500,
      });
    }
    try {
      return await response.json();
    } catch {
      throw new Error(`${label}: the response is not JSON.`);
    }
  }
  const coolify = (label, path, options) =>
    request(label, `${COOLIFY}${path}`, { token: COOLIFY_API_TOKEN, ...options });

  async function readApp() {
    const app = await coolify("Read application", `/applications/${APP}`);
    if (app.uuid !== APP) throw new Error("Coolify returned a different application.");
    if (app.build_pack !== "dockerimage") {
      throw new Error("The Coolify application is not in Docker Image mode.");
    }
    if (app.docker_registry_image_name !== IMAGE) {
      throw new Error(`The Coolify application does not use the image ${IMAGE}.`);
    }
    return app;
  }

  async function assertPinned() {
    if ((await readApp()).docker_registry_image_tag !== pin) {
      throw new Error("The Coolify image pin does not match the published digest.");
    }
  }

  await readApp();

  const master = await request(
    "Read master",
    `https://api.github.com/repos/${GITHUB_REPOSITORY}/git/ref/heads/master`,
    { token: GITHUB_TOKEN },
  );
  if (master.object?.sha !== RELEASE_SHA) {
    log(`::notice::Skipped the deployment: ${RELEASE_SHA} is no longer master.`);
    return;
  }

  await coolify("Pin image", `/applications/${APP}`, {
    method: "PATCH",
    body: { docker_registry_image_tag: pin },
  });
  await assertPinned();

  // Never retry this POST: a lost response can still mean that Coolify queued the deployment.
  const queued = await coolify("Start deployment (check Coolify before a re-run)", "/deploy", {
    method: "POST",
    body: { uuid: APP },
  });
  const started = queued.deployments?.find((item) => item.resource_uuid === APP);
  const id = started?.deployment_uuid;
  if (typeof id !== "string" || !/^[\w-]{1,64}$/.test(id)) {
    throw new Error("Coolify returned no deployment UUID. Check Coolify before a re-run.");
  }
  // Coolify answers with the active deployment instead of a new one. That one can run an older pin.
  if (/already queued/i.test(started.message)) {
    throw new Error(`Deployment ${id} is already active. Re-run this job after it ends.`);
  }
  log(`Started deployment ${id} for commit ${RELEASE_SHA}, ${IMAGE}@${IMAGE_DIGEST}.`);

  async function until(timeout, label, check) {
    const deadline = now() + timeout;
    for (;;) {
      if (await check()) return;
      if (now() >= deadline) throw new Error(`${label} timed out (deployment ${id}).`);
      await sleep(POLL_MS);
    }
  }

  await until(ROLLOUT_MS, "The rollout", async () => {
    let status;
    try {
      ({ status } = await coolify("Read deployment", `/deployments/${id}`));
    } catch (error) {
      if (error.transient) return false;
      throw error;
    }
    if (status === "queued" || status === "in_progress") return false;
    if (status === "finished") return true;
    throw new Error(`Deployment ${id} did not finish. Read its status in Coolify.`);
  });

  await until(HEALTH_MS, "The health check", async () => {
    try {
      const response = await fetch(HEALTH, {
        redirect: "manual",
        signal: AbortSignal.timeout(10_000),
      });
      return response.status === 204;
    } catch {
      return false;
    }
  });
  await assertPinned();

  const report = `Deployed commit ${RELEASE_SHA}, digest ${IMAGE_DIGEST}, deployment ${id}.`;
  log(report);
  if (env.GITHUB_STEP_SUMMARY) appendFileSync(env.GITHUB_STEP_SUMMARY, `${report}\n`);
}

module.exports = { deploy };

if (require.main === module) {
  deploy({ env: process.env }).catch((error) => {
    console.error(`::error::${error.message}`);
    process.exitCode = 1;
  });
}
