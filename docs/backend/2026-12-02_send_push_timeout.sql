-- send_push → send-ride-push: wait up to 15 s (was 5 s). A cold start of the
-- Edge Function (plus the Google OAuth token for FCM) can take over 5 s; the
-- call is async (pg_net), so nothing waits on it.
do $$
declare d text;
begin
  d := pg_get_functiondef('public.send_push(uuid, text, uuid, text, text)'::regprocedure);
  if position('timeout_milliseconds := 5000' in d) = 0 then
    raise exception 'send_push timeout not found';
  end if;
  execute replace(d, 'timeout_milliseconds := 5000', 'timeout_milliseconds := 15000');
end $$;
