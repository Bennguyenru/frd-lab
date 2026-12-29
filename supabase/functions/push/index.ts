// FRD Lab Hub: sends notifications to phones and browsers (Web Push, RFC 8291 and RFC 8292).
// Deploy in Supabase: Edge Functions > Deploy a new function > Via editor > name it "push" > paste this file,
// then turn off "Verify JWT with legacy secret" (the function checks callers itself). Run notifications.sql first.
// It makes its own signing keys on first use and keeps them in push_config, which nobody can read from the site.
import { createClient } from "npm:@supabase/supabase-js@2";

const SUBJECT = "https://bennguyenru.github.io/frd-lab/"; // who is sending, required by the push services
const HOSTS = /^(fcm\.googleapis\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)*push\.services\.mozilla\.com|([a-z0-9-]+\.)*notify\.windows\.com)$/;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

// Works with both the legacy service_role key and the newer secret keys.
function serviceKey(): string | undefined {
  const one = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY");
  if (one) return one;
  const many = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (!many) return undefined;
  try {
    const o = JSON.parse(many);
    return typeof o === "string" ? o : (o.default ?? Object.values(o)[0]) as string;
  } catch {
    return many.split(",")[0].trim();
  }
}

/* ---- Web Push ---- */
const enc = new TextEncoder();
const b64 = (a: ArrayBuffer | Uint8Array) =>
  btoa(String.fromCharCode(...new Uint8Array(a as ArrayBuffer))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const unb64 = (s: string) => Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
const cat = (...p: Uint8Array[]) => {
  const out = new Uint8Array(p.reduce((n, x) => n + x.length, 0));
  let i = 0;
  for (const x of p) { out.set(x, i); i += x.length; }
  return out;
};
async function hkdf(salt: BufferSource, ikm: BufferSource, info: BufferSource, bytes: number) {
  const k = await crypto.subtle.importKey("raw", ikm, "HKDF", false, ["deriveBits"]);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt, info }, k, bytes * 8));
}
async function encrypt(p256dh: string, auth: string, text: string) {
  const theirs = unb64(p256dh), secret = unb64(auth), salt = crypto.getRandomValues(new Uint8Array(16));
  const me = await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]) as CryptoKeyPair;
  const mine = new Uint8Array(await crypto.subtle.exportKey("raw", me.publicKey));
  const pub = await crypto.subtle.importKey("raw", theirs, { name: "ECDH", namedCurve: "P-256" }, false, []);
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: "ECDH", public: pub }, me.privateKey, 256));
  const ikm = await hkdf(secret, shared, cat(enc.encode("WebPush: info\0"), theirs, mine), 32);
  const cek = await hkdf(salt, ikm, enc.encode("Content-Encoding: aes128gcm\0"), 16);
  const nonce = await hkdf(salt, ikm, enc.encode("Content-Encoding: nonce\0"), 12);
  const key = await crypto.subtle.importKey("raw", cek, "AES-GCM", false, ["encrypt"]);
  const data = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce }, key, cat(enc.encode(text), new Uint8Array([2]))));
  return cat(salt, new Uint8Array([0, 0, 16, 0, mine.length]), mine, data);
}
async function vapid(cfg: { public_key: string; private_jwk: JsonWebKey }, endpoint: string) {
  const key = await crypto.subtle.importKey("jwk", cfg.private_jwk, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const part = (o: unknown) => b64(enc.encode(JSON.stringify(o)));
  const body = part({ typ: "JWT", alg: "ES256" }) + "." +
    part({ aud: new URL(endpoint).origin, exp: Math.floor(Date.now() / 1000) + 12 * 3600, sub: SUBJECT });
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, enc.encode(body));
  return `vapid t=${body}.${b64(sig)}, k=${cfg.public_key}`;
}

type Row = { id: string; title: string; body: string; url: string; kind: string; endpoint: string; p256dh: string; auth: string };
// deno-lint-ignore no-explicit-any
type Db = any;

