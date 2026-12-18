"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const cors_origins_1 = require("../src/utils/cors-origins");
module.exports = [
    'strapi::errors',
    {
        name: 'strapi::security',
        config: {
            frameguard: false,
            contentSecurityPolicy: {
                useDefaults: true,
                directives: {
                    'connect-src': ["'self'", 'https:'],
                    'img-src': [
                        "'self'",
                        'data:',
                        'blob:',
                        'market-assets.strapi.io',
                        'res.cloudinary.com',
                    ],
                    'media-src': [
                        "'self'",
                        'data:',
                        'blob:',
                        'market-assets.strapi.io',
                        'res.cloudinary.com',
                    ],
                    'frame-ancestors': ["'self'", 'https://yqwebstudio.com', 'https://*.yqwebstudio.com'],
                    upgradeInsecureRequests: null,
                },
            },
        },
    },
    {
        name: 'strapi::cors',
        config: {
            headers: '*',
            origin: cors_origins_1.resolveCorsOrigins,
        },
    },
    'strapi::poweredBy',
    'strapi::logger',
    'strapi::query',
    'strapi::body',
    'strapi::session',
    'strapi::favicon',
    'strapi::public',
];
