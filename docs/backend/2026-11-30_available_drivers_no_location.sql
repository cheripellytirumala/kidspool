-- Every Ride Partner who is Available right now can be seen and asked for a
-- ride, with no location restriction:
--  * get_families_near_me lists Available partners even when the rider has
--    no home address yet (families sharing a place still need one, and stay
--    within the search radius).
--  * create_ride_request notifies every Available partner (eligible_driver_ids
--    no longer checks distance or needs the driver's home address). Seat /
--    booster checks still apply.
--  * invite_to_ride_request no longer needs the rider's address to invite an
--    Available partner.

CREATE OR REPLACE FUNCTION public.eligible_driver_ids(p_uid uuid, p_location geography, p_seats integer, p_booster boolean)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p.id
    from public.profiles p
    left join public.vehicles v on v.owner_id = p.id
   where p.role = 'parent'
     and p.onboarding_status = 'approved'
     and p.driver_status = 'approved'
     and public.driver_is_available(p.id)
     and p.id <> p_uid
     and (v.owner_id is null
          or (v.kid_seats >= p_seats and (not p_booster or v.has_booster)));
$function$;

CREATE OR REPLACE FUNCTION public.get_families_near_me("schoolId" uuid DEFAULT NULL::uuid, "radiusMiles" double precision DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid    uuid := auth.uid();
  v_home   extensions.geography;
  v_radius double precision := public.search_radius_m();
begin
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;

  -- May be null: Available Ride Partners are still listed.
  select a.location into v_home
    from public.addresses a
   where a.user_id = v_uid and a.is_default;

  return coalesce((
    with my_schools as (
      select distinct k.school_id
        from public.kids k
       where k.parent_id = v_uid
         and k.school_id is not null
         and (get_families_near_me."schoolId" is null or k.school_id = get_families_near_me."schoolId")
    ),
    my_activities as (
      select distinct a.place_key, a.name
        from public.kid_activities a
       where a.parent_id = v_uid
         and get_families_near_me."schoolId" is null
    ),
    their_kids as (
      select k.*, (k.school_id in (select school_id from my_schools)) as same_school
        from public.kids k
       where k.parent_id <> v_uid
         and (k.school_id in (select school_id from my_schools)
              or exists (select 1 from public.kid_activities a
                          join my_activities ma on ma.place_key = a.place_key
                         where a.kid_id = k.id))
    ),
    shared as (
      select p.id, p.first_name, p.last_name,
             (p.driver_status::text = 'approved') as gives_rides,
             (select a.location from public.addresses a
               where a.user_id = p.id and a.is_default) as home,
             jsonb_agg(distinct jsonb_build_object(
               'firstName',  tk.first_name,
               'schoolId',   case when tk.same_school then s.id end,
               'schoolName', case when tk.same_school then s.name end)) as kids,
             coalesce((select jsonb_agg(distinct jsonb_build_object(
                                'id', 'activity:' || ma.place_key, 'name', ma.name))
                         from public.kid_activities a
                         join my_activities ma on ma.place_key = a.place_key
                        where a.parent_id = p.id), '[]'::jsonb) as activities
        from their_kids tk
        join public.profiles p on p.id = tk.parent_id
        left join public.schools s on s.id = tk.school_id
       where p.role::text = 'parent'
         and p.onboarding_status::text = 'approved'
       group by p.id, p.first_name, p.last_name, p.driver_status
    ),
    shared_near as (
      select s.* from shared s
       where v_home is not null
         and s.home is not null
         and extensions.st_dwithin(v_home, s.home, v_radius)
    ),
    -- Ride Partners with "Available" on right now, anywhere.
    online as (
      select p.id, p.first_name, p.last_name,
             true as gives_rides,
             (select a.location from public.addresses a
               where a.user_id = p.id and a.is_default) as home,
             '[]'::jsonb as kids,
             '[]'::jsonb as activities
        from public.profiles p
       where p.id <> v_uid
         and p.role::text = 'parent'
         and p.onboarding_status::text = 'approved'
         and public.driver_is_online(p.id)
         and get_families_near_me."schoolId" is null
         and p.id not in (select id from shared_near)
    ),
    fam as (
      select s.*, true as is_shared from shared_near s
      union all
      select o.*, false as is_shared from online o
    )
    select jsonb_agg(jsonb_build_object(
             'id',            f.id,
             'firstName',     coalesce(f.first_name, ''),
             'lastInitial',   left(coalesce(f.last_name, ''), 1),
             'initials',      public.person_initials(f.first_name, f.last_name),
             'givesRides',    f.gives_rides,
             'available',     public.driver_is_online(f.id),
             'kids',          f.kids,
             'activities',    f.activities,
             'distanceMiles', case when f.home is null or v_home is null then null
                              else round((extensions.st_distance(v_home, f.home) / 1609.344)::numeric, 1) end
           ) order by extensions.st_distance(v_home, f.home) nulls last, f.first_name)
      from fam f
  ), '[]'::jsonb);
end;
$function$;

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
       -- Nearby families, or a Ride Partner who is Available right now
       -- (anywhere).
       and ((v_home is not null
             and a.location is not null
             and extensions.st_dwithin(a.location, v_home, public.search_radius_m()))
            or public.driver_is_online(p.id))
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
