-- get_my_trip(requestId) → [get_ride_tracking(...), …]
--
-- The Ride Partner's whole trip in ONE call, for the driver's live screen:
-- every rider they're driving around the same time as [requestId] (booked or
-- on the road, pick-ups within an hour of it), plus riders of that trip
-- already dropped off in the last 3 hours. Each item is the same JSON as
-- get_ride_tracking (without the path), ordered by pick-up time, so rider
-- numbers stay the same on every refresh. Only the driver of [requestId] can
-- call it. Idempotent.

create or replace function public.get_my_trip("requestId" uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_anchor public.ride_requests;
begin
  if v_uid is null then raise sqlstate 'PT401' using message = 'not_authenticated'; end if;
  if get_my_trip."requestId" is null then
    raise sqlstate 'PT400' using message = 'missing_field', detail = 'requestId';
  end if;

  select * into v_anchor from public.ride_requests r
   where r.id = get_my_trip."requestId" and r.driver_id = v_uid;
  if not found then raise sqlstate 'PT404' using message = 'ride_not_found'; end if;

  return coalesce((
    select jsonb_agg(public.get_ride_tracking(r.id, false) order by r.pickup_at, r.id)
      from public.ride_requests r
     where r.driver_id = v_uid
       and (r.id = v_anchor.id
            or r.status = 'in_progress'
            or (r.status = 'confirmed'
                and r.pickup_at between v_anchor.pickup_at - interval '60 minutes'
                                    and v_anchor.pickup_at + interval '60 minutes')
            or (r.status = 'completed'
                and r.completed_at > now() - interval '3 hours'
                and r.pickup_at between v_anchor.pickup_at - interval '60 minutes'
                                    and v_anchor.pickup_at + interval '60 minutes'))
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.get_my_trip(uuid) from public, anon;
grant execute on function public.get_my_trip(uuid) to authenticated, service_role;
