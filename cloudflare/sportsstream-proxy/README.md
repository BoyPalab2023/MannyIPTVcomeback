# MannyPlay SportsStream proxy

A small, standalone Cloudflare Worker that exposes the configured SportsStream Stremio addon
without shipping its personalized manifest URL in MannyPlay's public source or client binary.

## Deploy

From this directory:

1. Install dependencies: `npm install`.
2. Authenticate Wrangler with the Cloudflare account that owns the Worker.
3. Add the private upstream URL as a Worker secret:

   ```sh
   npx wrangler secret put SPORTSSTREAM_MANIFEST_URL
   ```

   Paste the personalized SportsStream `manifest.json` URL at the hidden terminal prompt.
   Do not commit it to Git, put it in a build argument, or share it in logs.
4. Deploy:

   ```sh
   npx wrangler deploy
   ```

5. Verify `https://<deployed-worker-host>/manifest.json` returns the SportsStream manifest.

The deployed Worker host becomes MannyPlay's built-in SportsStream manifest endpoint. The app
will not ask users to install the addon or enter a URL. This Worker forwards only read-only
Stremio `manifest`, `catalog`, `meta`, and `stream` resources; it is not a general URL proxy.

## Security notes

The upstream configuration stays in a Cloudflare Worker secret and is never returned to clients.
The proxy is intentionally public so every MannyPlay install can read the same configured
sports catalog. Stream URLs returned by SportsStream are still visible to the client, as required
for playback. Review the upstream provider's terms and usage limits before distributing the app.
