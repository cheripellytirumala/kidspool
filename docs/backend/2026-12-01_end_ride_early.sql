-- "End ride early": either side can stop a ride after pick-up too.
--
-- cancel_active_ride used to refuse once the rider was picked up
-- (already_picked_up), so a ride could not be stopped "while riding". Now it
-- works for any ride in progress; the ride is marked cancelled for both sides
-- with who did it and why. Notifications and pushes say "ended the ride
-- early" when the rider was already in the car (else "cancelled before
-- pick-up" as before). Idempotent.

do $$
declare
  v_def text;
  v_new text;
begin
  -- 1. Allow it after pick-up.
  v_def := pg_get_functiondef('public.cancel_active_ride(uuid, text)'::regprocedure);
  if v_def like '%already_picked_up%' then
    v_new := regexp_replace(v_def,
      'if v_row\.picked_up_at is not null then\s+raise sqlstate ''PT409'' using message = ''already_picked_up'';\s+end if;',
      '-- After pick-up too ("End ride early").');
    if v_new = v_def then raise exception 'cancel_active_ride patch did not match'; end if;
    execute v_new;
  end if;

  -- 2. Notifications list wording.
  v_def := pg_get_functiondef('public.get_my_notifications()'::regprocedure);
  if v_def not like '%ended the ride early%' then
    v_new := regexp_replace(v_def,
      ''' cancelled before pick-up''',
      '(case when n.picked_up_at is not null then '' ended the ride early'' else '' cancelled before pick-up'' end)',
      'g');
    if v_new = v_def then raise exception 'get_my_notifications patch did not match'; end if;
    execute v_new;
  end if;

  -- 3. Push wording.
  v_def := pg_get_functiondef('public.ride_requests_push()'::regprocedure);
  if v_def not like '%ended the ride early%' then
    v_new := regexp_replace(v_def,
      ''' cancelled before pick-up''',
      '(case when new.picked_up_at is not null then '' ended the ride early'' else '' cancelled before pick-up'' end)',
      'g');
    if v_new = v_def then raise exception 'ride_requests_push patch did not match'; end if;
    execute v_new;
  end if;
end $$;
