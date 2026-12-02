-- A Ride Partner asked for a ride can judge if it's on their way:
--  * pickupAddress: the full address + point for members the parent invited
--    (before: only city/state until the ride was theirs).
--  * school: its address and point (drop-off when no custom one).
--  * yourHome: the Ride Partner's own home point (for the map).
--  * dropoffFromYouMiles: their home → the drop-off.
-- Requests reach only invited members (2026-12-02_ride_requests_invited_only).

CREATE OR REPLACE FUNCTION public.driver_request_json(rr ride_requests, p_driver uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'id',                   rr.id,
    'seriesId',             rr.series_id,
    'status',               rr.status,
    'school',               (select jsonb_build_object(
                                      'id', s.id, 'name', s.name,
                                      'addressLine1', s.address_line,
                                      'city', s.city, 'state', s.state, 'zip', s.zip,
                                      'latitude',  extensions.st_y(s.location::extensions.geometry),
                                      'longitude', extensions.st_x(s.location::extensions.geometry))
                               from public.schools s where s.id = rr.school_id),
    'dropoff',              public.ride_dropoff_json(rr),
    'kids',                 coalesce((select jsonb_agg(jsonb_build_object(
                                         'firstName',    k.first_name,
                                         'age',          extract(year from age(current_date, k.date_of_birth))::int,
                                         'needsBooster', k.needs_booster, 'needsCarSeat', k.needs_car_seat,
                                         -- health info only while the ride is confirmed / in progress
                                         'healthNotes',  case when m.mine and rr.status in ('confirmed', 'in_progress')
                                                              then k.health_notes end,
                                         'emergencyContact', case when m.mine and rr.status in ('confirmed', 'in_progress')
                                                                   and k.emergency_contact_name is not null
                                                              then jsonb_build_object('name', k.emergency_contact_name,
                                                                                      'phone', k.emergency_contact_phone) end)
                                       order by k.created_at)
                                        from public.ride_request_kids rk
                                        join public.kids k on k.id = rk.kid_id
                                       where rk.request_id = rr.id), '[]'::jsonb),
    'parent',               (select jsonb_build_object(
                                      'firstName', p.first_name,
                                      'lastName',  p.last_name,
                                      'initials',  public.person_initials(p.first_name, p.last_name),
                                      'phone',     case when m.mine then p.phone end)
                               from public.profiles p where p.id = rr.parent_id),
    'pickupAt',             rr.pickup_at,
    'estimatedDropoffAt',   rr.estimated_dropoff_at,
    'timeZone',             rr.time_zone,
    'pickupDate',           to_char(rr.pickup_at at time zone rr.time_zone, 'YYYY-MM-DD'),
    'pickupTime',           to_char(rr.pickup_at at time zone rr.time_zone, 'HH24:MI'),
    'estimatedDropoffTime', to_char(rr.estimated_dropoff_at at time zone rr.time_zone, 'HH24:MI'),
    'pickupAddress',        case when m.mine or m.invited then jsonb_build_object(
                                'label',        rr.pickup_label,
                                'addressLine1', rr.pickup_address_line1,
                                'addressLine2', rr.pickup_address_line2,
                                'city',         rr.pickup_city,
                                'state',        rr.pickup_state,
                                'zip',          rr.pickup_zip,
                                'latitude',     extensions.st_y(rr.pickup_location::extensions.geometry),
                                'longitude',    extensions.st_x(rr.pickup_location::extensions.geometry))
                            else jsonb_build_object('city', rr.pickup_city, 'state', rr.pickup_state) end,
    'yourHome',             (select jsonb_build_object(
                                      'latitude',  extensions.st_y(a.location::extensions.geometry),
                                      'longitude', extensions.st_x(a.location::extensions.geometry))
                               from public.addresses a
                              where a.user_id = p_driver and a.is_default and a.location is not null),
    'distanceFromYouMiles', (select round((extensions.st_distance(a.location, rr.pickup_location) / 1609.344)::numeric, 1)
                               from public.addresses a where a.user_id = p_driver and a.is_default),
    'dropoffFromYouMiles',  (select round((extensions.st_distance(a.location,
                                       coalesce(rr.dropoff_location,
                                                (select s.location from public.schools s where s.id = rr.school_id)))
                                     / 1609.344)::numeric, 1)
                               from public.addresses a where a.user_id = p_driver and a.is_default),
    'tripMiles',            round((rr.distance_meters / 1609.344)::numeric, 1),
    'seatsNeeded',          rr.seats_needed,
    'needsBooster',         rr.needs_booster,
    'note',                 rr.note,
    'requireApproval',      rr.require_approval,
    'confirmedAt',          rr.confirmed_at,
    'startedAt',            rr.started_at,
    'pickedUpAt',           rr.picked_up_at,
    'completedAt',          rr.completed_at,
    'missedAt',             rr.missed_at
  )
  from (select (rr.driver_id = p_driver and rr.status in ('confirmed', 'in_progress', 'completed')) as mine,
               exists (select 1 from public.ride_request_notifications n
                        where n.request_id = rr.id and n.driver_id = p_driver
                          and n.invited_at is not null) as invited) m;
$function$;
