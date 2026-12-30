export interface Env {
  SPORTS_STATE: KVNamespace;
  FCM_SERVICE_ACCOUNT_JSON: string;
  MANNYPLAY_PUSH_ADMIN_TOKEN: string;
  API_NINJAS_KEY?: string;
}

type Team = { displayName?: string; shortDisplayName?: string; abbreviation?: string };
type Competitor = { homeAway?: string; team?: Team; score?: string };
type Event = {
  id: string;
  name?: string;
  date: string;
  status?: { type?: { state?: string; completed?: boolean; shortDetail?: string; detail?: string } };
  competitions?: Array<{ competitors?: Competitor[] }>;
};
type StoredState = {
  state: string;
  score: string;
  upcomingSent?: boolean;
  liveSent?: boolean;
  finalSent?: boolean;
};

const leagues = [
  { path: "basketball/nba", slug: "nba", name: "NBA" },
  { path: "baseball/mlb", slug: "mlb", name: "MLB" },
  { path: "soccer/eng.1", slug: "soccer", name: "Soccer" },
  { path: "soccer/esp.1", slug: "soccer", name: "Soccer" },
  { path: "soccer/ger.1", slug: "soccer", name: "Soccer" },
  { path: "soccer/ita.1", slug: "soccer", name: "Soccer" },
  { path: "soccer/fra.1", slug: "soccer", name: "Soccer" },
  { path: "soccer/usa.1", slug: "soccer", name: "Soccer" },
  { path: "soccer/uefa.champions", slug: "soccer", name: "Soccer" },
  { path: "football/nfl", slug: "nfl", name: "NFL" },
  { path: "football/college-football", slug: "nfl", name: "College Football" },
  { path: "hockey/nhl", slug: "nhl", name: "NHL" },
  { path: "mma/ufc", slug: "mma", name: "MMA" },
  { path: "racing/f1", slug: "motorsport", name: "Motorsport" },
] as const;

let cachedToken: string | undefined;
let cachedTokenExpiry = 0;

const base64url = (value: string | Uint8Array): string => {
  const bytes = typeof value === "string" ? new TextEncoder().encode(value) : value;
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
};

async function accessToken(env: Env): Promise<string> {
  if (cachedToken && Date.now() < cachedTokenExpiry - 60_000) return cachedToken;
  const account = JSON.parse(env.FCM_SERVICE_ACCOUNT_JSON) as {
    client_email: string; private_key: string; project_id: string;
  };
  const now = Math.floor(Date.now() / 1000);
  const head = base64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = base64url(JSON.stringify({
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const unsigned = `${head}.${claim}`;
  const pem = account.private_key.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  const keyBytes = Uint8Array.from(atob(pem), c => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    "pkcs8", keyBytes, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"],
  );
  const signature = new Uint8Array(await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned),
  ));
  const assertion = `${unsigned}.${base64url(signature)}`;
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!response.ok) throw new Error(`FCM OAuth failed: HTTP ${response.status}`);
  const token = await response.json() as { access_token: string; expires_in: number };
  cachedToken = token.access_token;
  cachedTokenExpiry = Date.now() + token.expires_in * 1000;
  return cachedToken;
}

async function sendTopic(env: Env, topic: string, title: string, body: string, gameId?: string, kind = 'sports'): Promise<void> {
  const account = JSON.parse(env.FCM_SERVICE_ACCOUNT_JSON) as { project_id: string };
  const token = await accessToken(env);
  const data: Record<string, string> = { title, body, kind };
  if (gameId) data.matchId = gameId;
  const response = await fetch(`https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`, {
    method: "POST",
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: JSON.stringify({ message: { topic, notification: { title, body }, data, android: { priority: "high" } } }),
  });
  if (!response.ok) {
    const detail = await response.text();
    throw new Error(`FCM send failed for ${topic}: HTTP ${response.status} ${detail.slice(0, 300)}`);
  }
}

function matchup(event: Event): { name: string; score: string; detail: string } {
  const comp = event.competitions?.[0];
  const teams = comp?.competitors ?? [];
  const home = teams.find(t => t.homeAway === "home") ?? teams[0];
  const away = teams.find(t => t.homeAway === "away") ?? teams[1];
  const homeName = home?.team?.shortDisplayName ?? home?.team?.abbreviation ?? home?.team?.displayName ?? "";
  const awayName = away?.team?.shortDisplayName ?? away?.team?.abbreviation ?? away?.team?.displayName ?? "";
  const homeScore = home?.score ?? "-";
  const awayScore = away?.score ?? "-";
  const name = homeName && awayName ? `${homeName} vs ${awayName}` : (event.name ?? "Sports event");
  return { name, score: `${homeScore}-${awayScore}`, detail: `${name} · ${homeScore}-${awayScore}` };
}

