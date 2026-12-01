-- Deleting locations, members and addresses from Profile.
--
-- 1. clear_my_place(placeId): removes a main place ("school") from every one
--    of the caller's members who has it (update-kid can only set one).
-- 2. Members can't be removed while they're on a ride that is open, booked or
--    on the way (that would also drop them from the ride): kid_has_active_ride.
--    "You" (is_self) still can't be removed (cannot_remove_self).
-- 3. delete_address refuses the caller's only address (last_address): the
--    app needs a home point for every distance.
-- Idempotent.

create or replace function public.clear_my_place("placeId" uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_uid uuid := auth.uid();
  v_n   int;
begin
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;
  if clear_my_place."placeId" is null then
    raise sqlstate 'PT400' using message = 'missing_field', detail = 'placeId';
  end if;
  update public.kids k set school_id = null
   where k.parent_id = v_uid and k.school_id = clear_my_place."placeId";
  get diagnostics v_n = row_count;
  return jsonb_build_object('status', 'cleared', 'members', v_n);
end;
$$;
revoke all on function public.clear_my_place(uuid) from public, anon;
grant execute on function public.clear_my_place(uuid) to authenticated, service_role;

create or replace function public.kids_keep_active_riders()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
begin
  -- Account deletion (profile gone) removes everything.
  if exists (select 1 from public.profiles p where p.id = old.parent_id)
     and exists (select 1 from public.ride_request_kids rk
                   join public.ride_requests r on r.id = rk.request_id
                  where rk.kid_id = old.id
                    and r.status::text in ('open', 'confirmed', 'in_progress')) then
    raise sqlstate 'PT409' using message = 'kid_has_active_ride';
  end if;
  return old;
end;
$$;

drop trigger if exists kids_keep_active_riders on public.kids;
create trigger kids_keep_active_riders
  before delete on public.kids
  for each row execute function public.kids_keep_active_riders();

do $$
declare
  v_def text := pg_get_functiondef('public.delete_address(uuid)'::regprocedure);
  v_new text;
begin
  if v_def like '%last_address%' then return; end if;
  v_new := regexp_replace(v_def,
    'delete from public\.addresses a\s+where a\.id',
    'if (select count(*) from public.addresses x where x.user_id = v_uid) <= 1
     and exists (select 1 from public.addresses x
                  where x.user_id = v_uid and x.id = delete_address."addressId") then
    raise sqlstate ''PT409'' using message = ''last_address'';
  end if;
  delete from public.addresses a where a.id');
  if v_new = v_def then raise exception 'delete_address patch did not match'; end if;
  execute v_new;
end $$;
