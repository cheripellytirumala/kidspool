-- Instant booking: when an invited Ride Partner taps "Yes, I can help" the
-- ride is booked right away — the member who asked doesn't approve it.
-- Switch: app_settings.ride_offer_needs_approval
--   0 (default) = instant booking; 1 = the member accepts / declines offers.
--
-- Patches the live functions in place (each replace is checked):
--  * offer_ride: books at once (offer inserted 'approved', so the
--    "offered to drive · accept or decline" push isn't sent).
--  * ride_requests_push: an instant booking tells the member
--    "<driver> will drive <kids>" instead of telling the driver
--    "<member> accepted your offer".
--  * get_my_notifications: same wording for the driver's in-app list.
--  * help_with_ride_ask: reports 'confirmed' when the ride got booked.

insert into public.app_settings (key, value, description) values
  ('ride_offer_needs_approval', 0,
   'Ride offers: 0 = booked as soon as the invited Ride Partner says yes; 1 = the member must accept the offer')
on conflict (key) do nothing;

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

-- offer_ride ----------------------------------------------------------------
select pg_temp.patch('public.offer_ride(uuid, text)',
$o$  v_auto := false;  -- parents always accept or decline (QA #4)$o$,
$n$  -- Instant booking unless app_settings asks for the member's approval.
  v_auto := coalesce((select s.value from public.app_settings s
                       where s.key = 'ride_offer_needs_approval'), 0) = 0;$n$);

select pg_temp.patch('public.offer_ride(uuid, text)',
$o$    insert into public.ride_offers (group_id, request_id, driver_id)
    values (v_group, r.id, v_uid)
    returning id into v_offer;$o$,
$n$    insert into public.ride_offers (group_id, request_id, driver_id, status)
    values (v_group, r.id, v_uid,
            case when v_auto then 'approved' else 'pending' end::public.offer_status)
    returning id into v_offer;$n$);

select pg_temp.patch('public.offer_ride(uuid, text)',
$o$    if v_auto then
      perform public.confirm_request_with_offer(v_offer);
    end if;$o$,
$n$    if v_auto then
      -- ride_requests_push: tell the member, not the driver.
      perform set_config('ride.instant_booking', 'on', true);
      perform public.confirm_request_with_offer(v_offer);
      perform set_config('ride.instant_booking', 'off', true);
    end if;$n$);

-- ride_requests_push ----------------------------------------------------------
select pg_temp.patch('public.ride_requests_push()',
$o$  if new.status::text = 'confirmed' and old.status::text <> 'confirmed'
     and new.driver_id is not null then
    n := public.ride_push_names(new.id);
    perform public.send_push(new.driver_id, 'drive_booked', new.id,$o$,
$n$  if new.status::text = 'confirmed' and old.status::text <> 'confirmed'
     and new.driver_id is not null
     and current_setting('ride.instant_booking', true) = 'on' then
    -- Booked by the Ride Partner's yes: the member hears who's driving.
    n := public.ride_push_names(new.id);
    perform public.send_push(new.parent_id, 'ride_confirmed', new.id,
      (n->>'driver') || ' will drive ' || (n->>'kids') || ' 🚗',
      (n->>'when') || ' · to ' || (n->>'dest'));
  elsif new.status::text = 'confirmed' and old.status::text <> 'confirmed'
     and new.driver_id is not null then
    n := public.ride_push_names(new.id);
    perform public.send_push(new.driver_id, 'drive_booked', new.id,$n$);

-- get_my_notifications --------------------------------------------------------
select pg_temp.patch('public.get_my_notifications()',
$o$             n.parent_name || ' accepted your offer 🎉',$o$,
$n$             case when exists (select 1 from public.ride_offers o
                                where o.request_id = n.id and o.driver_id = v_uid
                                  and o.status = 'approved'
                                  and o.responded_at <= o.created_at + interval '5 seconds')
                  then 'Ride booked 🎉'
                  else n.parent_name || ' accepted your offer 🎉' end,$n$);

-- help_with_ride_ask ----------------------------------------------------------
select pg_temp.patch('public.help_with_ride_ask(uuid)',
$o$    'status',     'waiting_for_parent',$o$,
$n$    'status',     case when exists (select 1 from public.ride_requests x
                                     where x.id = any(v_ids) and x.status = 'open')
                       then 'waiting_for_parent' else 'confirmed' end,$n$);
