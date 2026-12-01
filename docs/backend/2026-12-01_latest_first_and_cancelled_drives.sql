-- 1. Newest first: open requests (Ride Partner), the member's own requests /
--    upcoming rides, and the driver's upcoming drives and pending offers are
--    ordered by when they were asked for (newest on top) instead of by
--    pick-up time. Past lists stay "most recent ride first".
-- 2. A ride the member cancelled or ended after it started stays visible to
--    the Ride Partner: in their past drives, and on the trip screen (as
--    "Cancelled") for 3 hours.
-- Idempotent.

do $$
declare
  v_fn  text;
  v_def text;
  v_new text;
begin
  foreach v_fn in array array['get_open_requests', 'get_my_ride_requests', 'get_my_drives'] loop
    select pg_get_functiondef(p.oid) into v_def
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = v_fn;
    -- Only the ascending "order by r.pickup_at)" (upcoming / open lists).
    v_new := regexp_replace(v_def, 'order by r\.pickup_at\)', 'order by r.created_at desc)', 'g');
    if v_new <> v_def then execute v_new; end if;
  end loop;

  -- Driver's past drives: also rides cancelled after they started.
  select pg_get_functiondef(p.oid) into v_def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'get_my_drives';
  if v_def not like '%status = ''cancelled'' and r.started_at is not null%' then
    v_new := regexp_replace(v_def,
      'r\.driver_id = v_uid and r\.status in \(''completed'', ''missed''\)',
      'r.driver_id = v_uid and (r.status in (''completed'', ''missed'')
                                  or (r.status = ''cancelled'' and r.started_at is not null))');
    if v_new = v_def then raise exception 'get_my_drives past patch did not match'; end if;
    execute v_new;
  end if;

  -- Trip screen: riders cancelled / ended in the last 3 hours stay listed.
  v_def := pg_get_functiondef('public.get_my_trip(uuid)'::regprocedure);
  if v_def not like '%r.status = ''cancelled''%' then
    v_new := replace(v_def,
      '            or (r.status = ''completed''',
      '            or (r.status = ''cancelled''
                and r.started_at is not null
                and r.cancelled_at > now() - interval ''3 hours''
                and r.pickup_at between v_anchor.pickup_at - interval ''60 minutes''
                                    and v_anchor.pickup_at + interval ''60 minutes'')
            or (r.status = ''completed''');
    if v_new = v_def then raise exception 'get_my_trip patch did not match'; end if;
    execute v_new;
  end if;
end $$;
