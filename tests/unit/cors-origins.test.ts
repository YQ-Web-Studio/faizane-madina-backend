import { describe, it, expect } from "vitest";
import { createRequire } from "node:module";
import path from "node:path";
import {
  STATIC_ALLOWED_ORIGINS,
  isAllowedCorsOrigin,
  resolveCorsOrigins,
} from "../../src/utils/cors-origins";

const require = createRequire(import.meta.url);
const strapiCorsPath = path.resolve(
  import.meta.dirname,
  "../../node_modules/@strapi/core/dist/middlewares/cors.js"
);
const { matchOrigin } = require(strapiCorsPath) as {
  matchOrigin: (
    requestOrigin: string,
    configuredOrigin: unknown,
    ctx: unknown
  ) => Promise<string>;
};

describe("CORS Preview Origins", () => {
  describe("isAllowedCorsOrigin", () => {
    it.each(STATIC_ALLOWED_ORIGINS)("allows static origin %s", (origin) => {
      expect(isAllowedCorsOrigin(origin)).toBe(true);
    });

    it.each([
      "https://e910ec1b.faizane-madina-frontend.pages.dev",
      "https://feat-fmms-4-redesign-announc.faizane-madina-frontend.pages.dev",
      "https://a.faizane-madina-frontend.pages.dev",
    ])("allows valid Cloudflare Pages preview origin %s", (origin) => {
      expect(isAllowedCorsOrigin(origin)).toBe(true);
    });

    it.each([
      ["http://e910ec1b.faizane-madina-frontend.pages.dev", "non-HTTPS"],
      [
        "https://a.b.faizane-madina-frontend.pages.dev",
        "multi-level subdomain",
      ],
      [
        "https://faizane-madina-frontend.pages.dev.evil.com",
        "suffix spoof",
      ],
      [
        "https://evil-faizane-madina-frontend.pages.dev",
        "prefix spoof",
      ],
      [
        "https://-bad.faizane-madina-frontend.pages.dev",
        "leading hyphen label",
      ],
      [
        "https://bad-.faizane-madina-frontend.pages.dev",
        "trailing hyphen label",
      ],
      ["https://evil.com", "unrelated domain"],
      ["https://pages.dev", "bare pages.dev"],
      ["", "empty string"],
      [null, "null"],
      [undefined, "undefined"],
    ])("rejects disallowed origin %s (%s)", (origin) => {
      expect(isAllowedCorsOrigin(origin as string | null | undefined)).toBe(
        false
      );
    });
  });

  describe("resolveCorsOrigins + Strapi matchOrigin integration", () => {
    it("returns [origin] and matches allowed static origins", async () => {
      const origin = "https://faizanemadinasouthend.co.uk";
      const ctx = { get: (header: string) => (header === "Origin" ? origin : undefined) };

      expect(resolveCorsOrigins(ctx)).toEqual([origin]);
      await expect(matchOrigin(origin, resolveCorsOrigins, ctx)).resolves.toBe(
        origin
      );
    });

    it("returns [origin] and matches valid Cloudflare Pages preview origins", async () => {
      const origin =
        "https://feat-fmms-4-redesign-announc.faizane-madina-frontend.pages.dev";
      const ctx = { get: (header: string) => (header === "Origin" ? origin : undefined) };

      expect(resolveCorsOrigins(ctx)).toEqual([origin]);
      await expect(matchOrigin(origin, resolveCorsOrigins, ctx)).resolves.toBe(
        origin
      );
    });

    it("returns [] (never null/undefined) and blocks disallowed origins without wildcard fallback", async () => {
      const origin = "https://evil.com";
      const ctx = { get: (header: string) => (header === "Origin" ? origin : undefined) };

      expect(resolveCorsOrigins(ctx)).toEqual([]);
      await expect(matchOrigin(origin, resolveCorsOrigins, ctx)).resolves.toBe(
        ""
      );
    });

    it("config/middlewares.ts configures strapi::cors with resolveCorsOrigins and no deprecated enabled flag", async () => {
      const mod = (await import("../../config/middlewares")) as {
        default?: Array<{ name?: string; config?: Record<string, unknown> }>;
      } & Array<{ name?: string; config?: Record<string, unknown> }>;
      const middlewares = Array.isArray(mod.default) ? mod.default : mod;
      const corsEntry = middlewares.find((m) => m?.name === "strapi::cors");

      expect(corsEntry).toBeDefined();
      expect(corsEntry?.config?.origin).toBe(resolveCorsOrigins);
      expect(corsEntry?.config).not.toHaveProperty("enabled");
    });
  });
});
