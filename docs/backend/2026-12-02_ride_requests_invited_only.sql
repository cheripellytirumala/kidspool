-- A ride request reaches only the members the parent asks
-- (Families near you, a ride chat's "+ Ride", or a ride group's helper).
-- Before: create_ride_request notified (and pushed to) every available
-- driver, and driver_is_eligible let every available driver see and offer
-- on every open request.

-- 1. No broadcast: the request is created without notifying anyone.
--    The app then calls invite_to_ride_request for the chosen members.
CREATE OR REPLACE FUNCTION public.create_ride_request("kidIds" uuid[], "pickupDate" date, "pickupTime" text, "timeZone" text, "pickupAddressId" uuid DEFAULT NULL::uuid, "pickupAddress" jsonb DEFAULT NULL::jsonb, note text DEFAULT NULL::text, "repeatSchoolDays" boolean DEFAULT false, "requireApproval" boolean DEFAULT false, "dropoffAddress" jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid    uuid := auth.uid();
  v_tz     text := create_ride_request."timeZone";
  v_time   text := create_ride_request."pickupTime";
  v_kids   uuid[] := create_ride_request."kidIds";
  v_start  date := create_ride_request."pickupDate";
  p        public.ride_plan;
  v_note   text := nullif(trim(create_ride_request.note), '');
  v_series uuid := gen_random_uuid();
  v_dates  date[];
  v_d      date;
  v_at     timestamptz;
  v_id     uuid;
  v_ids    uuid[] := '{}';
begin
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;
  -- one create at a time per parent (stops double-tap duplicates)
  perform pg_advisory_xact_lock(hashtextextended('ride_request:' || v_uid::text, 0));
  perform public.expire_stale_ride_requests();

  p := public.ride_build_plan(v_uid, v_kids, v_start, v_time, v_tz,
                              create_ride_request."pickupAddressId", create_ride_request."pickupAddress", create_ride_request."dropoffAddress");

  if char_length(v_note) > 300 then
    raise sqlstate 'PT400' using message = 'invalid_field', detail = 'note (max 300 characters)';
  end if;

  if coalesce(create_ride_request."repeatSchoolDays", false) then
    v_dates := array[v_start] || array(
      select g::date
        from generate_series((v_start + 1)::timestamp, (v_start + 14)::timestamp, interval '1 day') g
       where extract(isodow from g) < 6
       order by g
       limit 4);
  else
    v_dates := array[v_start];
  end if;

  foreach v_d in array v_dates loop
    v_at := (v_d + v_time::time) at time zone v_tz;

    if exists (
      select 1
        from public.ride_requests r
        join public.ride_request_kids rk on rk.request_id = r.id
       where rk.kid_id = any(v_kids)
         and r.status in ('open', 'confirmed', 'in_progress')
         and r.pickup_at between v_at - interval '60 minutes' and v_at + interval '60 minutes'
    ) then
      raise sqlstate 'PT409' using message = 'duplicate_request', detail = v_d::text;
    end if;

    insert into public.ride_requests (
      series_id, parent_id, school_id, pickup_at, estimated_dropoff_at, time_zone,
      pickup_address_id, pickup_label, pickup_address_line1, pickup_address_line2,
      pickup_city, pickup_state, pickup_zip, pickup_location, distance_meters,
      seats_needed, needs_booster, note, require_approval,
      dropoff_label, dropoff_address_line1, dropoff_city, dropoff_state, dropoff_zip, dropoff_location
    ) values (
      v_series, v_uid, p.school_id, v_at, v_at + make_interval(secs => p.travel_seconds), v_tz,
      p.address_id, p.label, p.line1, p.line2,
      p.city, p.state, p.zip, p.location, p.distance_meters,
      p.seats_needed, p.needs_booster, v_note, coalesce(create_ride_request."requireApproval", false),
      p.dropoff_label, p.dropoff_line1, p.dropoff_city, p.dropoff_state, p.dropoff_zip, p.dropoff_location
    ) returning id into v_id;

    insert into public.ride_request_kids (request_id, kid_id)
    select v_id, k from unnest(v_kids) k;

    -- No one is notified here: only the members the parent invites
    -- (invite_to_ride_request) get the request and its push.

    v_ids := v_ids || v_id;
  end loop;

  return jsonb_build_object(
    'seriesId',             v_series,
    'eligibleDriversCount', public.count_eligible_drivers(v_uid, p.location, p.seats_needed, p.needs_booster),
    'requests',             (select jsonb_agg(public.ride_request_json(r) order by r.pickup_at)
                               from public.ride_requests r where r.id = any(v_ids))
  );
end;
$function$;

-- 2. Only invited members can see (get_open_requests), offer on
--    (offer_ride) or look up the distance of a request. "Available" is not
--    needed when the parent asked them directly.
CREATE OR REPLACE FUNCTION public.driver_is_eligible(p_driver uuid, rr ride_requests)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1
      from public.ride_request_notifications n
      join public.profiles p on p.id = n.driver_id
      left join public.vehicles v on v.owner_id = p.id
     where n.request_id = rr.id
       and n.driver_id = p_driver
       and n.invited_at is not null
       and p.id <> rr.parent_id
       and p.role = 'parent'
       and public.can_give_rides(p.id)
       and (v.owner_id is null
            or (v.kid_seats >= rr.seats_needed and (not rr.needs_booster or v.has_booster))));
$function$;

