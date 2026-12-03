-- App version check: flexible (optional) updates on top of mandatory ones.
--
-- check_app_version(platform, appVersion) now returns one of:
--   {status: "force_update",    minSupportedVersion, latestVersion, storeUrl, message}
--       appVersion < min_supported_version: the app blocks until updated.
--   {status: "optional_update", minSupportedVersion, latestVersion, storeUrl, message}
--       appVersion < latest_version: the app suggests updating, user may skip.
--   {status: "ok"}
--
-- Backward compatible: older apps only look for "force_update" and treat any
-- other status as ok.
--
-- To ship an update:
--   optional: update app_versions set latest_version = '1.0.2' where platform = 'android';
--   mandatory: update app_versions set min_supported_version = '1.0.2' where platform = 'android';

alter table public.app_versions
  add column if not exists latest_version text,
  add column if not exists optional_update_message text not null
    default 'A new version of RideHuddleAI is available. Update now for the latest features and fixes.';

alter table public.app_versions
  drop constraint if exists app_versions_latest_version_valid;
alter table public.app_versions
  add constraint app_versions_latest_version_valid
  check (latest_version is null or public.parse_app_version(latest_version) is not null);

-- Latest = the version in the app code today (pubspec 1.0.1), so current
-- builds get "ok". min_supported_version stays 1.0.0 (no forced update).
update public.app_versions
   set latest_version = '1.0.1',
       updated_at = now()
 where latest_version is null;

-- Play Store listing for the real applicationId (was com.example.carpool).
update public.app_versions
   set store_url = 'https://play.google.com/store/apps/details?id=com.nfc.ridehuddleai',
       updated_at = now()
 where platform = 'android'
   and store_url like '%com.example.carpool%';

create or replace function public.check_app_version(platform text, "appVersion" text)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  v_platform text := lower(coalesce(check_app_version.platform, ''));
  cfg        public.app_versions;
  current    int[];
  minimum    int[];
  latest     int[];
begin
  if v_platform not in ('android', 'ios') then
    raise exception 'invalid_platform' using hint = 'platform must be android or ios';
  end if;

  current := public.parse_app_version(check_app_version."appVersion");
  if current is null then
    raise exception 'invalid_version' using hint = 'appVersion must look like 1.2.3';
  end if;

  select av.* into cfg from public.app_versions av where av.platform = v_platform;
  if not found then
    raise exception 'platform_not_configured';
  end if;

  minimum := public.parse_app_version(cfg.min_supported_version);
  latest  := public.parse_app_version(cfg.latest_version);

  if current < minimum then
    return jsonb_build_object(
      'status',              'force_update',
      'minSupportedVersion', cfg.min_supported_version,
      'latestVersion',       coalesce(cfg.latest_version, cfg.min_supported_version),
      'storeUrl',            cfg.store_url,
      'message',             cfg.force_update_message
    );
  end if;

  if latest is not null and current < latest then
    return jsonb_build_object(
      'status',              'optional_update',
      'minSupportedVersion', cfg.min_supported_version,
      'latestVersion',       cfg.latest_version,
      'storeUrl',            cfg.store_url,
      'message',             cfg.optional_update_message
    );
  end if;

  return jsonb_build_object('status', 'ok');
end;
$function$;

grant execute on function public.check_app_version(text, text) to anon, authenticated;
