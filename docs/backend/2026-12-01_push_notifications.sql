-- Push notifications for every ride event, to the member who asked for the
-- ride AND to the Ride Partner, sent straight from the database.
--
-- Needs (once): docs/backend/2026-11-10_push_tokens.sql, and two vault
-- secrets the triggers read:
--   ride_push_url     https://<project>.supabase.co/functions/v1/send-ride-push
--   ride_push_secret  same value as the Edge Function secret
--                     RIDE_PUSH_WEBHOOK_SECRET
--   select vault.create_secret('<url>', 'ride_push_url');
--   select vault.create_secret('<secret>', 'ride_push_secret');
--
-- send_push(user, kind, request, title, body) posts one event to the
-- send-ride-push Edge Function with pg_net (async: never slows or breaks the
-- ride action), and only when that user has a registered phone. Wording
-- matches get_my_notifications.
--
--   ride_requests  started       → member  ride_started
--                  at pick-up    → member  driver_at_pickup
--                  completed     → member  ride_arrived
--                  booked        → driver  drive_booked
--                  driver out    → member  driver_cancelled
--                  cancelled before start → driver(s) drive_cancelled
--                  cancelled after start  → the other side ride_cancelled
--   ride_offers    new offer     → member  offer_received
--                  declined      → driver  offer_declined
--   ride_request_notifications new → driver ride_request
--
-- Idempotent.

create extension if not exists pg_net;

-- Names and labels for a ride's notification copy.
create or replace function public.ride_push_names(p_request uuid)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $$
  select jsonb_build_object(
    'kids', coalesce((select string_agg(k.first_name, ' & ' order by k.first_name)
                        from public.ride_request_kids rk
                        join public.kids k on k.id = rk.kid_id
                       where rk.request_id = r.id), 'the riders'),
    'parent', coalesce(nullif(pa.first_name, ''), split_part(pa.full_name, ' ', 1), 'A member'),
    'driver', coalesce(nullif(d.first_name, ''), split_part(d.full_name, ' ', 1), 'Your Ride Partner'),
    'when', to_char(r.pickup_at at time zone coalesce(nullif(r.time_zone, ''), 'UTC'),
                    'Dy, Mon FMDD · FMHH12:MI AM'),
    'dest', coalesce(nullif(r.dropoff_label, ''), s.name, 'the drop-off'),
    'clock', to_char(coalesce(r.completed_at, now()) at time zone coalesce(nullif(r.time_zone, ''), 'UTC'),
                     'FMHH12:MI AM'),
    'pin', r.pickup_pin)
    from public.ride_requests r
    join public.profiles pa on pa.id = r.parent_id
    left join public.profiles d on d.id = r.driver_id
    left join public.schools s on s.id = r.school_id
   where r.id = p_request;
$$;
revoke all on function public.ride_push_names(uuid) from public, anon, authenticated;

-- One push to one member (all their phones). Never raises.
create or replace function public.send_push(
  p_user uuid, p_kind text, p_request uuid, p_title text, p_body text)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_url    text;
  v_secret text;
begin
  if p_user is null or p_title is null then return; end if;
  if not exists (select 1 from public.push_tokens t where t.user_id = p_user) then return; end if;
  select s.decrypted_secret into v_url from vault.decrypted_secrets s where s.name = 'ride_push_url';
  select s.decrypted_secret into v_secret from vault.decrypted_secrets s where s.name = 'ride_push_secret';
  if v_url is null or v_secret is null then return; end if;
  perform net.http_post(
    url     := v_url,
    body    := jsonb_build_object('userId', p_user, 'kind', p_kind, 'requestId', p_request,
                                  'title', p_title, 'body', coalesce(p_body, '')),
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-webhook-secret', v_secret),
    timeout_milliseconds := 5000);
exception when others then
  raise warning 'send_push failed: %', sqlerrm;
end;
$$;
revoke all on function public.send_push(uuid, text, uuid, text, text) from public, anon, authenticated;

-- ride_requests: ride lifecycle.
create or replace function public.ride_requests_push()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  n   jsonb;
  who uuid;
