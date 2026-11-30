-- License scan "Skip for now", saved per account and switchable.
--  * app_settings.license_skip_allowed: 1 = the scan shows "Skip for now",
--    0 = hidden, and parents who skipped are sent back to the scan.
--  * profiles.license_skipped_at: when this account skipped (null = never).
--  * set_license_skipped(skipped): records the skip. Like "I need rides"
--    (set_my_profile_basics startNow) it approves a not-started account, so
--    the parent can add members (add-kid) and ask for rides. driver_status
--    stays not_submitted: no giving rides until the license is added.
--  * get_my_status(): adds licenseSkipAllowed and licenseSkipped (false
--    while skipping is switched off).

insert into public.app_settings (key, value, description) values
  ('license_skip_allowed', 1,
   'License scan "Skip for now" during sign-up: 1 = shown, 0 = hidden and the scan is required again')
on conflict (key) do nothing;

alter table public.profiles add column if not exists license_skipped_at timestamptz;
comment on column public.profiles.license_skipped_at is
  'When the parent tapped "Skip for now" on the license scan (null = never). Ignored while app_settings.license_skip_allowed = 0.';

create or replace function public.license_skip_allowed()
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $function$
  select coalesce((select s.value from public.app_settings s
                    where s.key = 'license_skip_allowed'), 1) >= 1;
$function$;

create or replace function public.set_license_skipped(skipped boolean default true)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise sqlstate 'PT401' using message = 'not_authenticated';
  end if;
  if skipped and not public.license_skip_allowed() then
    raise sqlstate 'PT403' using message = 'license_skip_not_allowed';
  end if;
  update public.profiles
     set license_skipped_at = case when skipped then coalesce(license_skipped_at, now()) end,
         onboarding_status  = case
                                when skipped and onboarding_status::text = 'not_started'
                                then 'approved'::public.onboarding_status
                                else onboarding_status
                              end,
         updated_at = now()
   where id = v_uid;
  return jsonb_build_object('licenseSkipped', skipped);
end;
$function$;
revoke execute on function public.set_license_skipped(boolean) from public, anon;
grant execute on function public.set_license_skipped(boolean) to authenticated;

-- get_my_status(): same as before plus the two skip fields.
CREATE OR REPLACE FUNCTION public.get_my_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  p     public.profiles;
  iv    public.identity_verifications;
  dv    public.driver_verifications;
  v_skip_allowed boolean := public.license_skip_allowed();
begin
  if v_uid is null then
    raise sqlstate 'PT401' using message = 'not_authenticated';
  end if;

  select * into p from public.profiles where id = v_uid;
  if not found then
    raise sqlstate 'PT404' using message = 'profile_not_found';
  end if;

  select * into iv from public.identity_verifications where user_id = v_uid;
  select * into dv from public.driver_verifications   where user_id = v_uid;

  return jsonb_build_object(
    'role',              p.role,
    'firstName',         p.first_name,
    'lastName',          p.last_name,
    'gender',            p.gender,
    'onboardingStatus',  p.onboarding_status,
    'identity', case when iv.user_id is null then null else jsonb_build_object(
        'status',          iv.status,
        'idType',          iv.id_type,
        'rejectionReason', iv.rejection_reason,
        'submittedAt',     iv.submitted_at,
        'reviewedAt',      iv.reviewed_at
      ) end,
    'driverStatus',      p.driver_status,
    'driver', case when dv.user_id is null then null else jsonb_build_object(
        'status',          dv.status,
        'rejectionReason', dv.rejection_reason,
        'submittedAt',     dv.submitted_at,
        'reviewedAt',      dv.reviewed_at
      ) end,
    'kidsCount',         (select count(*) from public.kids k where k.parent_id = v_uid)::int,
    'hasDefaultAddress', exists (select 1 from public.addresses a where a.user_id = v_uid and a.is_default),
    'licenseSkipAllowed', v_skip_allowed,
    'licenseSkipped',     v_skip_allowed and p.license_skipped_at is not null
  );
end;
$function$;
