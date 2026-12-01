-- Several riders per Ride Partner trip, and one live track per driver.
--
-- 1. Accepting riders: the old rule refused any ride within 60 minutes of
--    one the driver already had (driver_busy), so a second rider could never
--    be accepted. Now a driver can take overlapping rides up to
--    app_settings.driver_max_riders riders (default 4; a real seat check
--    comes later). driver_is_busy keeps its name and arguments, so
--    offer_ride, respond_to_offer and get_open_requests ("youAreBusy") all
--    use the new rule without other changes.
--
-- 2. Tracking: the driver's phone sends ONE position per tick for all their
--    rides (update_driver_location) into driver_live_locations and
--    driver_location_points. Riders read the driver's live position; a
--    ride's path and distance are cut from the driver's single track by that
--    ride's start / pick-up / drop-off times. update_ride_location (older app
--    builds) now writes to the same driver track.
--
-- 3. pickup_distance_from_me: miles from the driver's current position to a
--    rider's pick-up, so the app can ask "still want to accept?" when it's
--    out of the way. Only the rounded distance is returned, never the
--    address.
--
-- Idempotent.

-- 1 ── Riders limit instead of the 60-minute block ─────────────────────────

insert into public.app_settings (key, value, description)
values ('driver_max_riders', 4,
        'Riders a Ride Partner can have on rides within an hour of each other.')
on conflict (key) do nothing;

