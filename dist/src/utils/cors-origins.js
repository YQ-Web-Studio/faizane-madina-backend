"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.resolveCorsOrigins = exports.isAllowedCorsOrigin = exports.CLOUDFLARE_PREVIEW_ORIGIN_REGEX = exports.STATIC_ALLOWED_ORIGINS = void 0;
exports.STATIC_ALLOWED_ORIGINS = [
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
const STATIC_ALLOWED_ORIGIN_SET = new Set(exports.STATIC_ALLOWED_ORIGINS);
// Allow single-label Cloudflare Pages preview subdomains over HTTPS only
exports.CLOUDFLARE_PREVIEW_ORIGIN_REGEX = /^https:\/\/[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.faizane-madina-frontend\.pages\.dev$/;
function isAllowedCorsOrigin(origin) {
    if (!origin || typeof origin !== "string") {
        return false;
    }
    return (STATIC_ALLOWED_ORIGIN_SET.has(origin) ||
        exports.CLOUDFLARE_PREVIEW_ORIGIN_REGEX.test(origin));
}
exports.isAllowedCorsOrigin = isAllowedCorsOrigin;
/**
 * Strapi v5 `strapi::cors` origin resolver.
 * IMPORTANT: Always returns an array (`[]` on reject), never `null`/`undefined`,
 * because Strapi v5 `matchOrigin` treats `null`/`undefined` as wildcard `'*'`.
 */
function resolveCorsOrigins(ctx) {
    var _a;
    const requestOrigin = (_a = ctx === null || ctx === void 0 ? void 0 : ctx.get) === null || _a === void 0 ? void 0 : _a.call(ctx, "Origin");
    return isAllowedCorsOrigin(requestOrigin) ? [requestOrigin] : [];
}
exports.resolveCorsOrigins = resolveCorsOrigins;
