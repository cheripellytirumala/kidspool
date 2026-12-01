-- Ride Partner notifications that were missing from get_my_notifications
-- (so the driver never got a banner or a phone notification for them):
--
--   drive_booked    the member accepted the driver's offer (ride booked)
--   drive_cancelled the member cancelled a ride before it started, after the
--                   driver had it booked or had offered to drive it
--
-- ride_request (new request) and offer_declined were already listed; the app
-- now shows all four as alerts too. Idempotent.

do $$
declare
  v_def text := pg_get_functiondef('public.get_my_notifications()'::regprocedure);
  v_new text;
begin
  if v_def like '%drive_booked%' then return; end if;
  v_new := regexp_replace(v_def,
    'union all\s+select n\.id, ''offer_declined''',
    $sql$union all
      select n.id, 'drive_booked', n.confirmed_at,
             n.parent_name || ' accepted your offer 🎉',
             'You’re driving ' || n.kids || ' · ' || n.when_label,
             true, n.parent_id, n.parent_name, n.parent_initials
        from named n
       where n.driver_id = v_uid and n.parent_id <> v_uid
         and n.confirmed_at is not null
      union all
      select n.id, 'drive_cancelled', n.cancelled_at,
             n.parent_name || ' cancelled the ride',
             n.kids || ' · ' || n.when_label || ' · you don’t need to drive it',
             true, n.parent_id, n.parent_name, n.parent_initials
        from named n
       where n.status = 'cancelled' and n.started_at is null
         and n.cancelled_at is not null and n.parent_id <> v_uid
         and n.cancelled_by is distinct from v_uid
         and (n.driver_id = v_uid
              or exists (select 1 from public.ride_offers o
                          where o.request_id = n.id and o.driver_id = v_uid
                            and o.status in ('pending', 'approved')))
      union all select n.id, 'offer_declined'$sql$);
  if v_new = v_def then raise exception 'get_my_notifications patch did not match'; end if;
  execute v_new;
end $$;
