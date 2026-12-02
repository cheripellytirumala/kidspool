-- Asking for a ride: how far each family / Ride Partner lives from this
-- ride's pick-up point ("2.4 mi from pickup").
-- get_families_near_me takes the pick-up (pickupLatitude/pickupLongitude,
-- or one of the caller's saved addresses as pickupAddressId) and returns
-- pickupMiles = pick-up → their home. With a pick-up the list is nearest to
-- it first. distanceMiles (home → home) is unchanged.

drop function if exists public.get_families_near_me(uuid, double precision);

CREATE OR REPLACE FUNCTION public.get_families_near_me(
  "schoolId" uuid DEFAULT NULL::uuid,
  "radiusMiles" double precision DEFAULT 10,
  "pickupLatitude" double precision DEFAULT NULL,
  "pickupLongitude" double precision DEFAULT NULL,
  "pickupAddressId" uuid DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid    uuid := auth.uid();
  v_home   extensions.geography;
  v_pickup extensions.geography;
  v_radius double precision := public.search_radius_m();
begin
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;

  -- May be null: Available Ride Partners are still listed.
  select a.location into v_home
    from public.addresses a
   where a.user_id = v_uid and a.is_default;

  -- The ride's pick-up point, when asking for a ride.
  if get_families_near_me."pickupLatitude" is not null
     and get_families_near_me."pickupLongitude" is not null then
    perform public.check_lat_lng(get_families_near_me."pickupLatitude",
                                 get_families_near_me."pickupLongitude", true);
    v_pickup := public.make_point(get_families_near_me."pickupLatitude",
                                  get_families_near_me."pickupLongitude");
  elsif get_families_near_me."pickupAddressId" is not null then
    select a.location into v_pickup
      from public.addresses a
     where a.id = get_families_near_me."pickupAddressId" and a.user_id = v_uid;
  end if;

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
             public.can_give_rides(p.id) as gives_rides,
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
                              else round((extensions.st_distance(v_home, f.home) / 1609.344)::numeric, 1) end,
             'pickupMiles',   case when f.home is null or v_pickup is null then null
                              else round((extensions.st_distance(v_pickup, f.home) / 1609.344)::numeric, 1) end
           ) order by extensions.st_distance(coalesce(v_pickup, v_home), f.home) nulls last, f.first_name)
      from fam f
  ), '[]'::jsonb);
end;
$function$;

revoke all on function public.get_families_near_me(uuid, double precision, double precision, double precision, uuid) from public, anon;
grant execute on function public.get_families_near_me(uuid, double precision, double precision, double precision, uuid) to authenticated, service_role;