/** Returns "ok", "gone" (the device unsubscribed) or "retry". */
async function send(cfg: { public_key: string; private_jwk: JsonWebKey }, r: Row): Promise<"ok" | "gone" | "retry" | "bad"> {
  const u = new URL(r.endpoint);
  if (u.protocol !== "https:" || !HOSTS.test(u.hostname)) return "gone";
  const res = await fetch(r.endpoint, {
    method: "POST",
    redirect: "manual",
    signal: AbortSignal.timeout(10_000),
    headers: {
      Authorization: await vapid(cfg, r.endpoint), "Content-Encoding": "aes128gcm", "Content-Type": "application/octet-stream",
      TTL: "86400", Urgency: r.kind === "meeting" ? "high" : "normal",
    },
    body: await encrypt(r.p256dh, r.auth, JSON.stringify({ title: r.title, body: r.body, url: r.url, tag: r.id })),
  });
  await res.body?.cancel();
  if (res.ok) return "ok";
  if (res.status === 404 || res.status === 410) return "gone";
  console.warn("push", u.hostname, res.status);
  return res.status === 429 || res.status >= 500 ? "retry" : "bad";
}

async function config(db: Db, url: string) {
  const get = async () => (await db.from("push_config").select("*").eq("id", 1).maybeSingle());
  let { data, error } = await get();
  if (error) throw new Error("Run supabase/notifications.sql first.");
  if (!data) {
    const k = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]) as CryptoKeyPair;
    await db.from("push_config").upsert({
      id: 1, public_key: b64(await crypto.subtle.exportKey("raw", k.publicKey)),
      private_jwk: await crypto.subtle.exportKey("jwk", k.privateKey), function_url: url + "/functions/v1/push",
    }, { onConflict: "id", ignoreDuplicates: true });
    ({ data, error } = await get());   // two first calls at once: both use the row that won
    if (error || !data) throw new Error("Could not store the signing keys.");
  }
  return data;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST" }, 405);
  try {
    const url = Deno.env.get("SUPABASE_URL")!, secret = serviceKey();
    if (!secret) return json({ error: "The function has no service key in its environment." }, 500);
    const db = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
    const { action } = await req.json().catch(() => ({ action: "" }));

    // The database calls this after adding notifications. It takes no input and only sends what is
    // already waiting, once, so it is harmless if someone else calls it.
    if (action === "flush") {
      const { data: cfg } = await db.from("push_config").select("*").eq("id", 1).maybeSingle();
      let sent = 0;
      for (let i = 0; cfg && i < 10; i++) {
        const { data, error } = await db.rpc("claim_notifications", { p_max: 100 });
        if (error) throw error;
        const rows = (data ?? []) as Row[];
        if (!rows.length) break;
        const gone = new Set<string>(), again = new Set<string>(), done = new Set<string>();
        for (let j = 0; j < rows.length; j += 20) {
          await Promise.all(rows.slice(j, j + 20).map(async (r) => {
            const s = await send(cfg, r).catch(() => "retry" as const);
            if (s === "ok") { sent++; done.add(r.id); } else if (s === "gone") gone.add(r.endpoint); else if (s === "retry") again.add(r.id);
          }));
        }
        if (gone.size) await db.from("push_subscriptions").delete().in("endpoint", [...gone]);
        // Try again later only if no device of that person got it, so nobody is told twice.
        const retry = [...again].filter((id) => !done.has(id));
        if (retry.length) { await db.from("notifications").update({ sent_at: null }).in("id", retry); break; }
      }
      return json({ ok: true, sent });
    }

    // Everything else needs an active lab account.
    const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const { data: who, error: whoErr } = await db.auth.getUser(jwt);
    if (whoErr || !who?.user) return json({ error: "Please sign in again." }, 401);
    const { data: me } = await db.from("profiles").select("role, must_change_password").eq("id", who.user.id).single();
    if (!me || me.role === "inactive" || me.must_change_password) return json({ error: "This account is not active." }, 403);

    if (action === "key") return json({ key: (await config(db, url)).public_key });

    if (action === "test") {
      const cfg = await config(db, url);
      const { data: subs } = await db.from("push_subscriptions").select("*").eq("user_id", who.user.id);
      const got = await Promise.all((subs ?? []).map(async (s: Row) => {
        const r = await send(cfg, { ...s, id: "test", kind: "test", title: "FRD Lab", body: "Notifications work on this device.", url: "#notifications" }).catch(() => "retry");
        if (r === "gone") await db.from("push_subscriptions").delete().eq("endpoint", s.endpoint);
        return r;
      }));
      return got.includes("ok") ? json({ ok: true }) : json({ error: "The push service did not accept the test. Turn notifications off and on again." }, 502);
    }
    return json({ error: "Unknown action." }, 400);
  } catch (e) {
    console.error(e);
    return json({ error: String((e as Error)?.message ?? e) }, 500);
  }
});