-- True when taking request [p_exclude] (picked up at [p_at]) would put more
-- than driver_max_riders riders on the driver's rides within an hour of it.
create or replace function public.driver_is_busy(p_driver uuid, p_at timestamptz, p_exclude uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  select coalesce((
           select sum(r.seats_needed)
             from public.ride_requests r
            where r.driver_id = p_driver
              and r.id <> p_exclude
              and r.status in ('confirmed', 'in_progress')
              and r.pickup_at between p_at - interval '60 minutes' and p_at + interval '60 minutes'), 0)
       + coalesce((select x.seats_needed from public.ride_requests x where x.id = p_exclude), 1)
       > coalesce((select s.value from public.app_settings s where s.key = 'driver_max_riders'), 4)::int;
$$;

-- 2 ── One track per driver ─────────────────────────────────────────────────

create table if not exists public.driver_live_locations (
  driver_id   uuid primary key references public.profiles (id) on delete cascade,
  latitude    double precision not null,
  longitude   double precision not null,
  heading     double precision,
  speed       double precision,
  accuracy    double precision,
  location_at timestamptz not null default now()
);
alter table public.driver_live_locations enable row level security;

create table if not exists public.driver_location_points (
  id          bigint generated always as identity primary key,
  driver_id   uuid not null references public.profiles (id) on delete cascade,
  location    extensions.geography not null,
  heading     double precision,
  speed       double precision,
  accuracy    double precision,
  recorded_at timestamptz not null default now()
);
alter table public.driver_location_points enable row level security;
create index if not exists driver_location_points_driver_time
  on public.driver_location_points (driver_id, recorded_at);

-- Stores one position for [p_driver]: live row, one track point, and the
-- "Ride Partner is at the pick-up" flag for every in-progress ride nearby.
create or replace function public.record_driver_location(
  p_driver uuid, p_lat double precision, p_lng double precision,
  p_heading double precision, p_speed double precision, p_accuracy double precision)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_pt extensions.geography;
begin
  if p_lat is null or p_lng is null then return; end if;
  v_pt := public.make_point(p_lat, p_lng);

  insert into public.driver_live_locations as l
         (driver_id, latitude, longitude, heading, speed, accuracy, location_at)
  values (p_driver, p_lat, p_lng, p_heading, p_speed, p_accuracy, now())
  on conflict (driver_id) do update
     set latitude = excluded.latitude, longitude = excluded.longitude,
         heading = excluded.heading, speed = excluded.speed,
         accuracy = excluded.accuracy, location_at = now();

  insert into public.driver_location_points (driver_id, location, heading, speed, accuracy)
  values (p_driver, v_pt, p_heading, p_speed, p_accuracy);

  -- Within 150 m of a pick-up before pick-up: that rider is told once.
  update public.ride_requests r
     set driver_at_pickup_at = now()
   where r.driver_id = p_driver
     and r.status = 'in_progress'
     and r.picked_up_at is null
     and r.driver_at_pickup_at is null
     and r.pickup_location is not null
     and extensions.st_dwithin(v_pt, r.pickup_location, 150);
end;
$$;
revoke all on function public.record_driver_location(uuid, double precision, double precision, double precision, double precision, double precision)
  from public, anon, authenticated;

-- GPS distance the driver covered between two times (skips jumps > ~100 mph).
create or replace function public.ride_gps_meters(p_driver uuid, p_from timestamptz, p_to timestamptz)
returns double precision
language sql
stable
security definer
set search_path to ''
as $$
  select coalesce(sum(case when x.seg / greatest(x.secs, 1) > 45 then 0 else x.seg end), 0)
    from (select extensions.st_distance(p.location, lag(p.location) over w) as seg,
                 extract(epoch from p.recorded_at - lag(p.recorded_at) over w) as secs
            from public.driver_location_points p
           where p.driver_id = p_driver
             and p_from is not null
             and p.recorded_at between p_from and coalesce(p_to, now())
          window w as (order by p.recorded_at)) x
   where x.seg is not null;
$$;
revoke all on function public.ride_gps_meters(uuid, timestamptz, timestamptz) from public, anon, authenticated;

-- update_driver_location(...) → {status, rides}: one call per tick for all
-- the driver's in-progress rides.
create or replace function public.update_driver_location(
  latitude double precision, longitude double precision,
  heading double precision default null, speed double precision default null,
  accuracy double precision default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_rides int;
begin
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;
  perform public.check_lat_lng(update_driver_location.latitude, update_driver_location.longitude, true);
  select count(*) into v_rides from public.ride_requests r
   where r.driver_id = v_uid and r.status = 'in_progress';
  if v_rides = 0 then
    raise sqlstate 'PT409' using message = 'ride_not_in_progress';
  end if;
  perform public.record_driver_location(v_uid,
    update_driver_location.latitude, update_driver_location.longitude,
    update_driver_location.heading, update_driver_location.speed, update_driver_location.accuracy);
  return jsonb_build_object('status', 'ok', 'rides', v_rides);
end;
$$;
revoke all on function public.update_driver_location(double precision, double precision, double precision, double precision, double precision) from public, anon;
grant execute on function public.update_driver_location(double precision, double precision, double precision, double precision, double precision) to authenticated, service_role;

-- Older app builds: same driver track, checked against the given ride.
create or replace function public.update_ride_location(
  "requestId" uuid, latitude double precision, longitude double precision,
  heading double precision default null, speed double precision default null,
  accuracy double precision default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.ride_requests;
begin
  perform public.check_lat_lng(update_ride_location.latitude, update_ride_location.longitude, true);
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;
  if update_ride_location."requestId" is null then
    raise sqlstate 'PT400' using message = 'missing_field', detail = 'requestId';
  end if;
  select * into v_row from public.ride_requests r
   where r.id = update_ride_location."requestId" and r.driver_id = v_uid;
  if not found then raise sqlstate 'PT404' using message = 'ride_not_found'; end if;
  if v_row.status <> 'in_progress' then
    raise sqlstate 'PT409' using message = 'ride_not_in_progress', detail = v_row.status::text;
  end if;
  perform public.record_driver_location(v_uid,
    update_ride_location.latitude, update_ride_location.longitude,
    update_ride_location.heading, update_ride_location.speed, update_ride_location.accuracy);
  return jsonb_build_object(
    'status', 'ok',
    'distanceMiles', round((public.ride_gps_meters(v_uid, v_row.picked_up_at, now()) / 1609.344)::numeric, 2));
end;
$$;

-- start_ride / mark_picked_up / complete_ride: their position goes on the
-- driver track; complete_ride takes the ride's distance from it.
do $$
declare
  v_def text;
  v_new text;
begin
  v_def := pg_get_functiondef('public.start_ride(uuid, double precision, double precision)'::regprocedure);
  if v_def not like '%record_driver_location%' then
    v_new := replace(v_def,
      'insert into public.ride_location_points (request_id, location) values (v_row.id, v_pt);',
      'perform public.record_driver_location(v_uid, start_ride.latitude, start_ride.longitude, null, null, null);');
    if v_new = v_def then raise exception 'start_ride patch did not match'; end if;
    execute v_new;
  end if;

  select pg_get_functiondef(p.oid) into v_def from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'mark_picked_up';
  if v_def not like '%record_driver_location%' then
    v_new := replace(v_def,
      'insert into public.ride_location_points (request_id, location) values (v_row.id, v_pt);',
      'perform public.record_driver_location(v_uid, mark_picked_up.latitude, mark_picked_up.longitude, null, null, null);');
    if v_new = v_def then raise exception 'mark_picked_up patch did not match'; end if;
    execute v_new;
  end if;

  v_def := pg_get_functiondef('public.complete_ride(uuid, double precision, double precision)'::regprocedure);
  if v_def not like '%record_driver_location%' then
    v_new := replace(v_def,
      'insert into public.ride_location_points (request_id, location) values (v_row.id, v_pt);',
      'perform public.record_driver_location(v_uid, complete_ride.latitude, complete_ride.longitude, null, null, null);');
    v_new := replace(v_new,
      'set status = ''completed'', completed_at = now(), updated_at = now(),',
      'set status = ''completed'', completed_at = now(), updated_at = now(),
         distance_meters = greatest(coalesce(t.distance_meters, 0),
                                    public.ride_gps_meters(v_uid, v_row.picked_up_at, now())),');
    v_new := replace(v_new,
      'delete from public.ride_location_points where recorded_at < now() - interval ''30 days'';',
      'delete from public.ride_location_points where recorded_at < now() - interval ''30 days'';
  delete from public.driver_location_points where recorded_at < now() - interval ''30 days'';');
    if v_new = v_def or v_new not like '%ride_gps_meters%' or v_new not like '%driver_location_points%' then
      raise exception 'complete_ride patch did not match';
    end if;
    execute v_new;
  end if;
end $$;

-- get_ride_tracking: the driver's live position, live distance and the
-- ride's slice of the driver track.
do $$
declare
  v_def text := pg_get_functiondef('public.get_ride_tracking(uuid, boolean)'::regprocedure);
  v_new text;
begin
  if v_def like '%driver_live_locations%' then return; end if;
  v_new := replace(v_def,
    '  v_live  boolean;
begin',
    '  v_live  boolean;
  v_drv   public.driver_live_locations;
begin');
  v_new := replace(v_new,
    '  v_dist := case when coalesce(v_trk.distance_meters, 0) > 0 then v_trk.distance_meters else v_row.distance_meters end;',
    '  v_dist := case when coalesce(v_trk.distance_meters, 0) > 0 then v_trk.distance_meters else v_row.distance_meters end;

  -- One track per driver: live position and distance come from it.
  if v_row.status = ''in_progress'' and v_row.driver_id is not null then
    select * into v_drv from public.driver_live_locations d where d.driver_id = v_row.driver_id;
    if v_drv.driver_id is not null and v_drv.location_at >= v_row.started_at
       and (v_trk.location_at is null or v_drv.location_at > v_trk.location_at) then
      v_trk.latitude    := v_drv.latitude;
      v_trk.longitude   := v_drv.longitude;
      v_trk.heading     := v_drv.heading;
      v_trk.speed       := v_drv.speed;
      v_trk.location_at := v_drv.location_at;
    end if;
    if v_row.picked_up_at is not null then
      v_dist := greatest(coalesce(v_trk.distance_meters, 0),
                         public.ride_gps_meters(v_row.driver_id, v_row.picked_up_at, now()));
      if v_dist = 0 then v_dist := v_row.distance_meters; end if;
    end if;
  end if;');
  v_new := replace(v_new,
    'from public.ride_location_points pt where pt.request_id = v_row.id), ''[]''::jsonb) end',
    'from (select d.location, d.recorded_at
                                   from public.driver_location_points d
                                  where d.driver_id = v_row.driver_id
                                    and v_row.started_at is not null
                                    and d.recorded_at between v_row.started_at
                                        and coalesce(v_row.completed_at, v_row.cancelled_at, now())
                                 union all
                                 select o.location, o.recorded_at
                                   from public.ride_location_points o
                                  where o.request_id = v_row.id) pt), ''[]''::jsonb) end');
  if v_new not like '%v_drv   public.driver_live_locations%'
     or v_new not like '%ride_gps_meters%'
     or v_new not like '%from public.driver_location_points d%' then
    raise exception 'get_ride_tracking patch did not match';
  end if;
  execute v_new;
end $$;

-- 3 ── "Still want to accept?" ─────────────────────────────────────────────

-- pickup_distance_from_me(requestId | askId, latitude, longitude) → {miles}
create or replace function public.pickup_distance_from_me(
  "requestId" uuid default null, "askId" uuid default null,
  latitude double precision default null, longitude double precision default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_req  public.ride_requests;
  v_ask  public.ride_asks;
  v_ride jsonb;
  v_loc  extensions.geography;
begin
  perform public.require_driver(v_uid);
  perform public.check_lat_lng(pickup_distance_from_me.latitude, pickup_distance_from_me.longitude, true);

  if pickup_distance_from_me."requestId" is not null then
    select * into v_req from public.ride_requests r where r.id = pickup_distance_from_me."requestId";
    if not found or v_req.parent_id = v_uid or v_req.status <> 'open'
       or not (public.driver_is_eligible(v_uid, v_req)
               or exists (select 1 from public.ride_request_notifications n
                           where n.request_id = v_req.id and n.driver_id = v_uid)) then
      raise sqlstate 'PT404' using message = 'ride_request_not_found';
    end if;
    v_loc := v_req.pickup_location;
  elsif pickup_distance_from_me."askId" is not null then
    select * into v_ask from public.ride_asks a where a.id = pickup_distance_from_me."askId";
    if not found then raise sqlstate 'PT404' using message = 'ride_ask_not_found'; end if;
    perform public.require_group_member(v_ask.group_id);
    v_ride := v_ask.rides -> 0;
    if jsonb_typeof(v_ride -> 'pickupAddress') = 'object' then
      v_loc := public.make_point((v_ride -> 'pickupAddress' ->> 'latitude')::double precision,
                                 (v_ride -> 'pickupAddress' ->> 'longitude')::double precision);
    elsif nullif(v_ride ->> 'pickupAddressId', '') is not null then
      select a.location into v_loc from public.addresses a
       where a.id = (v_ride ->> 'pickupAddressId')::uuid and a.user_id = v_ask.parent_id;
    end if;
    if v_loc is null then
      select a.location into v_loc from public.addresses a
       where a.user_id = v_ask.parent_id and a.is_default;
    end if;
  else
    raise sqlstate 'PT400' using message = 'missing_field', detail = 'requestId or askId';
  end if;

  if v_loc is null then return jsonb_build_object('miles', null); end if;
  return jsonb_build_object('miles', round((extensions.st_distance(
           public.make_point(pickup_distance_from_me.latitude, pickup_distance_from_me.longitude),
           v_loc) / 1609.344)::numeric, 1));
end;
$$;
revoke all on function public.pickup_distance_from_me(uuid, uuid, double precision, double precision) from public, anon;
grant execute on function public.pickup_distance_from_me(uuid, uuid, double precision, double precision) to authenticated, service_role;
