// Little Lanes / Toytown Traffic: "import my account from the other game". Deploy in Supabase: Edge Functions -> Deploy a new function -> Via Editor,
// name it "import", paste this file, Deploy. Then turn OFF "Verify JWT" for it (it checks the login itself).
// Needs supabase-v59.sql and supabase-v61-transfer.sql run first. Same file in both projects.
// Function secrets (Edge Functions -> Secrets), each project points at the OTHER project:
//   SRC_URL          https://<other-project-ref>.supabase.co
//   SRC_SERVICE_KEY  the other project's secret / service_role key (paste it yourself; it never goes in the game or in git)
import { createClient } from 'npm:@supabase/supabase-js@2';

const URL = Deno.env.get('SUPABASE_URL')!;
const pick = (name: string) => { try { const j = JSON.parse(Deno.env.get(name) || '{}'); return j.default || Object.values(j)[0] || ''; } catch { return ''; } };
const SR = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || pick('SUPABASE_SECRET_KEYS');
const admin = createClient(URL, SR, { auth: { persistSession: false, autoRefreshToken: false } });
const SRC_URL = (Deno.env.get('SRC_URL') || '').trim().replace(/\/+$/, '');
const SRC_KEY = (Deno.env.get('SRC_SERVICE_KEY') || '').trim();
const ORIGINS = ['https://randomuser2737d.github.io', 'http://127.0.0.1:8765', 'http://localhost:8765'];

const cors = (o: string | null) => ({
  'Access-Control-Allow-Origin': o && ORIGINS.includes(o) ? o : ORIGINS[0],
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS', 'Vary': 'Origin',
});
const out = (o: string | null, body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors(o), 'Content-Type': 'application/json' } });

async function rate(key: string, limit: number, minutes: number) {
  const { data } = await admin.rpc('svc_rate', { p_key: key, p_limit: limit, p_minutes: minutes });
  return data === true;
}
// failure-counted limit: reserves an attempt (0 = allowed, otherwise seconds to wait). Then call exactly one of fail() / ok().
async function tryKey(key: string, limit: number, minutes: number): Promise<number> {
  const { data, error } = await admin.rpc('svc_try', { p_key: key, p_limit: limit, p_minutes: minutes });
  if (error || typeof data !== 'number') return 3600; // counter down: refuse
  return data;
}
const fail = async (...keys: string[]) => { for (const k of keys) await admin.rpc('svc_fail', { p_key: k }); };
const ok = async (...keys: string[]) => { for (const k of keys) await admin.rpc('svc_ok', { p_key: k }); };
const tooMany = (o: string | null, wait: number) => out(o, { error: 'too_many', retry_after: wait }, 429);

// the caller must be signed in AND be a registered device (a session waiting at the "device limit" screen may not import)
async function caller(req: Request) {
  const jwt = (req.headers.get('Authorization') || '').replace(/^Bearer\s+/i, '');
  if (!jwt) return null;
  const { data } = await admin.auth.getUser(jwt);
  const user = data?.user;
  if (!user) return null;
  try {
    const sid = JSON.parse(atob(jwt.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))).session_id;
    const { data: d } = await admin.from('devices').select('session_id').eq('session_id', sid).eq('user_id', user.id).maybeSingle();
    return d ? user : null;
  } catch { return null; }
}

Deno.serve(async (req) => {
  const o = req.headers.get('Origin');
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors(o) });
  if (req.method !== 'POST') return out(o, { error: 'bad request' }, 405);
  const xff = (req.headers.get('x-forwarded-for') || '').split(',').map((x) => x.trim()).filter(Boolean);
  const ip = req.headers.get('cf-connecting-ip') || xff[xff.length - 1] || 'x';
  let b: Record<string, unknown> = {};
  try { b = await req.json(); } catch { return out(o, { error: 'bad_request' }, 400); }
  try {
    // refuse to run when the secrets are missing or point at this very project
    if (!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(SRC_URL) || SRC_URL === URL.replace(/\/+$/, '') || SRC_KEY.length < 20) return out(o, { error: 'not_set_up' }, 503);
    if (!(await rate('ip-imp:' + ip, 40, 60))) return tooMany(o, 600);
    const user = await caller(req); if (!user) return out(o, { error: 'signed_out' }, 401);
    if (!(await rate('imp-user:' + user.id, 15, 60))) return tooMany(o, 600);
    const code = String(b.code || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
    if (!/^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{10}$/.test(code)) return out(o, { error: 'bad_code' }, 400);
    // wrong codes are counted: 5 per hour per player, 20 per hour per IP (reserved before the guess, so parallel guesses cannot slip through)
    const kU = 'imp:u:' + user.id, kIp = 'imp:ip:' + ip;
    const w1 = await tryKey(kU, 5, 60); if (w1 > 0) return tooMany(o, w1);
    const w2 = await tryKey(kIp, 20, 60); if (w2 > 0) { await ok(kU); return tooMany(o, w2); }
    // ask the OTHER project (service key stays here, in a function secret)
    const src = createClient(SRC_URL, SRC_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data: ex, error: e1 } = await src.rpc('svc_redeem_export', { p_code: code });
    if (e1) { await ok(kU, kIp); return out(o, { error: 'failed' }, 502); }   // the other project is unreachable or not set up: not the player's fault
    if (!ex || typeof ex !== 'object' || !ex.user_id) { await fail(kU, kIp); return out(o, { error: 'bad_code' }, 400); }
    await ok(kU, kIp);
    // the local account is the verified caller; the remote data comes only from the other project, never from the request
    const { data: res, error: e2 } = await admin.rpc('svc_apply_import', { p_local: user.id, p_data: ex });
    if (e2 || !res) return out(o, { error: 'failed' }, 500);
    if (res.error) return out(o, { error: String(res.error) }, 409);
    return out(o, { ok: true, nickname: res.nickname, friends_added: res.friends_added, blocks_copied: res.blocks_copied, skipped: res.skipped });
  } catch (_e) { return out(o, { error: 'failed' }, 500); }
});
