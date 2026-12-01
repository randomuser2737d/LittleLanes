-- Little Lanes / Toytown Traffic: "move your account between the games" (v61).
-- Run in the Supabase SQL editor of BOTH projects. Safe to run again.
-- Needs supabase-setup.sql, supabase-accounts.sql, supabase-v59.sql and supabase-v60.sql first.
-- What it adds:
--   export (this game is the SOURCE):  public.make_export_code()  -> 10-character one-time code, stored only as a hash, valid 10 minutes
--                                      public.svc_redeem_export(code) -> service_role only; marks the code used and returns who it was
--   import (this game is the TARGET):  public.svc_apply_import(local_user, payload) -> service_role only; links, copies nickname/avatar/color/motto,
--                                      makes friendships and blocks. Called only by the "import" edge function.
--   ll_private.links(local_user, remote_user): which account in the OTHER game is this account.
-- Progress, scores and unlocks are never copied.
do $$ begin
  if to_regprocedure('public.svc_try(text,integer,integer)') is null or to_regprocedure('ll_private.hit(uuid,text,text,integer,interval,text)') is null
     or to_regprocedure('public.delete_my_account()') is null or to_regprocedure('ll_private.nick_problem(text)') is null then
    raise exception 'Run supabase-setup.sql, supabase-accounts.sql, supabase-v59.sql and supabase-v60.sql first';
  end if;
end $$;
create extension if not exists pgcrypto with schema extensions;

