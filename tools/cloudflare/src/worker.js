// Serves the web build (release/web) out of an R2 bucket.
// The big files (index.wasm 40 MB, vdata.zip 250 MB) are over the 25 MB limit of
// Workers static assets, so everything lives in R2 and this Worker hands it out.
// Login is done by Cloudflare Access in front of the workers.dev address. As a second lock this Worker
// serves nothing unless the request carries a valid Access token (Cf-Access-Jwt-Assertion, RS256, signed by
// the team's keys, audience = ACCESS_AUD). With ACCESS_TEAM_DOMAIN / ACCESS_AUD unset (wrangler.jsonc vars)
// every request gets 403, so the site is never public, not even before Access is switched on.

const LOCKED = "Veloscape: this site is private (sign-in not set up yet).";
let certs = null;   // {team, keys: {kid: CryptoKey}, at}

function b64url(s) {
  s = s.replace(/-/g, "+").replace(/_/g, "/");
  while (s.length % 4) s += "=";
  const bin = atob(s);
  const u = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i);
  return u;
}

async function teamKeys(team, fresh) {
  if (!fresh && certs && certs.team === team && Date.now() - certs.at < 3600e3) return certs.keys;
  const r = await fetch(`https://${team}/cdn-cgi/access/certs`);
  if (!r.ok) throw new Error(`Access certs: HTTP ${r.status}`);
  const keys = {};
  for (const k of (await r.json()).keys || []) {
    if (k.kty !== "RSA") continue;
    keys[k.kid] = await crypto.subtle.importKey("jwk", k, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
  }
  certs = { team, keys, at: Date.now() };
  return keys;
}

// true when the request has passed Cloudflare Access for this app
async function signedIn(request, env) {
  const team = env.ACCESS_TEAM_DOMAIN, aud = env.ACCESS_AUD;
  if (!team || !aud) return false;
  // Access adds the header; the CF_Authorization cookie holds the same signed token (fallback)
  let tok = request.headers.get("Cf-Access-Jwt-Assertion");
  if (!tok) {
    const m = (request.headers.get("Cookie") || "").match(/(?:^|;\s*)CF_Authorization=([^;]+)/);
    tok = m ? m[1] : null;
  }
  if (!tok) return false;
  const parts = tok.split(".");
  if (parts.length !== 3) return false;
  let head, body;
  try {
    head = JSON.parse(new TextDecoder().decode(b64url(parts[0])));
    body = JSON.parse(new TextDecoder().decode(b64url(parts[1])));
  } catch (e) {
    return false;
  }
  if (head.alg !== "RS256") return false;
  let key = (await teamKeys(team, false))[head.kid];
  if (!key) key = (await teamKeys(team, true))[head.kid];   // keys rotate
  if (!key) return false;
  const ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, b64url(parts[2]),
    new TextEncoder().encode(parts[0] + "." + parts[1]));
  if (!ok) return false;
  const now = Date.now() / 1000;
  if (typeof body.exp !== "number" || body.exp < now - 60) return false;
  if (typeof body.nbf === "number" && body.nbf > now + 60) return false;
  if (body.iss && body.iss !== `https://${team}`) return false;
  const auds = Array.isArray(body.aud) ? body.aud : [body.aud];
  return auds.includes(aud);
}

const TYPES = {
  html: "text/html; charset=utf-8",
  js: "text/javascript; charset=utf-8",
  json: "application/json; charset=utf-8",
  wasm: "application/wasm",
  pck: "application/octet-stream",
  zip: "application/zip",
  png: "image/png",
  ico: "image/x-icon",
  svg: "image/svg+xml",
  css: "text/css; charset=utf-8",
};

function baseHeaders(key, obj) {
  const h = new Headers();
  const ext = key.includes(".") ? key.split(".").pop().toLowerCase() : "";
  h.set("Content-Type", TYPES[ext] || "application/octet-stream");
  h.set("ETag", obj.httpEtag);
  h.set("Accept-Ranges", "bytes");
  h.set("Last-Modified", obj.uploaded.toUTCString());
  // same as tools/serve_web.py
  h.set("Cross-Origin-Opener-Policy", "same-origin");
  h.set("Cross-Origin-Embedder-Policy", "require-corp");
  h.set("Cross-Origin-Resource-Policy", "same-origin");
  // the small files change with every build; the data pack is named by its version in vdata.json
  h.set("Cache-Control", ext === "zip" || ext === "wasm" ? "private, max-age=3600" : "no-cache");
  return h;
}

export default {
  async fetch(request, env) {
    let allowed = false;
    try {
      allowed = await signedIn(request, env);
    } catch (e) {
      allowed = false;
    }
    if (!allowed) {
      return new Response(LOCKED, { status: 403, headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" } });
    }
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method not allowed", { status: 405, headers: { Allow: "GET, HEAD" } });
    }
    const url = new URL(request.url);
    let key = decodeURIComponent(url.pathname).replace(/^\/+/, "");
    if (key === "" || key.endsWith("/")) key += "index.html";
    if (key.includes("..")) return new Response("Not found", { status: 404 });

    if (request.method === "HEAD") {
      const head = await env.BUCKET.head(key);
      if (!head) return new Response(null, { status: 404 });
      const h = baseHeaders(key, head);
      h.set("Content-Length", String(head.size));
      return new Response(null, { status: 200, headers: h });
    }

    const obj = await env.BUCKET.get(key, { range: request.headers, onlyIf: request.headers });
    if (!obj) return new Response("Not found", { status: 404 });
    const h = baseHeaders(key, obj);
    if (!("body" in obj)) return new Response(null, { status: 304, headers: h });

    const r = obj.range;
    const whole = !r || (r.offset === 0 && (r.length === undefined || r.length === obj.size) && r.suffix === undefined);
    if (whole || !request.headers.has("Range")) {
      h.set("Content-Length", String(obj.size));
      return new Response(obj.body, { status: 200, headers: h });
    }
    let start, length;
    if (r.suffix !== undefined) {
      length = Math.min(r.suffix, obj.size);
      start = obj.size - length;
    } else {
      start = r.offset || 0;
      length = r.length !== undefined ? r.length : obj.size - start;
    }
    h.set("Content-Range", `bytes ${start}-${start + length - 1}/${obj.size}`);
    h.set("Content-Length", String(length));
    return new Response(obj.body, { status: 206, headers: h });
  },
};
