import { expect, test } from "vitest";
import { createRequire } from "node:module";
import { readFileSync } from "node:fs";

const require = createRequire(import.meta.url);

// A BlockNote upgrade can rename a variable, and the override then fails without an error.
test("BlockNote still reads every variable that styles.css overrides", () => {
  const app = readFileSync(new URL("../styles.css", import.meta.url), "utf8");
  const blocknote = readFileSync(
    require.resolve("@blocknote/shadcn/style.css"),
    "utf8"
  );
  const overrides = [...app.matchAll(/(--bn-[\w-]+)\s*:/g)].map(
    match => match[1]
  );

  expect(overrides).not.toHaveLength(0);
  for (const name of overrides) expect(blocknote).toContain(`var(${name})`);
});