begin
  if new.started_at is not null and old.started_at is null then
    n := public.ride_push_names(new.id);
    perform public.send_push(new.parent_id, 'ride_started', new.id, 'Ride started 🚗',
      (n->>'driver') || ' is on the way to pick up ' || (n->>'kids') || '.');
  end if;

  if new.driver_at_pickup_at is not null and old.driver_at_pickup_at is null then
    n := public.ride_push_names(new.id);
    perform public.send_push(new.parent_id, 'driver_at_pickup', new.id,
      (n->>'driver') || ' has arrived 📍',
      case when n->>'pin' is not null
           then 'Your pick-up PIN is ' || (n->>'pin') || '. Share it with ' || (n->>'driver') || '.'
           else (n->>'driver') || ' is at the pick-up for ' || (n->>'kids') || '.' end);
  end if;

  if new.completed_at is not null and old.completed_at is null and new.auto_ended_at is null then
    n := public.ride_push_names(new.id);
    perform public.send_push(new.parent_id, 'ride_arrived', new.id, 'Ride completed ✅',
      (n->>'kids') || ' reached ' || (n->>'dest') || ' at ' || (n->>'clock') || '.');
  end if;

  if new.status::text = 'confirmed' and old.status::text <> 'confirmed'
     and new.driver_id is not null then
    n := public.ride_push_names(new.id);
    perform public.send_push(new.driver_id, 'drive_booked', new.id,
      (n->>'parent') || ' accepted your offer 🎉',
      'You’re driving ' || (n->>'kids') || ' · ' || (n->>'when'));
  end if;

  if new.driver_cancelled_at is not null and old.driver_cancelled_at is null then
    n := public.ride_push_names(new.id);
    perform public.send_push(new.parent_id, 'driver_cancelled', new.id,
      'Your Ride Partner can’t drive anymore',
      (n->>'when') || ' · we asked other members again');
  end if;

  if new.status::text = 'cancelled' and old.status::text <> 'cancelled' then
    n := public.ride_push_names(new.id);
    if new.started_at is null then
      -- The member cancelled before the ride: the booked driver and anyone
      -- who had offered.
      for who in
        select x.id from (
          select new.driver_id as id
          union
          select o.driver_id from public.ride_offers o
           where o.request_id = new.id and o.status::text in ('pending', 'approved')) x
         where x.id is not null and x.id is distinct from new.cancelled_by
           and x.id <> new.parent_id
      loop
        perform public.send_push(who, 'drive_cancelled', new.id,
          (n->>'parent') || ' cancelled the ride',
          (n->>'kids') || ' · ' || (n->>'when') || ' · you don’t need to drive it');
      end loop;
    else
      -- Cancelled on the way: tell the other side (both when automatic).
      if new.cancelled_by is distinct from new.parent_id then
        perform public.send_push(new.parent_id, 'ride_cancelled', new.id, 'Ride cancelled',
          case when new.cancelled_by is null then 'It was closed automatically.'
               else (n->>'driver') || ' cancelled before pick-up' end);
      end if;
      if new.driver_id is not null and new.cancelled_by is distinct from new.driver_id then
        perform public.send_push(new.driver_id, 'ride_cancelled', new.id, 'Ride cancelled',
          case when new.cancelled_by is null then 'It was closed automatically.'
               else (n->>'parent') || ' cancelled before pick-up' end);
      end if;
    end if;
  end if;
  return null;
exception when others then
  raise warning 'ride_requests_push failed: %', sqlerrm;
  return null;
end;
$$;

drop trigger if exists ride_requests_push on public.ride_requests;
create trigger ride_requests_push
  after update on public.ride_requests
  for each row execute function public.ride_requests_push();

-- ride_offers: the member hears about offers; the driver about declines.
create or replace function public.ride_offers_push()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  n       jsonb;
  v_req   public.ride_requests;
  v_drv   text;
begin
  select * into v_req from public.ride_requests r where r.id = new.request_id;
  if not found then return null; end if;

  if tg_op = 'INSERT' and new.status::text = 'pending' then
    n := public.ride_push_names(new.request_id);
    select coalesce(nullif(p.first_name, ''), split_part(p.full_name, ' ', 1), 'A Ride Partner')
      into v_drv from public.profiles p where p.id = new.driver_id;
    perform public.send_push(v_req.parent_id, 'offer_received', new.request_id,
      v_drv || ' offered to drive ' || (n->>'kids'),
      (n->>'when') || ' · accept or decline');
  elsif tg_op = 'UPDATE' and new.status::text in ('declined', 'auto_declined')
        and old.status::text = 'pending'
        -- A cancelled ride gets its own "cancelled" push.
        and v_req.status::text <> 'cancelled' then
    n := public.ride_push_names(new.request_id);
    perform public.send_push(new.driver_id, 'offer_declined', new.request_id,
      case when new.status::text = 'declined'
           then (n->>'parent') || ' declined your offer'
           else (n->>'parent') || ' chose another member' end,
      'Your offer for ' || (n->>'kids') || ' was withdrawn');
  end if;
  return null;
exception when others then
  raise warning 'ride_offers_push failed: %', sqlerrm;
  return null;
end;
$$;

drop trigger if exists ride_offers_push on public.ride_offers;
create trigger ride_offers_push
  after insert or update on public.ride_offers
  for each row execute function public.ride_offers_push();

-- ride_request_notifications: a new request reached this driver.
create or replace function public.ride_request_notifications_push()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  n     jsonb;
  v_req public.ride_requests;
begin
  -- Rows written when the driver offered (seen already) aren't new requests.
  if new.seen_at is not null then return null; end if;
  select * into v_req from public.ride_requests r where r.id = new.request_id;
  if not found or v_req.status::text <> 'open' or v_req.parent_id = new.driver_id then
    return null;
  end if;
  n := public.ride_push_names(new.request_id);
  perform public.send_push(new.driver_id, 'ride_request', new.request_id,
    (n->>'parent') || ' needs a ride for ' || (n->>'kids'),
    (n->>'when') || ' · to ' || (n->>'dest'));
  return null;
exception when others then
  raise warning 'ride_request_notifications_push failed: %', sqlerrm;
  return null;
end;
$$;

drop trigger if exists ride_request_notifications_push on public.ride_request_notifications;
create trigger ride_request_notifications_push
  after insert on public.ride_request_notifications
  for each row execute function public.ride_request_notifications_push();
