-- Little Lanes v60: "Delete my account" (required by Google Play for apps with accounts).
-- Run once in Supabase: SQL Editor -> New query -> paste -> Run.
-- Deletes the caller's own account and everything tied to it. Only works from a signed-in, registered device.
create or replace function public.delete_my_account()
returns boolean
language plpgsql
security definer
set search_path = public, ll_private, auth, pg_temp
as $$
declare uid uuid := auth.uid(); sid text := auth.jwt() ->> 'session_id';
begin
  if uid is null then return false; end if;
  -- a login waiting at the "device limit" screen may not delete the account
  if not exists (select 1 from public.devices d where d.user_id = uid and d.session_id::text = sid) then return false; end if;
  delete from public.duels where p1 = uid or p2 = uid;
  delete from ll_private.group_tomb where user_id = uid;
  delete from ll_private.recovered_sessions where user_id = uid;
  delete from auth.users where id = uid;   -- everything else is removed by "on delete cascade"
  return true;
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
-- check: should return one row
select proname from pg_proc where proname = 'delete_my_account';
