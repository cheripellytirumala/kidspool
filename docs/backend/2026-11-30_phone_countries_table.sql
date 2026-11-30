-- Sign-in countries are rows in public.phone_countries: add a row (or set
-- enabled = true) to allow a country, no app release or redeploy needed.
--  * The app reads the enabled rows from get_app_flags().phoneCountryRules
--    (before sign-in) and builds the flag picker, formatting and validation.
--  * request-otp / verify-otp accept only numbers phone_is_allowed() passes
--    (supabase/functions/_shared/otp.ts; falls back to US + India rules if
--    the check can't run).
-- Replaces app_settings.phone_allow_us / phone_allow_india
-- (2026-11-30_phone_countries_setting.sql).
--
-- Columns: pattern = regex for the national number (digits only, no
-- country code); format = field layout with one # per digit (its # count is
-- the number length); strip_leading = regex removed from the start of what's
-- typed (trunk 0, or US "1").

create table if not exists public.phone_countries (
  iso           text primary key check (iso ~ '^[A-Z]{2}$'),
  dial_code     text not null check (dial_code ~ '^\+[0-9]{1,4}$'),
  flag          text not null default '',
  name          text not null,
  pattern       text not null,
  format        text not null check (format ~ '#'),
  example       text not null default '',
  strip_leading text not null default '^0+',
  enabled       boolean not null default false,
  sort          int not null default 0,
  updated_at    timestamptz not null default now()
);
comment on table public.phone_countries is
  'Countries whose mobile numbers can sign in. enabled = shown in the app and accepted by request-otp / verify-otp.';

alter table public.phone_countries enable row level security;
revoke all on public.phone_countries from anon, authenticated;

insert into public.phone_countries
  (iso, dial_code, flag, name, pattern, format, example, strip_leading, enabled, sort) values
  ('US', '+1',  '🇺🇸', 'United States',  '^[0-9]{10}$',    '(###) ###-####', '(555) 000-0000', '^1+', true,  1),
  ('IN', '+91', '🇮🇳', 'India',          '^[6-9][0-9]{9}$', '##### #####',   '98765 43210',    '^0+', true,  2),
  ('GB', '+44', '🇬🇧', 'United Kingdom', '^7[0-9]{9}$',     '#### ######',   '7400 123456',    '^0+', false, 3)
on conflict (iso) do nothing;

delete from public.app_settings where key in ('phone_allow_us', 'phone_allow_india');

create or replace function public.phone_is_allowed(p_phone text)
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $function$
  select exists (
    select 1 from public.phone_countries c
     where c.enabled
       and left(p_phone, length(c.dial_code)) = c.dial_code
       and substr(p_phone, length(c.dial_code) + 1) ~ c.pattern);
$function$;
revoke execute on function public.phone_is_allowed(text) from public, anon, authenticated;
grant execute on function public.phone_is_allowed(text) to service_role;

CREATE OR REPLACE FUNCTION public.get_app_flags()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'licenseAutoCheck',
    coalesce((select s.value from public.app_settings s
               where s.key = 'license_auto_check'), 1) >= 1,
    'phoneCountries',
    coalesce((select jsonb_agg(c.iso order by c.sort, c.iso)
                from public.phone_countries c where c.enabled), '[]'::jsonb),
    'phoneCountryRules',
    coalesce((select jsonb_agg(jsonb_build_object(
                       'iso', c.iso, 'dialCode', c.dial_code, 'flag', c.flag,
                       'name', c.name, 'pattern', c.pattern, 'format', c.format,
                       'example', c.example, 'stripLeading', c.strip_leading)
                     order by c.sort, c.iso)
                from public.phone_countries c where c.enabled), '[]'::jsonb)
  );
$function$;
grant execute on function public.get_app_flags() to anon;
