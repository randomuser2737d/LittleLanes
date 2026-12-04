-- v64: importing into a brand-new account (no nickname yet) now creates the profile automatically. Run in BOTH projects.
do $$ begin
  if to_regprocedure('public.svc_apply_import_inner(uuid,jsonb)') is null then
    alter function public.svc_apply_import(uuid, jsonb) rename to svc_apply_import_inner;
  end if; end $$;
revoke all on function public.svc_apply_import_inner(uuid, jsonb) from public, anon, authenticated;
create or replace function public.svc_apply_import(p_local uuid, p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public, ll_private, pg_temp as $$
declare nick text := p_data ->> 'nickname'; tries int := 0; cand text;
begin
  if p_local is not null and not exists (select 1 from public.profiles where id = p_local) then
    cand := case when nick ~ '^[A-Za-z0-9_-]{3,16}$' and ll_private.nick_problem(nick) is null then nick else null end;
    loop
      if cand is null then cand := 'Player' || lpad(floor(random() * 100000)::int::text, 5, '0'); end if;
      begin insert into public.profiles(id, nickname) values (p_local, cand); exit;
      exception when others then cand := null; tries := tries + 1; exit when tries > 8; end;
    end loop;
  end if;
  return public.svc_apply_import_inner(p_local, p_data);
end $$;
revoke all on function public.svc_apply_import(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.svc_apply_import(uuid, jsonb) to service_role;
select 'v64_ok' as marker;
