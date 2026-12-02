-- RideHuddleAI wording in notifications: no "parent", "kids", "school".
-- Members / riders / the drop-off; the custom drop-off's own name.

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

select pg_temp.patch('public.get_my_notifications()',
  $o$' chose another parent'$o$, $n$' chose another member'$n$);
select pg_temp.patch('public.get_my_notifications()',
  $o$'your kids'$o$, $n$'your riders'$n$);
-- Destination: the custom drop-off, else the school's name, else neutral.
select pg_temp.patch('public.get_my_notifications()',
  $o$coalesce(r.school_name, 'school') as school$o$,
  $n$coalesce(nullif(r.dropoff_label, ''), r.school_name, 'the drop-off') as school$n$);
select pg_temp.patch('public.get_my_notifications()',
  $o$' 🏫'$o$, $n$' 📍'$n$);
select pg_temp.patch('public.ride_requests_push()',
  $o$' 🏫'$o$, $n$' 📍'$n$);
