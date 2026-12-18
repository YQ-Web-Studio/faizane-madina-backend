"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const media_deletion_guard_1 = require("./utils/media-deletion-guard");
exports.default = {
    /**
     * An asynchronous register function that runs before
     * your application is initialized.
     *
     * This gives you an opportunity to extend code.
     */
    // @ts-ignore
    register({ strapi }) {
        // This is the new code from the GitHub fix
        // It forces the socket to be treated as encrypted for proxy setups
        strapi.server.use(async (ctx, next) => {
            var _a;
            if ((_a = ctx.req) === null || _a === void 0 ? void 0 : _a.socket) {
                // @ts-ignore
                (ctx.req.socket).encrypted = true;
            }
            await next();
        });
    },
    /**
     * An asynchronous bootstrap function that runs before
     * your application gets started.
     *
     * This gives you an opportunity to set up your data model,
     * run jobs, or perform some special logic.
     */
    bootstrap({ strapi }) {
        // FMMS-2: Guard against accidental deletion of media assets linked to active content
        // Primary guard: runs before the upload provider deletes the binary/formats.
        (0, media_deletion_guard_1.guardUploadServiceRemoval)(strapi.plugin('upload').service('upload'), strapi.db.connection);
        // Secondary guard: database-level protection for any delete path that bypasses
        // the upload service. Single deletes resolve one target record (`findOne`) to
        // match Strapi's `delete` behavior; bulk deletes resolve all matching records.
        const resolveSingleMatchingFileId = async (where) => {
            const row = await strapi.db
                .query('plugin::upload.file')
                .findOne({ where, select: ['id'] });
            return row ? [row.id] : [];
        };
        const resolveMatchingFileIds = async (where) => {
            const rows = await strapi.db
                .query('plugin::upload.file')
                .findMany({ where, select: ['id'] });
            return rows.map((row) => row.id);
        };
        strapi.db.lifecycles.subscribe({
            models: ['plugin::upload.file'],
            async beforeDelete(event) {
                var _a;
                await (0, media_deletion_guard_1.guardMediaDeletion)(strapi.db.connection, (_a = event.params) === null || _a === void 0 ? void 0 : _a.where, resolveSingleMatchingFileId);
            },
            async beforeDeleteMany(event) {
                var _a;
                await (0, media_deletion_guard_1.guardMediaDeletion)(strapi.db.connection, (_a = event.params) === null || _a === void 0 ? void 0 : _a.where, resolveMatchingFileIds, { isBulk: true });
            },
        });
    },
};