-- ---------- tables (private: nobody but service_role / security definer functions can touch them) ----------
create table if not exists ll_private.export_codes (
  code_hash text primary key,                                   -- sha256 of the code; the code itself is never stored
  user_id uuid not null references auth.users(id) on delete cascade,
  expires_at timestamptz not null,
  used boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists export_codes_user on ll_private.export_codes (user_id);
create table if not exists ll_private.links (
  local_user uuid primary key references auth.users(id) on delete cascade,
  remote_user uuid not null unique,                              -- the account in the OTHER game
  linked_at timestamptz not null default now()
);
alter table ll_private.export_codes enable row level security;
alter table ll_private.links enable row level security;
revoke all on ll_private.export_codes, ll_private.links from public, anon, authenticated;

-- ---------- export: the signed-in owner makes a one-time code ----------
create or replace function public.make_export_code() returns text
language plpgsql security definer set search_path = public, ll_private, extensions, pg_temp as $$
declare uid uuid := auth.uid(); sid text := auth.jwt() ->> 'session_id';
  a text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; c text := ''; b bytea; i int := 0; v int;
begin
  if uid is null then raise exception 'not signed in'; end if;
  -- a login waiting at the "device limit" screen may not export (same check as delete_my_account)
  if not exists (select 1 from public.devices d where d.user_id = uid and d.session_id::text = sid) then raise exception 'register device'; end if;
  perform ll_private.hit(uid, 'export', null, 5, interval '1 hour', 'rate limit');      -- 5 per hour, counted in the append-only sent_log
  loop                                                          -- 10 characters, unbiased (bytes >= 248 are thrown away)
    b := gen_random_bytes(32);
    for i in 0..31 loop
      v := get_byte(b, i);
      if v < 248 then c := c || substr(a, (v % 31) + 1, 1); end if;
      exit when length(c) = 10;
    end loop;
    exit when length(c) = 10;
  end loop;
  delete from ll_private.export_codes where user_id = uid or created_at < now() - interval '1 day';   -- one live code per account
  insert into ll_private.export_codes(code_hash, user_id, expires_at) values (encode(digest(c, 'sha256'), 'hex'), uid, now() + interval '10 minutes');
  perform ll_private.log(uid, 'made a move-account code', (select name from public.devices where session_id = sid::uuid));
  return c;
end $$;
revoke all on function public.make_export_code() from public, anon;
grant execute on function public.make_export_code() to authenticated;

-- ---------- export: the OTHER project redeems a code (service_role only) ----------
create or replace function public.svc_redeem_export(p_code text) returns jsonb
language plpgsql security definer set search_path = public, ll_private, extensions, pg_temp as $$
declare c text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g')); u uuid; p public.profiles;
begin
  if length(c) <> 10 then return null; end if;
  -- atomic: only one caller can flip used from false to true
  update ll_private.export_codes set used = true
    where code_hash = encode(digest(c, 'sha256'), 'hex') and not used and expires_at > now() returning user_id into u;
  if u is null then return null; end if;
  select * into p from public.profiles where id = u;
  if not found then return null; end if;
  perform ll_private.log(u, 'moved the account to the other game', null);
  return jsonb_build_object('user_id', u, 'nickname', p.nickname, 'avatar', p.avatar, 'color', p.color, 'motto', p.motto,
    'friend_ids', (select coalesce(jsonb_agg(x), '[]') from (select case when f.a = u then f.b else f.a end as x from public.friends f
                    where f.status = 'accepted' and (f.a = u or f.b = u) limit 300) q),
    'blocked_ids', (select coalesce(jsonb_agg(b.blocked), '[]') from (select blocked from public.blocks where blocker = u limit 200) b));
end $$;

-- ---------- import: lookup helper (service_role only) ----------
-- which of these accounts in the other game are already linked to an account here
create or replace function public.svc_friends_of_remote(p_remote_users uuid[]) returns table(remote_user uuid, local_user uuid)
language sql security definer stable set search_path = public, ll_private, pg_temp as $$
  select l.remote_user, l.local_user from ll_private.links l where l.remote_user = any (p_remote_users[1:500]) $$;

-- ---------- import: link + copy profile + friends + blocks (service_role only; called by the "import" function) ----------
-- p_data is what svc_redeem_export of the other project returned. p_local comes from the verified JWT, never from the client.
create or replace function public.svc_apply_import(p_local uuid, p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public, ll_private, pg_temp as $$
declare
  r uuid; l2 uuid; nick text; av text; col text; mot text; prob text; cur public.profiles;
  rf uuid[] := '{}'; rb uuid[] := '{}'; x text; t0 timestamptz;
  nick_res text := 'kept'; added int := 0; skipped int := 0; blocks_n int := 0; ex ll_private.links;
  uuid_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
begin
  if p_local is null or p_data is null or jsonb_typeof(p_data) <> 'object' then return jsonb_build_object('error', 'bad_payload'); end if;
  if coalesce(p_data ->> 'user_id', '') !~ uuid_re then return jsonb_build_object('error', 'bad_payload'); end if;
  r := (p_data ->> 'user_id')::uuid;
  if r = p_local then return jsonb_build_object('error', 'bad_payload'); end if;   -- only possible if the secrets point at this very project
  perform pg_advisory_xact_lock(hashtextextended('ll-link:' || r::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('ll-link:' || p_local::text, 0));
  select * into cur from public.profiles where id = p_local;
  if not found then return jsonb_build_object('error', 'no_profile'); end if;

  -- one remote account <-> one local account, for good (until one of them is deleted)
  select * into ex from ll_private.links where remote_user = r;
  if found and ex.local_user <> p_local then return jsonb_build_object('error', 'already_linked'); end if;
  select * into ex from ll_private.links where local_user = p_local;
  if found and ex.remote_user <> r then return jsonb_build_object('error', 'other_account'); end if;
  insert into ll_private.links(local_user, remote_user) values (p_local, r) on conflict do nothing;

  -- profile: nickname goes through the same checks as the game itself; on any problem the importer keeps their own
  nick := p_data ->> 'nickname'; av := p_data ->> 'avatar'; col := p_data ->> 'color'; mot := p_data ->> 'motto';
  if nick is null or nick !~ '^[A-Za-z0-9_-]{3,16}$' then nick_res := 'invalid';
  elsif nick = cur.nickname then nick_res := 'same';
  elsif ll_private.nick_problem(nick) is not null then nick_res := 'not_allowed';
  elsif cur.nick_changed_at is not null and cur.nick_changed_at > now() - interval '24 hours' then nick_res := 'changed_recently';
  elsif exists (select 1 from public.profiles q where q.id <> p_local and (lower(q.nickname) = lower(nick) or q.nick_key = ll_private.nick_key(nick))) then nick_res := 'taken';
  else
    begin update public.profiles set nickname = nick where id = p_local; nick_res := 'changed';
    exception when others then nick_res := 'taken'; end;
  end if;
  -- the other fields are independent: a value this game does not accept (e.g. a motto it does not have) is simply skipped
  if av is not null then begin update public.profiles set avatar = av where id = p_local; exception when others then null; end; end if;
  if col is not null then begin update public.profiles set color = lower(col) where id = p_local; exception when others then null; end; end if;
  if mot is not null then begin update public.profiles set motto = mot where id = p_local; exception when others then null; end; end if;

  if jsonb_typeof(p_data -> 'friend_ids') = 'array' then
    for x in select lower(e) from jsonb_array_elements_text(p_data -> 'friend_ids') e limit 300 loop if x ~ uuid_re then rf := rf || x::uuid; end if; end loop; end if;
  if jsonb_typeof(p_data -> 'blocked_ids') = 'array' then
    for x in select lower(e) from jsonb_array_elements_text(p_data -> 'blocked_ids') e limit 200 loop if x ~ uuid_re then rb := rb || x::uuid; end if; end loop; end if;

  -- blocks first (so a person who is both "friend" and "blocked" ends up blocked); only for people who are linked here
  for l2 in select m.local_user from public.svc_friends_of_remote(rb) m where m.local_user <> p_local loop
    begin
      insert into public.blocks(blocker, blocked) values (p_local, l2) on conflict do nothing;
      delete from public.friends where (a = p_local and b = l2) or (a = l2 and b = p_local);
      blocks_n := blocks_n + 1;
    exception when others then skipped := skipped + 1; end;
  end loop;

  -- friendships with people who already imported (or imported earlier and are in this friend list)
  for l2 in select m.local_user from public.svc_friends_of_remote(rf) m where m.local_user <> p_local loop
    if exists (select 1 from public.blocks b where (b.blocker = p_local and b.blocked = l2) or (b.blocker = l2 and b.blocked = p_local)) then skipped := skipped + 1; continue; end if;
    if exists (select 1 from public.friends f where f.status = 'accepted' and ((f.a = p_local and f.b = l2) or (f.a = l2 and f.b = p_local))) then continue; end if;
    -- friend limit (300, the same number as the triggers) for both people
    if (select count(*) from public.friends f where f.status = 'accepted' and (f.a = p_local or f.b = p_local)) >= 300
       or (select count(*) from public.friends f where f.status = 'accepted' and (f.a = l2 or f.b = l2)) >= 300 then skipped := skipped + 1; continue; end if;
    begin
      t0 := clock_timestamp();
      if exists (select 1 from public.friends f where (f.a = p_local and f.b = l2) or (f.a = l2 and f.b = p_local)) then
        update public.friends set status = 'accepted' where (a = p_local and b = l2) or (a = l2 and b = p_local);   -- a waiting request becomes a friendship
      else
        insert into public.friends(a, b, status) values (p_local, l2, 'accepted');                                  -- the normal triggers still run
        -- the insert trigger counted this as a friend REQUEST for the importer; give that slot back so import does not eat their request quota
        delete from ll_private.sent_log where user_id = p_local and kind = 'freq' and target = l2::text and at >= t0;
      end if;
      added := added + 1;
    exception when others then skipped := skipped + 1; end;
  end loop;
  perform ll_private.log(p_local, 'moved an account in from the other game', null);
  return jsonb_build_object('ok', true, 'nickname', nick_res, 'friends_added', added, 'blocks_copied', blocks_n, 'skipped', skipped);
end $$;

-- ---------- privileges ----------
revoke all on function public.svc_redeem_export(text), public.svc_friends_of_remote(uuid[]), public.svc_apply_import(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.svc_redeem_export(text), public.svc_friends_of_remote(uuid[]), public.svc_apply_import(uuid, jsonb) to service_role;

-- housekeeping: old codes go away with the other cleanups (also done on every make_export_code)
select proname from pg_proc where proname in ('make_export_code', 'svc_redeem_export', 'svc_apply_import', 'svc_friends_of_remote') order by 1;   -- should list 4 rows
