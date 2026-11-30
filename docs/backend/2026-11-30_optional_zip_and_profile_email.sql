-- 2026-11-30 · QA fixes
--
-- 1. ZIP / postal code is optional on addresses. Map pins (especially
--    outside the US) often have no postal code, and add_address rejected
--    them with `missing_field: zip` — the "error on location selection" on
--    About you and "can't pick a new location" when asking for a ride.
--    The column stays NOT NULL; an empty string means "unknown".
-- 2. profiles.email (optional), saved from About you via
--    set_my_profile_basics("email").

-- ── 1 · Optional ZIP ─────────────────────────────────────────────────────
alter table public.addresses drop constraint if exists addresses_zip_check;
alter table public.addresses add constraint addresses_zip_check
  check (char_length(zip) = 0 or char_length(zip) between 3 and 10);

create or replace function public.validate_address_input(
  p_line1 text, p_city text, p_state text, p_zip text,
  p_lat double precision, p_lng double precision)
returns void
language plpgsql
immutable
set search_path to ''
as $function$
begin
  if coalesce(trim(p_line1), '') = '' then raise sqlstate 'PT400' using message = 'missing_field', detail = 'addressLine1'; end if;
  if coalesce(trim(p_city),  '') = '' then raise sqlstate 'PT400' using message = 'missing_field', detail = 'city'; end if;
  if coalesce(trim(p_state), '') = '' then raise sqlstate 'PT400' using message = 'missing_field', detail = 'state'; end if;
  -- ZIP is optional; when given it must fit the column.
  if coalesce(trim(p_zip), '') <> '' and char_length(trim(p_zip)) not between 3 and 10 then
    raise sqlstate 'PT400' using message = 'invalid_field', detail = 'zip';
  end if;
  if p_lat is null or p_lng is null then raise sqlstate 'PT400' using message = 'missing_field', detail = 'latitude/longitude'; end if;
  if p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise sqlstate 'PT400' using message = 'invalid_field', detail = 'latitude/longitude';
  end if;
end;
$function$;

-- add_address / update_address store trim(zip): a NULL zip would violate
-- NOT NULL, so coalesce it to ''.
create or replace function public.add_address(
  "addressLine1" text, city text, state text, zip text,
  latitude double precision, longitude double precision,
  label text default 'Home'::text, "addressLine2" text default null::text,
  "isDefault" boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid  uuid := auth.uid();
  v_def  boolean;
  v_row  public.addresses;
begin
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;
  perform public.validate_address_input(add_address."addressLine1", add_address.city, add_address.state,
                                        add_address.zip, add_address.latitude, add_address.longitude);

  if (select count(*) from public.addresses a where a.user_id = v_uid) >= 10 then
    raise sqlstate 'PT409' using message = 'address_limit_reached';
  end if;

  -- First address is always default
  v_def := coalesce(add_address."isDefault", false)
           or not exists (select 1 from public.addresses a where a.user_id = v_uid);

  if v_def then
    update public.addresses set is_default = false where user_id = v_uid and is_default;
  end if;

  insert into public.addresses (user_id, label, address_line1, address_line2, city, state, zip, location, is_default)
  values (v_uid,
          coalesce(nullif(trim(add_address.label), ''), 'Home'),
          trim(add_address."addressLine1"),
          nullif(trim(add_address."addressLine2"), ''),
          trim(add_address.city), trim(add_address.state), coalesce(trim(add_address.zip), ''),
          extensions.st_setsrid(extensions.st_makepoint(add_address.longitude, add_address.latitude), 4326)::extensions.geography,
          v_def)
  returning * into v_row;

  return public.address_json(v_row);
end;
$function$;

create or replace function public.update_address(
  "addressId" uuid, "addressLine1" text, city text, state text, zip text,
  latitude double precision, longitude double precision,
  label text default 'Home'::text, "addressLine2" text default null::text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_row public.addresses;
begin
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;
  perform public.validate_address_input(update_address."addressLine1", update_address.city, update_address.state,
                                        update_address.zip, update_address.latitude, update_address.longitude);

  update public.addresses a set
    label         = coalesce(nullif(trim(update_address.label), ''), 'Home'),
    address_line1 = trim(update_address."addressLine1"),
    address_line2 = nullif(trim(update_address."addressLine2"), ''),
    city          = trim(update_address.city),
    state         = trim(update_address.state),
    zip           = coalesce(trim(update_address.zip), ''),
    location      = extensions.st_setsrid(extensions.st_makepoint(update_address.longitude, update_address.latitude), 4326)::extensions.geography
  where a.id = update_address."addressId" and a.user_id = v_uid
  returning * into v_row;

  if not found then raise sqlstate 'PT404' using message = 'address_not_found'; end if;
  return public.address_json(v_row);
end;
$function$;

-- ── 2 · profiles.email ───────────────────────────────────────────────────
alter table public.profiles add column if not exists email text;
alter table public.profiles drop constraint if exists profiles_email_check;
alter table public.profiles add constraint profiles_email_check
  check (email is null or (char_length(email) <= 254
         and email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'));

-- Replace (not overload) so 3-argument calls from older app builds still
-- resolve to exactly one function.
drop function if exists public.set_my_profile_basics(text, text, boolean);

create function public.set_my_profile_basics(
  "firstName" text, "lastName" text, "startNow" boolean default false,
  email text default null)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid   uuid := auth.uid();
  v_first text := nullif(btrim("firstName"), '');
  v_last  text := nullif(btrim("lastName"), '');
  v_email text := lower(nullif(btrim(set_my_profile_basics.email), ''));
  v_out   text;
begin
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;
  if v_first is not null and char_length(v_first) > 50 then
    raise sqlstate 'PT400' using message = 'invalid_field', detail = 'firstName';
  end if;
  if v_last is not null and char_length(v_last) > 50 then
    raise sqlstate 'PT400' using message = 'invalid_field', detail = 'lastName';
  end if;
  if v_email is not null and (char_length(v_email) > 254
      or v_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$') then
    raise sqlstate 'PT400' using message = 'invalid_field', detail = 'email';
  end if;

  update public.profiles p
     set first_name = coalesce(v_first, p.first_name),
         last_name  = coalesce(v_last, p.last_name),
         full_name  = coalesce(nullif(btrim(coalesce(v_first, p.first_name, '') || ' ' ||
                                            coalesce(v_last, p.last_name, '')), ''), p.full_name),
         -- Blank keeps the saved email (optional field).
         email      = coalesce(v_email, p.email),
         onboarding_status = case
           when coalesce("startNow", false) and p.role::text = 'parent'
                and p.onboarding_status::text = 'not_started'
           then 'approved'::public.onboarding_status
           else p.onboarding_status end
   where p.id = v_uid
  returning p.onboarding_status::text into v_out;

  if v_out is null then raise sqlstate 'PT404' using message = 'profile_not_found'; end if;
  return v_out;
end;
$function$;

revoke all on function public.set_my_profile_basics(text, text, boolean, text) from public, anon;
grant execute on function public.set_my_profile_basics(text, text, boolean, text) to authenticated, service_role;

notify pgrst, 'reload schema';
