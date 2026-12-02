-- Server-side ride pushes that used to be (or weren't) on the phone:
--  * "<driver> is almost there 🚗"      parent, driver ~N min from pick-up
--  * "<kids> almost at <dest> 🏫"        parent, ~N min from drop-off
--  * "Ride in 30 min" reminders          driver AND parent, before pick-up
-- N and the reminder lead come from app_settings:
--   driver_near_minutes (5), ride_reminder_minutes (30).
-- Each fires once per ride (a timestamp on ride_requests), goes out as an
-- FCM push from ride_requests_push and shows in get_my_notifications (the
-- in-app list and banner).
-- ETA = straight-line metres × 1.3 at ~20 mph, as the app's minutesToGo.

insert into public.app_settings (key, value, description) values
  ('driver_near_minutes', 5,
   'Push "almost there" when the Ride Partner is about this many minutes from the pick-up / drop-off'),
  ('ride_reminder_minutes', 30,
   'Remind the Ride Partner and the member this many minutes before a booked pick-up')
on conflict (key) do nothing;

alter table public.ride_requests
  add column if not exists near_pickup_notified_at  timestamptz,
  add column if not exists near_dropoff_notified_at timestamptz,
  add column if not exists reminder_sent_at         timestamptz;

-- Minutes to drive [p_meters] (same model as the app).
create or replace function public.ride_eta_minutes(p_meters double precision)
returns double precision language sql immutable set search_path to '' as $$
  select p_meters * 1.3 / (20 * 1609.344 / 60);
$$;

create or replace function pg_temp.patch(p_sig text, p_old text, p_new text)
returns void language plpgsql as $$
declare d text;
begin
  d := pg_get_functiondef(p_sig::regprocedure);
  if position(p_old in d) = 0 then
    raise exception 'patch target not found in %: %', p_sig, left(p_old, 80);
  end if;
  execute replace(d, p_old, p_new);
end $$;

-- 1. Every driver GPS fix: flag "almost there" once per ride. -------------
select pg_temp.patch(
  'public.record_driver_location(uuid, double precision, double precision, double precision, double precision, double precision)',
$o$     and extensions.st_dwithin(v_pt, r.pickup_location, 150);
end;$o$,
$n$     and extensions.st_dwithin(v_pt, r.pickup_location, 150);

  -- ~N min from the pick-up (not already there).
  update public.ride_requests r
     set near_pickup_notified_at = now()
   where r.driver_id = p_driver
     and r.status = 'in_progress'
     and r.picked_up_at is null
     and r.driver_at_pickup_at is null
     and r.near_pickup_notified_at is null
     and r.pickup_location is not null
     and not extensions.st_dwithin(v_pt, r.pickup_location, 150)
     and public.ride_eta_minutes(extensions.st_distance(v_pt, r.pickup_location))
         <= coalesce((select s.value from public.app_settings s
                       where s.key = 'driver_near_minutes'), 5);

  -- ~N min from the drop-off, riders on board.
  update public.ride_requests r
     set near_dropoff_notified_at = now()
   where r.driver_id = p_driver
     and r.status = 'in_progress'
     and r.picked_up_at is not null
     and r.completed_at is null
     and r.near_dropoff_notified_at is null
     and public.ride_eta_minutes(extensions.st_distance(v_pt,
           coalesce(r.dropoff_location,
                    (select sc.location from public.schools sc where sc.id = r.school_id))))
         <= coalesce((select s.value from public.app_settings s
                       where s.key = 'driver_near_minutes'), 5);
end;$n$);

-- 2. Reminders: every minute, booked rides starting soon (once each). -----
create or replace function public.send_ride_reminders()
returns void language sql security definer set search_path to '' as $$
  update public.ride_requests r
     set reminder_sent_at = now()
   where r.status = 'confirmed'
     and r.driver_id is not null
     and r.started_at is null
     and r.reminder_sent_at is null
     and r.pickup_at > now()
     and r.pickup_at <= now() + make_interval(mins =>
           coalesce((select s.value from public.app_settings s
                      where s.key = 'ride_reminder_minutes'), 30)::int);
$$;
revoke all on function public.send_ride_reminders() from public, anon, authenticated;

select cron.unschedule(jobid) from cron.job where jobname = 'ride-reminders';
select cron.schedule('ride-reminders', '* * * * *', 'select public.send_ride_reminders()');

-- 3. The pushes (AFTER UPDATE on ride_requests). ---------------------------
select pg_temp.patch('public.ride_requests_push()',
$o$  return null;
exception when others then
  raise warning 'ride_requests_push failed: %', sqlerrm;$o$,
$n$  -- Driver ~N min from the pick-up → the member.
  if new.near_pickup_notified_at is not null and old.near_pickup_notified_at is null then
    n := public.ride_push_names(new.id);
    perform public.send_push(new.parent_id, 'driver_near', new.id,
      (n->>'driver') || ' is almost there 🚗',
      'About ' || coalesce((select s.value::int from public.app_settings s
                             where s.key = 'driver_near_minutes'), 5)
        || ' min to pick up ' || (n->>'kids') || '.');
  end if;

  -- ~N min from the drop-off → the member.
  if new.near_dropoff_notified_at is not null and old.near_dropoff_notified_at is null then
    n := public.ride_push_names(new.id);
    perform public.send_push(new.parent_id, 'almost_there', new.id,
      (n->>'kids') || ' almost at ' || (n->>'dest') || ' 🏫',
      'About ' || coalesce((select s.value::int from public.app_settings s
                             where s.key = 'driver_near_minutes'), 5)
        || ' min to go with ' || (n->>'driver') || '.');
  end if;

  -- Reminder before a booked pick-up → the Ride Partner and the member.
  if new.reminder_sent_at is not null and old.reminder_sent_at is null then
    n := public.ride_push_names(new.id);
    perform public.send_push(new.driver_id, 'drive_reminder', new.id,
      'You’re driving ' || (n->>'kids') || ' in '
        || greatest(1, ceil(extract(epoch from (new.pickup_at - now())) / 60))::int || ' min',
      'Pickup at ' || coalesce(nullif(new.pickup_label, ''), 'the pick-up') || ' · '
        || (n->>'when') || '. Tap Start ride when you leave.');
    perform public.send_push(new.parent_id, 'ride_reminder', new.id,
      (n->>'driver') || ' picks up ' || (n->>'kids') || ' in '
        || greatest(1, ceil(extract(epoch from (new.pickup_at - now())) / 60))::int || ' min',
      (n->>'when') || ' · to ' || (n->>'dest'));
  end if;

  return null;
exception when others then
  raise warning 'ride_requests_push failed: %', sqlerrm;$n$);

-- 4. Same events in the in-app list / banner. -----------------------------
select pg_temp.patch('public.get_my_notifications()',
$o$       where o.status in ('declined', 'auto_declined')
    )$o$,
$n$       where o.status in ('declined', 'auto_declined')
      -- Server-timed ride events --------------------------------------------
      union all
      select n.id, 'driver_near', n.near_pickup_notified_at,
             n.driver_name || ' is almost there 🚗',
             'A few minutes to pick up ' || n.kids || '.',
             false, n.driver_pid, n.driver_name, n.driver_initials
        from named n
       where n.parent_id = v_uid and n.near_pickup_notified_at is not null
      union all
      select n.id, 'almost_there', n.near_dropoff_notified_at,
             n.kids || ' almost at ' || n.school || ' 🏫',
             'A few minutes to go with ' || n.driver_name || '.',
             false, n.driver_pid, n.driver_name, n.driver_initials
        from named n
       where n.parent_id = v_uid and n.near_dropoff_notified_at is not null
      union all
      select n.id, 'ride_reminder', n.reminder_sent_at,
             n.driver_name || ' picks up ' || n.kids || ' soon',
             n.when_label || ' · to ' || n.school,
             false, n.driver_pid, n.driver_name, n.driver_initials
        from named n
       where n.parent_id = v_uid and n.reminder_sent_at is not null
      union all
      select n.id, 'drive_reminder', n.reminder_sent_at,
             'You’re driving ' || n.kids || ' soon',
             'Pickup at ' || coalesce(nullif(n.pickup_label, ''), 'the pick-up') || ' · ' || n.when_label,
             true, n.parent_id, n.parent_name, n.parent_initials
        from named n
       where n.driver_id = v_uid and n.reminder_sent_at is not null
    )$n$);

-- In-app "almost at …": the custom drop-off's name when there is one.
do $$
declare d text;
begin
  d := pg_get_functiondef('public.get_my_notifications()'::regprocedure);
  if position($o$n.kids || ' almost at ' || n.school || ' 🏫',$o$ in d) = 0 then
    raise exception 'target not found';
  end if;
  execute replace(d, $o$n.kids || ' almost at ' || n.school || ' 🏫',$o$,
                     $n$n.kids || ' almost at ' || coalesce(nullif(n.dropoff_label, ''), n.school) || ' 🏫',$n$);
end $$;
