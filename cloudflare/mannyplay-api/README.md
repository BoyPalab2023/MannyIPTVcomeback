# MannyPlay Cloudflare API

This is the first-party Cloudflare Workers + D1 backend foundation for MannyPlay.

## What is included

- D1 schema for users, opaque sessions, friend requests/friendships, direct messages, rooms, room membership, room messages, and synchronized user items.
- Worker routes for registration, login, logout, current profile, profile updates, user search, friend requests/acceptance, friend lists, friend DMs, room creation/join/leave/messages, and account sync records.
- Passwords are PBKDF2-SHA-256 hashed with per-user random salts. Session tokens are random opaque values; only SHA-256 token hashes are stored.
- DMs expire after 24 hours.

## Provision

1. Create a D1 database named `mannyplay`.
2. Replace `database_id` in `wrangler.toml` with the ID returned by Wrangler.
3. Set `APP_ORIGIN` to the exact app/web origin you intend to allow.
4. Apply migrations: `npx wrangler d1 migrations apply mannyplay --remote`.
5. Deploy: `npx wrangler deploy`.
6. Check `GET /health`.

Do not commit account credentials, API tokens, signing keys, or production secrets.

## Important integration status

This Worker is an API foundation, not yet a drop-in PocketBase replacement. The current Flutter client uses PocketBase collection APIs, realtime subscriptions, and custom `/api/vyse/*` routes. The app must be migrated to the MannyPlay REST API (or a fully tested compatibility layer) before enabling this server in a production build.

Not yet implemented: email verification and delivery, password reset/change flows, abuse throttling and moderation administration, realtime WebSocket delivery, Party voice token issuance, LiveKit integration, room watch-state synchronization, account deletion workflow, and production observability/backups. Private rooms currently require the owner to add members through a future invite flow. Do not expose this API publicly for real user accounts until these controls and end-to-end tests are completed.

Cloudflare Worker/D1 limits and pricing should be checked against the account plan before production use.
