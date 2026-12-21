# MannyPlay Notifications Worker

Delivers sports event notifications by minute and sends MannyPlay announcements through Firebase Cloud Messaging (FCM). The client app subscribes to topic names emitted here.

## Required setup

1. In Firebase Console, register the Android application using MannyPlay's Android application ID and download its `google-services.json`. Put it in `android/app/google-services.json` (do not commit credentials if you prefer to keep it private; use the GitHub Actions secret workflow instead).
2. Create a Firebase service account with permission to send FCM messages. Store the full service-account JSON in the Cloudflare Worker secret `FCM_SERVICE_ACCOUNT_JSON`; do not put it in Git or the app.
3. Create a Cloudflare KV namespace and replace `REPLACE_WITH_KV_NAMESPACE_ID` in `wrangler.toml`.
4. Set a long random admin token as a Worker secret `MANNYPLAY_PUSH_ADMIN_TOKEN`.
5. Deploy this Worker from this folder.

## Deploy commands

```sh
npm install
npx wrangler kv namespace create SPORTS_STATE
# Copy the returned namespace ID into wrangler.toml
npx wrangler secret put FCM_SERVICE_ACCOUNT_JSON
npx wrangler secret put MANNYPLAY_PUSH_ADMIN_TOKEN
npm run typecheck
npx wrangler deploy
```

## Send an announcement

Use the Worker URL with an authorized bearer token:

```sh
curl -X POST https://<worker-host>/announce \
  -H "Authorization: Bearer <MANNYPLAY_PUSH_ADMIN_TOKEN>" \
  -H "Content-Type: application/json" \
  -d '{"title":"MannyPlay update","body":"A new app update is available."}'
```

The request token is only a server-side secret. Never embed it in MannyPlay.

## FCM topics

- `mannyplay-announcements`
- `mannyplay-sports-<league>-live`
- `mannyplay-sports-<league>-upcoming`
- `mannyplay-sports-<league>-scores`

League slugs are `nba`, `mlb`, `soccer`, `nfl`, `nhl`, `mma`, and `motorsport`. ESPN scoreboard data is polled on a one-minute cron; Cloudflare may defer scheduled execution. FCM delivery itself is free, but ESPN data usage and Worker resource limits should be monitored.
