export interface Env {
  DB: D1Database;
  APP_ORIGIN?: string;
  SPORTSSTREAM_MANIFEST_URL?: string;
}

type UserRow = {
  id: string; email: string; username: string; display_name: string; bio: string;
  avatar_url: string; banner_url: string; visibility: string; dm_policy: string;
  hide_activity: number; online_list_hidden: number; status_mode: string;
  custom_status: string; party_banned: number; email_verified: number; created_at: string;
};

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" } });
const fail = (message: string, status = 400) => json({ error: message }, status);
const id = () => crypto.randomUUID();
const enc = new TextEncoder();
const hex = (bytes: ArrayBuffer) => [...new Uint8Array(bytes)].map(x => x.toString(16).padStart(2, "0")).join("");
const randomHex = (n = 32) => hex(crypto.getRandomValues(new Uint8Array(n)).buffer);
const digest = async (value: string) => hex(await crypto.subtle.digest("SHA-256", enc.encode(value)));
const passwordHash = async (password: string, salt: string) => {
  const key = await crypto.subtle.importKey("raw", enc.encode(password), "PBKDF2", false, ["deriveBits"]);
  return hex(await crypto.subtle.deriveBits({ name: "PBKDF2", salt: enc.encode(salt), iterations: 210000, hash: "SHA-256" }, key, 256));
};
const userView = (u: UserRow) => ({
  id: u.id, email: u.email, username: u.username, name: u.display_name,
  bio: u.bio, avatarUrl: u.avatar_url, bannerUrl: u.banner_url,
  visibility: u.visibility, dmPolicy: u.dm_policy, hideActivity: !!u.hide_activity,
  onlineListHidden: !!u.online_list_hidden, statusMode: u.status_mode,
  customStatus: u.custom_status, partyBanned: !!u.party_banned,
  verified: !!u.email_verified, created: u.created_at,
});
const bearer = (request: Request) => request.headers.get("authorization")?.replace(/^Bearer\s+/i, "") ?? "";
async function currentUser(request: Request, env: Env): Promise<UserRow | null> {
  const token = bearer(request);
  if (!token) return null;
  return (await env.DB.prepare(`SELECT u.* FROM sessions s JOIN users u ON u.id=s.user_id
    WHERE s.token_hash=? AND s.expires_at > strftime('%Y-%m-%dT%H:%M:%fZ','now')`)
    .bind(await digest(token)).first<UserRow>()) ?? null;
}
function validEmail(s: string) { return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s) && s.length <= 254; }
function validUsername(s: string) { return /^[a-z0-9_.]{3,20}$/.test(s); }
async function issueSession(env: Env, userId: string) {
  const token = randomHex(32), tokenHash = await digest(token);
  await env.DB.prepare("INSERT INTO sessions(token_hash,user_id,expires_at) VALUES(?,?,strftime('%Y-%m-%dT%H:%M:%fZ','now','+30 days'))").bind(tokenHash,userId).run();
  return token;
}
async function requireUser(request: Request, env: Env) {
  const user = await currentUser(request, env);
  return user ?? null;
}
/** Read-only proxy for MannyPlay's built-in SportsStream Stremio addon.
 * The personalized upstream manifest URL is configured as a Cloudflare Worker secret;
 * it must never be committed to this repository or returned to clients.
 */
async function sportsStreamProxy(request: Request, env: Env, path: string): Promise<Response> {
  const configured = env.SPORTSSTREAM_MANIFEST_URL?.trim();
  if (!configured) return fail("SportsStream is not configured on the server.", 503);
  if (request.method !== "GET") return fail("Method not allowed.", 405);
  if (path !== "/manifest.json" &&
      !/^\/(?:catalog|meta|stream)\/[A-Za-z0-9_.:-]+\/[A-Za-z0-9_.:%-]+\.json$/.test(path)) {
    return fail("SportsStream resource not found.", 404);
  }
  let manifest: URL;
  try {
    manifest = new URL(configured);
    if (manifest.protocol !== "https:" || !manifest.pathname.endsWith("/manifest.json")) {
      return fail("SportsStream server configuration is invalid.", 503);
    }
  } catch {
    return fail("SportsStream server configuration is invalid.", 503);
  }
  const upstream = new URL(path === "/manifest.json" ? "manifest.json" : path.slice(1), manifest);
  upstream.search = new URL(request.url).search;
  const response = await fetch(upstream.toString(), {
    headers: { "accept": "application/json", "user-agent": "MannyPlay/1.0 SportsStream proxy" },
    cf: { cacheTtl: path.startsWith("/stream/") ? 15 : 60, cacheEverything: true },
  });
  const headers = new Headers();
  headers.set("content-type", response.headers.get("content-type") ?? "application/json; charset=utf-8");
  headers.set("cache-control", path.startsWith("/stream/") ? "public, max-age=15" : "public, max-age=60");
  headers.set("x-content-type-options", "nosniff");
  return new Response(response.body, { status: response.status, headers });
}

