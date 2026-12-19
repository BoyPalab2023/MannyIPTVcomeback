export interface Env {
  SPORTSSTREAM_MANIFEST_URL: string;
}

const jsonError = (message: string, status: number) =>
  new Response(JSON.stringify({ error: message }), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "access-control-allow-origin": "*",
      "access-control-allow-methods": "GET, OPTIONS",
      "access-control-allow-headers": "content-type",
      "x-content-type-options": "nosniff",
    },
  });

const resourcePathIsAllowed = (path: string) =>
  path === "/manifest.json" ||
  /^\/(?:catalog|meta|stream)\/[A-Za-z0-9_.:-]+\/[A-Za-z0-9_.:%-]+\.json$/.test(path);

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    const cors = {
      "access-control-allow-origin": "*",
      "access-control-allow-methods": "GET, OPTIONS",
      "access-control-allow-headers": "content-type",
      "access-control-max-age": "86400",
      "x-content-type-options": "nosniff",
      "cache-control": "no-store",
      "referrer-policy": "no-referrer",
    };

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: cors });
    }

    if (request.method !== "GET") {
      return jsonError("Method not allowed.", 405);
    }

    const path = url.pathname.replace(/\/+$/, "") || "/";

    if (!resourcePathIsAllowed(path)) {
      return jsonError("SportsStream resource not found.", 404);
    }

    let manifest: URL;

    try {
      manifest = new URL(env.SPORTSSTREAM_MANIFEST_URL);

      if (
        manifest.protocol !== "https:" ||
        !manifest.pathname.endsWith("/manifest.json")
      ) {
        return jsonError("SportsStream server configuration is invalid.", 503);
      }
    } catch {
      return jsonError("SportsStream server configuration is missing or invalid.", 503);
    }

    const destination =
      path === "/manifest.json"
        ? manifest
        : new URL(path.slice(1), manifest);

    destination.search = url.search;

    cors["cache-control"] = "no-store";

    return new Response(null, {
      status: 302,
      headers: {
        ...cors,
        "location": destination.toString(),
      },
    });
  },
};