-- 3. Invite: nearby families, Ride Partners who are Available, or a member
--    the parent already has a ride chat with ("+ Ride" in that chat).
CREATE OR REPLACE FUNCTION public.invite_to_ride_request("requestIds" uuid[], "parentIds" uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid   uuid := auth.uid();
  v_home  extensions.geography;
  v_count int;
begin
  if v_uid is null then
    raise sqlstate 'PT401' using message = 'not_authenticated';
  end if;
  if coalesce(cardinality("requestIds"), 0) = 0
     or coalesce(cardinality("parentIds"), 0) = 0 then
    return jsonb_build_object('invited', 0);
  end if;
  if cardinality("requestIds") > 20 or cardinality("parentIds") > 50 then
    raise sqlstate 'PT400' using message = 'invalid_field',
      detail = 'requestIds (max 20) / parentIds (max 50)';
  end if;

  -- May be null: Available Ride Partners can be invited anyway.
  select a.location into v_home
    from public.addresses a
   where a.user_id = v_uid and a.is_default;

  with targets as (
    select p.id
      from public.profiles p
      left join public.addresses a on a.user_id = p.id and a.is_default
     where p.id = any("parentIds")
       and p.id <> v_uid
       and p.role = 'parent'
       and p.onboarding_status = 'approved'
       and ((v_home is not null
             and a.location is not null
             and extensions.st_dwithin(a.location, v_home, public.search_radius_m()))
            or public.driver_is_online(p.id)
            -- already in a ride chat together (either side)
            or exists (select 1
                         from public.ride_request_notifications n
                         join public.ride_requests r on r.id = n.request_id
                        where (r.parent_id = v_uid and n.driver_id = p.id)
                           or (r.parent_id = p.id and n.driver_id = v_uid)))
  ), ins as (
    insert into public.ride_request_notifications (request_id, driver_id, invited_at)
    select r.id, t.id, now()
      from public.ride_requests r
      cross join targets t
     where r.id = any("requestIds")
       and r.parent_id = v_uid
       and r.status = 'open'
    on conflict (request_id, driver_id) do update
      set invited_at = coalesce(public.ride_request_notifications.invited_at, now())
    returning driver_id
  )
  select count(distinct driver_id) into v_count from ins;

  return jsonb_build_object('invited', v_count);
end;
$function$;

-- 4. Group "I can help": the helper is invited on the request(s) created for
--    them (seen, so they get no push about their own offer), then offers.
CREATE OR REPLACE FUNCTION public.help_with_ride_ask("askId" uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid     uuid := auth.uid();
  v_ask     public.ride_asks;
  v_claims  text := current_setting('request.jwt.claims', true);
  v_sub     text := current_setting('request.jwt.claim.sub', true);
  v_ride    jsonb;
  v_created jsonb;
  v_ids     uuid[] := '{}';
  v_id      uuid;
begin
  perform public.require_driver(v_uid);

  select * into v_ask from public.ride_asks a where a.id = "askId" for update;
  if not found then raise sqlstate 'PT404' using message = 'ride_ask_not_found'; end if;
  perform public.require_group_member(v_ask.group_id);
  if v_ask.parent_id = v_uid then raise sqlstate 'PT409' using message = 'own_request'; end if;
  if v_ask.status = 'taken' then raise sqlstate 'PT409' using message = 'already_taken'; end if;
  if v_ask.status <> 'open' then raise sqlstate 'PT409' using message = 'request_not_open'; end if;

  -- Create the request(s) as the parent who asked (approval on).
  perform set_config('request.jwt.claims',
                     jsonb_build_object('sub', v_ask.parent_id::text, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v_ask.parent_id::text, true);
  for v_ride in select * from jsonb_array_elements(v_ask.rides) loop
    v_created := public.create_ride_request(
      array(select jsonb_array_elements_text(v_ride->'kidIds'))::uuid[],
      (v_ride->>'pickupDate')::date,
      v_ride->>'pickupTime',
      v_ride->>'timeZone',
      nullif(v_ride->>'pickupAddressId', '')::uuid,
      case when jsonb_typeof(v_ride->'pickupAddress') = 'object' then v_ride->'pickupAddress' end,
      v_ride->>'note',
      false,
      false,
      case when jsonb_typeof(v_ride->'dropoffAddress') = 'object' then v_ride->'dropoffAddress' end);
    v_ids := v_ids || array(
      select (r->>'id')::uuid from jsonb_array_elements(v_created->'requests') r);
  end loop;

  -- The helper is the only one asked on these requests.
  insert into public.ride_request_notifications (request_id, driver_id, invited_at, seen_at)
  select x, v_uid, now(), now() from unnest(v_ids) x
  on conflict (request_id, driver_id) do update
    set invited_at = coalesce(public.ride_request_notifications.invited_at, now());

  -- Back to the driver: offer on every day just created.
  perform set_config('request.jwt.claims', coalesce(v_claims, ''), true);
  perform set_config('request.jwt.claim.sub', coalesce(v_sub, ''), true);
  foreach v_id in array v_ids loop
    perform public.offer_ride(v_id, 'this');
  end loop;

  update public.ride_asks
     set status = 'taken', helper_id = v_uid, request_ids = v_ids, updated_at = now()
   where id = v_ask.id
  returning * into v_ask;

  perform public.send_ride_group_message(v_ask.group_id, 'I can help with this ride 🙌');

  return jsonb_build_object(
    'status',     'waiting_for_parent',
    'requestIds', to_jsonb(v_ids),
    'rideAsk',    public.ride_ask_json(v_ask, v_uid));
end;
$function$;
