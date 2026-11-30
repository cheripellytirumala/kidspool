-- Which countries' mobile numbers the phone screen offers, switchable from
-- app_settings (1 = on, 0 = off). The app reads get_app_flags().phoneCountries
-- (ISO codes) before sign-in, so anon can call it.
-- request-otp / verify-otp still accept both +1 and +91 (_shared/otp.ts).

insert into public.app_settings (key, value, description) values
  ('phone_allow_us', 1, 'Sign-in with US (+1) mobile numbers: 1 = on, 0 = off'),
  ('phone_allow_india', 1, 'Sign-in with India (+91) mobile numbers: 1 = on, 0 = off')
on conflict (key) do nothing;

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
    -- Countries offered on the phone screen (ISO codes, in order).
    'phoneCountries',
    to_jsonb(array_remove(array[
      case when coalesce((select s.value from public.app_settings s
                           where s.key = 'phone_allow_us'), 1) >= 1 then 'US' end,
      case when coalesce((select s.value from public.app_settings s
                           where s.key = 'phone_allow_india'), 1) >= 1 then 'IN' end
    ], null))
  );
$function$;

-- Read on the phone screen, before sign-in.
grant execute on function public.get_app_flags() to anon;