async function processLeague(env: Env, league: typeof leagues[number], date: string): Promise<void> {
  // ESPN's Site scoreboard API currently rejects date ranges with HTTP 400.
  // Request one calendar date per call and merge dates at the scheduler level.
  const url = `https://site.api.espn.com/apis/site/v2/sports/${league.path}/scoreboard?dates=${date}`;
  const response = await fetch(url, { headers: { accept: "application/json" } });
  if (!response.ok) {
    const detail = (await response.text()).slice(0, 300);
    throw new Error(`ESPN ${league.path} (${date}): HTTP ${response.status} ${detail}`);
  }
  const json = await response.json() as { events?: Event[] };
  for (const event of json.events ?? []) {
    if (!event.id || !event.date) continue;
    const status = event.status?.type;
    const state = status?.state ?? "unknown";
    const { detail, score } = matchup(event);
    const key = `event:${event.id}`;
    const previous = await env.SPORTS_STATE.get<StoredState>(key, "json");
    const current: StoredState = {
      state,
      score,
      upcomingSent: previous?.upcomingSent ?? false,
      liveSent: previous?.liveSent ?? false,
      finalSent: previous?.finalSent ?? false,
    };
    const start = new Date(event.date).getTime();
    const minutesUntil = (start - Date.now()) / 60_000;

    if (state === "pre" && minutesUntil > 0 && minutesUntil <= 15 && !current.upcomingSent) {
      await sendTopic(env, `mannyplay-sports-${league.slug}-upcoming`, `${league.name} starting soon`, detail, event.id);
      current.upcomingSent = true;
    }
    if (state === "in" && !current.liveSent) {
      await sendTopic(env, `mannyplay-sports-${league.slug}-live`, `${league.name} LIVE NOW`, detail, event.id);
      current.liveSent = true;
    }
    if (state === "in" && previous && previous.state === "in" && previous.score !== score) {
      await sendTopic(env, `mannyplay-sports-${league.slug}-scores`, `${league.name} score update`, detail, event.id);
    }
    if (status?.completed && previous?.state === "in" && !current.finalSent) {
      await sendTopic(env, `mannyplay-sports-${league.slug}-scores`, `${league.name} FINAL`, detail, event.id);
      current.finalSent = true;
    }
    await env.SPORTS_STATE.put(key, JSON.stringify(current), { expirationTtl: 4 * 24 * 60 * 60 });
  }
}

async function checkScores(env: Env): Promise<void> {
  const now = new Date();
  const today = now.toISOString().slice(0, 10).replace(/-/g, "");
  const tomorrowDate = new Date(now.getTime() + 24 * 60 * 60 * 1000);
  const tomorrow = tomorrowDate.toISOString().slice(0, 10).replace(/-/g, "");
  const dates = [today, tomorrow];
  const jobs = leagues.flatMap(league => dates.map(date => processLeague(env, league, date)));
  const results = await Promise.allSettled(jobs);
  const errors = results.filter((r): r is PromiseRejectedResult => r.status === "rejected");
  if (errors.length) throw new Error(errors.map(e => String(e.reason)).join("; ").slice(0, 1500));
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/health") {
      return Response.json({ ok: true, service: "mannyplay-notifications" });
    }
    // Public read-only NBA schedule proxy. The API key stays in this Worker secret.
    if (request.method === "GET" && url.pathname === "/nba/schedule") {
      if (!env.API_NINJAS_KEY) {
        return Response.json({ ok: false, error: "NBA schedule provider is not configured" }, { status: 503 });
      }
      const date = url.searchParams.get("date") ?? "";
      if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || Number.isNaN(Date.parse(date + "T12:00:00Z"))) {
        return Response.json({ ok: false, error: "date must be YYYY-MM-DD" }, { status: 400 });
      }
      const cacheKey = "api-ninjas:nba:" + date;
      try {
        const cached = await env.SPORTS_STATE.get(cacheKey);
        if (cached) return new Response(cached, { headers: { "content-type": "application/json; charset=utf-8", "cache-control": "public, max-age=300", "access-control-allow-origin": "*" } });
        const upstream = await fetch("https://api.api-ninjas.com/v1/basketballgames?league=nba&date=" + date, {
          headers: { "X-Api-Key": env.API_NINJAS_KEY, "Accept": "application/json" },
        });
        if (!upstream.ok) {
          const detail = (await upstream.text()).slice(0, 300);
          return Response.json({ ok: false, error: "API Ninjas returned HTTP " + upstream.status, detail }, { status: upstream.status === 429 ? 429 : 502, headers: { "access-control-allow-origin": "*" } });
        }
        const games = await upstream.json();
        if (!Array.isArray(games)) return Response.json({ ok: false, error: "Unexpected NBA schedule response" }, { status: 502 });
        const payload = JSON.stringify({ date, games });
        await env.SPORTS_STATE.put(cacheKey, payload, { expirationTtl: 4 * 60 * 60 });
        return new Response(payload, { headers: { "content-type": "application/json; charset=utf-8", "cache-control": "public, max-age=300", "access-control-allow-origin": "*" } });
      } catch (error) {
        return Response.json({ ok: false, error: "NBA schedule provider unavailable", detail: String(error).slice(0, 250) }, { status: 502, headers: { "access-control-allow-origin": "*" } });
      }
    }
    if (request.method === "POST" && url.pathname === "/announce") {
      const auth = request.headers.get("authorization");
      if (!env.MANNYPLAY_PUSH_ADMIN_TOKEN || auth !== `Bearer ${env.MANNYPLAY_PUSH_ADMIN_TOKEN}`) {
        return new Response("Unauthorized", { status: 401 });
      }
      let input: { title?: string; body?: string };
      try { input = await request.json() as { title?: string; body?: string }; }
      catch { return new Response("Invalid JSON", { status: 400 }); }
      const title = input.title?.trim();
      const body = input.body?.trim();
      if (!title || !body || title.length > 120 || body.length > 500) {
        return new Response("title and body are required (title <= 120 chars, body <= 500 chars)", { status: 400 });
      }
      try {
        await sendTopic(env, "mannyplay-announcements", title, body, undefined, "announcement");
        return Response.json({ ok: true, topic: "mannyplay-announcements" });
      } catch (error) {
        return Response.json({ ok: false, error: String(error) }, { status: 502 });
      }
    }
    return new Response("Not found", { status: 404 });
  },
  async scheduled(_controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
    ctx.waitUntil(checkScores(env));
  },
};
