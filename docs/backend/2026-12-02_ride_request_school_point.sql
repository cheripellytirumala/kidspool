-- The member's own request (ride_request_json) also gives the school's
-- address and point, so the chat's ride details can map pick-up → school.
-- Only "school" changes (its old id / name keys stay).

CREATE OR REPLACE FUNCTION public.ride_request_json(rr ride_requests)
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
                                         'id', k.id, 'firstName', k.first_name, 'lastName', k.last_name,
                                         'photoPath', k.photo_path, 'needsBooster', k.needs_booster)
                                       order by k.created_at)
                                        from public.ride_request_kids rk
                                        join public.kids k on k.id = rk.kid_id
                                       where rk.request_id = rr.id), '[]'::jsonb),
    'pickupAt',             rr.pickup_at,
    'estimatedDropoffAt',   rr.estimated_dropoff_at,
    'expiresAt',            rr.pickup_at - interval '1 hour',
    'timeZone',             rr.time_zone,
    'pickupDate',           to_char(rr.pickup_at at time zone rr.time_zone, 'YYYY-MM-DD'),
    'pickupTime',           to_char(rr.pickup_at at time zone rr.time_zone, 'HH24:MI'),
    'estimatedDropoffTime', to_char(rr.estimated_dropoff_at at time zone rr.time_zone, 'HH24:MI'),
    'pickupAddress',        jsonb_build_object(
                              'addressId',    rr.pickup_address_id,
                              'label',        rr.pickup_label,
                              'addressLine1', rr.pickup_address_line1,
                              'addressLine2', rr.pickup_address_line2,
                              'city',         rr.pickup_city,
                              'state',        rr.pickup_state,
                              'zip',          rr.pickup_zip,
                              'latitude',     extensions.st_y(rr.pickup_location::extensions.geometry),
                              'longitude',    extensions.st_x(rr.pickup_location::extensions.geometry)),
    'distanceMiles',        round((rr.distance_meters / 1609.344)::numeric, 1),
    'seatsNeeded',          rr.seats_needed,
    'needsBooster',         rr.needs_booster,
    'note',                 rr.note,
    'requireApproval',      rr.require_approval,
    'confirmedAt',          rr.confirmed_at,
    'driverCancelledAt',    rr.driver_cancelled_at,
    'startedAt',            rr.started_at,
    'pickedUpAt',           rr.picked_up_at,
    'completedAt',          rr.completed_at,
    'missedAt',             rr.missed_at,
    'cancelledAt',          rr.cancelled_at,
    'createdAt',            rr.created_at
  );
$function$;
