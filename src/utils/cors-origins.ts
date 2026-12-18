export const STATIC_ALLOWED_ORIGINS: readonly string[] = [
  "http://localhost:5173",
  "http://localhost:4173",
  "http://localhost:3000",
  "http://localhost:1337",
  "https://yusufquresh1.github.io",
  "https://faizane-madina-masjid-southend.github.io",
  "https://faizanemadinasouthend.co.uk",
  "https://www.faizanemadinasouthend.co.uk",
  "https://portal.faizanemadinasouthend.co.uk",
  "https://faizane-madina-frontend.pages.dev",
];

const STATIC_ALLOWED_ORIGIN_SET = new Set<string>(STATIC_ALLOWED_ORIGINS);

// Allow single-label Cloudflare Pages preview subdomains over HTTPS only
export const CLOUDFLARE_PREVIEW_ORIGIN_REGEX =
  /^https:\/\/[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.faizane-madina-frontend\.pages\.dev$/;

export function isAllowedCorsOrigin(origin?: string | null): boolean {
  if (!origin || typeof origin !== "string") {
    return false;
  }
  return (
    STATIC_ALLOWED_ORIGIN_SET.has(origin) ||
    CLOUDFLARE_PREVIEW_ORIGIN_REGEX.test(origin)
  );
}

export interface CorsContextLike {
  get?: (header: string) => string | undefined;
}

/**
 * Strapi v5 `strapi::cors` origin resolver.
 * IMPORTANT: Always returns an array (`[]` on reject), never `null`/`undefined`,
 * because Strapi v5 `matchOrigin` treats `null`/`undefined` as wildcard `'*'`.
 */
export function resolveCorsOrigins(ctx?: CorsContextLike | null): string[] {
  const requestOrigin = ctx?.get?.("Origin");
  return isAllowedCorsOrigin(requestOrigin) ? [requestOrigin as string] : [];
}
