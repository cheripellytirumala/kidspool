-- Giving rides without a verified driver's license, switchable from
-- app_settings.license_required_to_drive:
--   1 (default) = as before: only members whose license was approved drive.
--   0           = members who chose "I get and give rides" can drive without
--                 a license (unless their ID was rejected). Approved drivers
--                 keep driving either way.
--
-- The server didn't know who wants to give rides (the ride mode lived only on
-- the phone), so profiles.gives_rides now mirrors it: the app sets it with
-- set_gives_rides(). Without it, turning the license off would make every
-- member a driver and send ride requests to people who only need rides.
--
-- One check, can_give_rides(uid), replaces the "license approved" condition
-- in every driver rule: require_driver (offers, "I can help", trip, distance),
-- driver_is_eligible / eligible_driver_ids (who gets requests),
-- driver_is_online (green dot), set_driver_available (Available switch),
-- ride_ask_json (group "I can help"), get_families_near_me ("gives rides").
-- get_my_status adds canGiveRides / givesRides / licenseRequiredToDrive.
-- Idempotent.

insert into public.app_settings (key, value, description)
values ('license_required_to_drive', 1,
        '1 = only members with an approved driver''s license can give rides; '
        '0 = members who chose "give rides" can drive without a license.')
on conflict (key) do nothing;

alter table public.profiles
  add column if not exists gives_rides boolean not null default false;

-- Everyone already approved to drive gives rides.
update public.profiles set gives_rides = true
 where driver_status::text = 'approved' and not gives_rides;

create or replace function public.can_give_rides(p_uid uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  select coalesce((
    select p.role::text = 'parent'
           and (
             -- Licensed (the license scan also approves the ID).
             (p.onboarding_status::text = 'approved' and p.driver_status::text = 'approved')
             -- License not required: members who chose to give rides.
             or (coalesce((select s.value from public.app_settings s
                            where s.key = 'license_required_to_drive'), 1) = 0
                 and p.gives_rides
                 and p.onboarding_status::text <> 'rejected')
           )
      from public.profiles p
     where p.id = p_uid), false);
$$;
revoke all on function public.can_give_rides(uuid) from public, anon, authenticated;

-- set_gives_rides(givesRides) → {givesRides, canGiveRides}: the app's
-- "I get and give rides" / "I get rides only" choice.
create or replace function public.set_gives_rides("givesRides" boolean)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;
  if set_gives_rides."givesRides" is null then
    raise sqlstate 'PT400' using message = 'missing_field', detail = 'givesRides';
  end if;
  update public.profiles p
     set gives_rides = set_gives_rides."givesRides",
         -- Not giving rides any more: not Available either.
         available = case when set_gives_rides."givesRides" then p.available else false end
   where p.id = v_uid;
  return jsonb_build_object('givesRides', set_gives_rides."givesRides",
                            'canGiveRides', public.can_give_rides(v_uid));
end;
$$;
revoke all on function public.set_gives_rides(boolean) from public, anon;
grant execute on function public.set_gives_rides(boolean) to authenticated, service_role;

-- Every driver rule uses can_give_rides.
do $$
declare
  v_fn  text;
  v_def text;
  v_new text;
  v_patches text[][] := array[
    array['require_driver',
          'v_p\.onboarding_status\s*<>\s*''approved''\s+or\s+v_p\.driver_status\s*<>\s*''approved''',
          'not public.can_give_rides(p_uid)'],
    array['driver_is_eligible',
          'p\.onboarding_status\s*=\s*''approved''\s+and\s+p\.driver_status\s*=\s*''approved''',
          'public.can_give_rides(p.id)'],
    array['eligible_driver_ids',
          'p\.onboarding_status\s*=\s*''approved''\s+and\s+p\.driver_status\s*=\s*''approved''',
          'public.can_give_rides(p.id)'],
    array['ride_ask_json',
          'd\.onboarding_status\s*=\s*''approved''\s+and\s+d\.driver_status\s*=\s*''approved''',
          'public.can_give_rides(d.id)'],
    array['driver_is_online',
          'p\.driver_status::text\s*=\s*''approved''',
          'public.can_give_rides(p.id)'],
    array['set_driver_available',
          'p\.driver_status::text\s*=\s*''approved''\)',
          'public.can_give_rides(p.id))'],
    array['get_families_near_me',
          '\(p\.driver_status::text\s*=\s*''approved''\)\s+as\s+gives_rides',
          'public.can_give_rides(p.id) as gives_rides']
  ];
  i int;
begin
  for i in 1 .. array_length(v_patches, 1) loop
    v_fn := v_patches[i][1];
    select pg_get_functiondef(p.oid) into v_def
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = v_fn;
    if v_def like '%can_give_rides%' then continue; end if;
    v_new := regexp_replace(v_def, v_patches[i][2], v_patches[i][3]);
    if v_new = v_def then raise exception '% patch did not match', v_fn; end if;
    execute v_new;
  end loop;
end $$;

-- get_my_status: what the app needs to show the driver features.
do $$
declare
  v_def text := pg_get_functiondef('public.get_my_status()'::regprocedure);
  v_new text;
begin
  if v_def like '%canGiveRides%' then return; end if;
  v_new := replace(v_def,
    '''licenseSkipped'',     v_skip_allowed and p.license_skipped_at is not null',
    '''licenseSkipped'',     v_skip_allowed and p.license_skipped_at is not null,
    ''givesRides'',         p.gives_rides,
    ''canGiveRides'',       public.can_give_rides(v_uid),
    ''licenseRequiredToDrive'', coalesce((select s.value from public.app_settings s
                                   where s.key = ''license_required_to_drive''), 1) <> 0');
  if v_new = v_def then raise exception 'get_my_status patch did not match'; end if;
  execute v_new;
end $$;
