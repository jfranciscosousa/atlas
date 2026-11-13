import { defineConfig } from "vitest/config";
import { fileURLToPath } from "node:url";

// Kept apart from vite.config.ts so tests do not load the TanStack Start, React, and Tailwind plugins.
export default defineConfig({
  resolve: { alias: { "@": fileURLToPath(new URL("./src", import.meta.url)) } },
  test: {
    include: ["src/lib/*.test.ts"],
    environment: "node",
    // node:test restored t.mock spies when each test ended; this keeps that behavior.
    restoreMocks: true,
  },
});