async function handle(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url), path = url.pathname.replace(/\/+$/, "") || "/";
  const method = request.method;
  if (method === "GET" && path === "/health") return json({ ok: true, service: "MannyPlay API", version: "0.1.0" });

  if (method === "POST" && path === "/api/v1/auth/register") {
    const b: any = await request.json().catch(() => null);
    if (!b || typeof b.email !== "string" || typeof b.username !== "string" || typeof b.password !== "string") return fail("Email, username and password are required.");
    const email=b.email.trim().toLowerCase(), username=b.username.trim().toLowerCase(), password=b.password;
    if (!validEmail(email)) return fail("Enter a valid email address.");
    if (!validUsername(username)) return fail("Username must be 3–20 characters: letters, numbers, underscore or period.");
    if (password.length < 10 || password.length > 128) return fail("Password must be 10–128 characters.");
    const salt=randomHex(16), hash=await passwordHash(password,salt), uid=id();
    try {
      await env.DB.prepare("INSERT INTO users(id,email,username,display_name,password_hash,password_salt) VALUES(?,?,?,?,?,?)")
        .bind(uid,email,username,(typeof b.name==="string" && b.name.trim() ? b.name.trim().slice(0,60) : username),hash,salt).run();
    } catch { return fail("Email or username is already registered.",409); }
    const token=await issueSession(env,uid);
    const user=await env.DB.prepare("SELECT * FROM users WHERE id=?").bind(uid).first<UserRow>();
    return json({ token, record: user && userView(user) },201);
  }

  if (method === "POST" && path === "/api/v1/auth/login") {
    const b: any=await request.json().catch(()=>null);
    if (!b || typeof b.identity!=="string" || typeof b.password!=="string") return fail("Username/email and password are required.");
    const identity=b.identity.trim().toLowerCase();
    const u=await env.DB.prepare("SELECT * FROM users WHERE email=? OR username=?").bind(identity,identity).first<UserRow & {password_hash:string;password_salt:string}>();
    if (!u || await passwordHash(b.password,u.password_salt)!==u.password_hash) return fail("Invalid username/email or password.",401);
    const token=await issueSession(env,u.id);
    return json({ token, record:userView(u) });
  }

  if (path.startsWith("/api/v1/sportsstream")) {
    const resourcePath = path.slice("/api/v1/sportsstream".length) || "/manifest.json";
    return sportsStreamProxy(request, env, resourcePath);
  }

  const user=await requireUser(request,env);
  if (!user) return fail("Authentication required.",401);

  if (method==="POST" && path==="/api/v1/auth/logout") {
    await env.DB.prepare("DELETE FROM sessions WHERE token_hash=?").bind(await digest(bearer(request))).run();
    return json({ok:true});
  }
  if (method==="GET" && path==="/api/v1/me") return json({record:userView(user)});
  if (method==="PATCH" && path==="/api/v1/me") {
    const b: any=await request.json().catch(()=>null); if (!b || typeof b!=="object") return fail("Invalid profile.");
    const allowed=new Set(["name","bio","avatarUrl","bannerUrl","visibility","dmPolicy","hideActivity","onlineListHidden","statusMode","customStatus"]);
    const keys=Object.keys(b); if (keys.some(k=>!allowed.has(k))) return fail("Unsupported profile field.");
    const values: Record<string,unknown>={name:"display_name",bio:"bio",avatarUrl:"avatar_url",bannerUrl:"banner_url",visibility:"visibility",dmPolicy:"dm_policy",hideActivity:"hide_activity",onlineListHidden:"online_list_hidden",statusMode:"status_mode",customStatus:"custom_status"};
    const sets:string[]=[]; const args:unknown[]=[];
    for(const k of keys){
      const v=b[k];
      if(["name","bio","avatarUrl","bannerUrl","customStatus"].includes(k) && typeof v!=="string") return fail("Profile text fields must be strings.");
      if(typeof v==="string" && v.length>(k==="bio"?500:k==="name"?60:2048)) return fail("Profile field is too long.");
      if(["hideActivity","onlineListHidden"].includes(k) && typeof v!=="boolean") return fail("Profile privacy fields must be boolean.");
      if(k==="visibility" && !["public","private"].includes(v)) return fail("Invalid profile visibility.");
      if(k==="dmPolicy" && !["everyone","friends","nobody"].includes(v)) return fail("Invalid message privacy setting.");
      if(k==="statusMode" && !["online","idle","dnd","invisible"].includes(v)) return fail("Invalid status mode.");
      sets.push(values[k]+"=?"); args.push(typeof v==="boolean" ? (v?1:0) : v);
    }
    if(sets.length){sets.push("updated_at=strftime('%Y-%m-%dT%H:%M:%fZ','now')"); await env.DB.prepare("UPDATE users SET "+sets.join(",")+" WHERE id=?").bind(...args,user.id).run();}
    const fresh=await env.DB.prepare("SELECT * FROM users WHERE id=?").bind(user.id).first<UserRow>();
    return json({record:fresh && userView(fresh)});
  }

  if (method==="GET" && path==="/api/v1/users/search") {
    const q=(url.searchParams.get("q")??"").trim().toLowerCase();
    if(q.length<2) return json({items:[]});
    const rows=await env.DB.prepare("SELECT id,username,display_name,bio,avatar_url,visibility FROM users WHERE (username LIKE ? OR display_name LIKE ?) AND id<>? LIMIT 20")
      .bind("%"+q+"%","%"+q+"%",user.id).all();
    return json({items:rows.results});
  }

  if (method==="POST" && path==="/api/v1/friends/requests") {
    const b: any=await request.json().catch(()=>null), target=String(b?.userId??"");
    if(!target || target===user.id) return fail("Choose another user.");
    const other=await env.DB.prepare("SELECT id,visibility FROM users WHERE id=?").bind(target).first<any>();
    if(!other) return fail("User not found.",404);
    if(other.visibility==="private") return fail("This profile is not accepting friend requests.",403);
    const [low,high]=[user.id,target].sort();
    const existing=await env.DB.prepare("SELECT 1 FROM friendships WHERE user_low=? AND user_high=?").bind(low,high).first();
    if(existing) return fail("You are already friends.",409);
    await env.DB.prepare("INSERT INTO friend_requests(id,sender_id,receiver_id) VALUES(?,?,?) ON CONFLICT(sender_id,receiver_id) DO UPDATE SET status='pending',created_at=strftime('%Y-%m-%dT%H:%M:%fZ','now')")
      .bind(id(),user.id,target).run();
    return json({ok:true},201);
  }
  if (method==="GET" && path==="/api/v1/friends") {
    const rows=await env.DB.prepare(`SELECT u.id,u.username,u.display_name,u.avatar_url FROM friendships f
      JOIN users u ON u.id=CASE WHEN f.user_low=? THEN f.user_high ELSE f.user_low END
      WHERE f.user_low=? OR f.user_high=? ORDER BY u.username`).bind(user.id,user.id,user.id).all();
    const requests=await env.DB.prepare(`SELECT r.id,r.sender_id,r.receiver_id,r.created_at,u.username,u.display_name
      FROM friend_requests r JOIN users u ON u.id=r.sender_id WHERE r.receiver_id=? AND r.status='pending'`).bind(user.id).all();
    return json({items:rows.results,requests:requests.results});
  }
  const acceptMatch=path.match(/^\/api\/v1\/friends\/requests\/([\w-]+)\/accept$/);
  if(method==="POST" && acceptMatch){
    const req=await env.DB.prepare("SELECT * FROM friend_requests WHERE id=? AND receiver_id=? AND status='pending'").bind(acceptMatch[1],user.id).first<any>();
    if(!req) return fail("Friend request not found.",404);
    const [low,high]=[req.sender_id,req.receiver_id].sort();
    await env.DB.batch([
      env.DB.prepare("INSERT OR IGNORE INTO friendships(user_low,user_high) VALUES(?,?)").bind(low,high),
      env.DB.prepare("UPDATE friend_requests SET status='accepted' WHERE id=?").bind(req.id)
    ]);
    return json({ok:true});
  }

  if(method==="GET" && path==="/api/v1/messages"){
    const other=url.searchParams.get("userId"); if(!other) return fail("userId is required.");
    const friend=await env.DB.prepare("SELECT 1 FROM friendships WHERE user_low=? AND user_high=?").bind(...[user.id,other].sort()).first();
    if(!friend) return fail("Direct messages are available to friends only.",403);
    await env.DB.prepare("DELETE FROM direct_messages WHERE expires_at < strftime('%Y-%m-%dT%H:%M:%fZ','now')").run();
    const rows=await env.DB.prepare(`SELECT id,sender_id,receiver_id,body,created_at FROM direct_messages
      WHERE (sender_id=? AND receiver_id=?) OR (sender_id=? AND receiver_id=?) ORDER BY created_at DESC LIMIT 100`)
      .bind(user.id,other,other,user.id).all();
    return json({items:rows.results.reverse()});
  }
  if(method==="POST" && path==="/api/v1/messages"){
    const b: any=await request.json().catch(()=>null), other=String(b?.userId??""), body=typeof b?.body==="string"?b.body.trim():"";
    if(!other || !body || body.length>4000) return fail("A recipient and message (up to 4,000 characters) are required.");
    const friend=await env.DB.prepare("SELECT 1 FROM friendships WHERE user_low=? AND user_high=?").bind(...[user.id,other].sort()).first();
    const recipient=await env.DB.prepare("SELECT dm_policy FROM users WHERE id=?").bind(other).first<any>();
    if(!friend || !recipient || recipient.dm_policy==="nobody") return fail("This user cannot receive your message.",403);
    await env.DB.prepare("INSERT INTO direct_messages(id,sender_id,receiver_id,body,expires_at) VALUES(?,?,?,?,strftime('%Y-%m-%dT%H:%M:%fZ','now','+1 day'))")
      .bind(id(),user.id,other,body).run();
    return json({ok:true},201);
  }

  if(method==="POST" && path==="/api/v1/rooms"){
    const b: any=await request.json().catch(()=>null), name=typeof b?.name==="string"?b.name.trim():"";
    if(!name || name.length>80) return fail("Room name must be 1–80 characters.");
    const rid=id();
    await env.DB.batch([
      env.DB.prepare("INSERT INTO rooms(id,owner_id,name,topic,is_private) VALUES(?,?,?,?,?)").bind(rid,user.id,name,String(b.topic??"").slice(0,200),b.private?1:0),
      env.DB.prepare("INSERT INTO room_members(room_id,user_id) VALUES(?,?)").bind(rid,user.id)
    ]);
    return json({id:rid,name,ownerId:user.id},201);
  }
  if(method==="GET" && path==="/api/v1/rooms"){
    const rows=await env.DB.prepare(`SELECT r.id,r.name,r.topic,r.is_private,r.owner_id,r.created_at,
      (SELECT COUNT(*) FROM room_members m WHERE m.room_id=r.id) member_count
      FROM rooms r JOIN room_members mine ON mine.room_id=r.id AND mine.user_id=?
      ORDER BY r.created_at DESC`).bind(user.id).all();
    return json({items:rows.results});
  }
  const roomMatch=path.match(/^\/api\/v1\/rooms\/([\w-]+)(?:\/(join|leave|messages))?$/);
  if(roomMatch){
    const rid=roomMatch[1], action=roomMatch[2];
    const room=await env.DB.prepare("SELECT * FROM rooms WHERE id=?").bind(rid).first<any>();
    if(!room) return fail("Room not found.",404);
    if(action==="join" && method==="POST"){
      if(room.is_private && room.owner_id!==user.id) return fail("This is a private room.",403);
      await env.DB.prepare("INSERT OR IGNORE INTO room_members(room_id,user_id) VALUES(?,?)").bind(rid,user.id).run();
      return json({ok:true});
    }
    const member=await env.DB.prepare("SELECT 1 FROM room_members WHERE room_id=? AND user_id=?").bind(rid,user.id).first();
    if(!member) return fail("Join this room first.",403);
    if(action==="leave" && method==="POST"){
      await env.DB.prepare("DELETE FROM room_members WHERE room_id=? AND user_id=?").bind(rid,user.id).run();
      if(room.owner_id===user.id){
        const next=await env.DB.prepare("SELECT user_id FROM room_members WHERE room_id=? ORDER BY joined_at LIMIT 1").bind(rid).first<any>();
        if(next) await env.DB.prepare("UPDATE rooms SET owner_id=? WHERE id=?").bind(next.user_id,rid).run();
        else await env.DB.prepare("DELETE FROM rooms WHERE id=?").bind(rid).run();
      }
      return json({ok:true});
    }
    if(action==="messages" && method==="GET"){
      const rows=await env.DB.prepare("SELECT id,sender_id,body,created_at FROM room_messages WHERE room_id=? ORDER BY created_at DESC LIMIT 100").bind(rid).all();
      return json({items:rows.results.reverse()});
    }
    if(action==="messages" && method==="POST"){
      const b: any=await request.json().catch(()=>null), body=typeof b?.body==="string"?b.body.trim():"";
      if(!body || body.length>4000) return fail("Message must be 1–4,000 characters.");
      await env.DB.prepare("INSERT INTO room_messages(id,room_id,sender_id,body) VALUES(?,?,?,?)").bind(id(),rid,user.id,body).run();
      return json({ok:true},201);
    }
  }

  if(method==="GET" && path==="/api/v1/sync/items"){
    const rows=await env.DB.prepare("SELECT id,kind,item_key,data_json,updated_ms,deleted FROM user_items WHERE user_id=?").bind(user.id).all();
    return json({items:rows.results});
  }
  if(method==="PUT" && path==="/api/v1/sync/items"){
    const b: any=await request.json().catch(()=>null);
    if(!Array.isArray(b?.items) || b.items.length>100) return fail("Provide up to 100 sync items.");
    const statements=[];
    for(const item of b.items){
      if(typeof item.kind!=="string" || typeof item.key!=="string" || typeof item.updatedMs!=="number") return fail("Invalid sync item.");
      const data=JSON.stringify(item.data??{});
      if(data.length>100000) return fail("Sync item is too large.");
      statements.push(env.DB.prepare(`INSERT INTO user_items(id,user_id,kind,item_key,data_json,updated_ms,deleted)
        VALUES(?,?,?,?,?,?,?) ON CONFLICT(user_id,kind,item_key) DO UPDATE SET
        data_json=excluded.data_json,updated_ms=excluded.updated_ms,deleted=excluded.deleted
        WHERE excluded.updated_ms >= user_items.updated_ms`).bind(id(),user.id,item.kind,item.key,data,item.updatedMs,item.deleted?1:0));
    }
    if(statements.length) await env.DB.batch(statements);
    return json({ok:true});
  }
  return fail("Not found.",404);
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const origin=request.headers.get("Origin");
    const allowed=env.APP_ORIGIN??"";
    if(request.method==="OPTIONS"){
      return new Response(null,{status:204,headers:{
        "access-control-allow-origin":origin===allowed?allowed:"",
        "access-control-allow-methods":"GET,POST,PATCH,PUT,OPTIONS",
        "access-control-allow-headers":"authorization,content-type",
        "access-control-max-age":"86400",
        "vary":"Origin"
      }});
    }
    try {
      const response=await handle(request,env);
      const headers=new Headers(response.headers);
      if(origin && origin===allowed) headers.set("access-control-allow-origin",allowed);
      headers.set("vary","Origin");
      return new Response(response.body,{status:response.status,headers});
    } catch (error) {
      console.error("MannyPlay API error",error);
      return fail("The server could not complete the request.",500);
    }
  }
};
