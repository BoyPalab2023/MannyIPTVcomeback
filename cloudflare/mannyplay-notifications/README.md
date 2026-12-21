# MannyPlay Notifications Worker

Delivers sports event notifications by minute and sends MannyPlay announcements through Firebase Cloud Messaging (FCM). The client app subscribes to topic names emitted here.

## Required setup

1. In Firebase Console, register the Android phone app ID `com.mannyplay.app` and TV app ID `com.mannyplay.app.tv` (both in the same Firebase project if using both), then download the project's `google-services.json`. For local builds, place it at `android/app/google-services.json`. For GitHub Actions builds, save the raw JSON file contents as the repository secret `GOOGLE_SERVICES_JSON`; the Android workflow injects it only during the build. Do not commit this file.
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
