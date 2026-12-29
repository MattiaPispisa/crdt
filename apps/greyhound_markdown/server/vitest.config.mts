// `.mts`: the plugin is an ES module only, and the package is not.
import { cloudflareTest } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

export default defineConfig({
  test: { include: ["test_worker/**/*.test.ts"] },
  plugins: [
    cloudflareTest({
      wrangler: { configPath: "./wrangler.jsonc" },
      // For `exports` of `cloudflare:workers` in the tests. On by default only
      // from a later `compatibility_date` than the one of the Worker.
      miniflare: { compatibilityFlags: ["enable_ctx_exports"] },
    }),
  ],
});
