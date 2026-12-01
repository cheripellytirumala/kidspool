-- Every account is a rider too: a "You" member (kids.is_self) that the
-- signed-in user can ask rides for without adding themselves.
--
-- * One self row per account, created and kept in sync from profiles
--   (first / last name, gender) by a trigger. Backfilled for every profile
--   that already has a first name.
-- * Date of birth isn't asked at sign-up, so it may be null for the self row
--   only; every other member still needs one.
-- * The self row can't be deleted while the account exists. Deleting the
--   account still works: profiles → kids cascades after the profile is gone.
-- * get_my_kids: "isSelf", self first. get_my_status.kidsCount counts only
--   the members the user added, so sign-up still offers "Add a member".
--
-- Rides, chats, tracking and notifications use kids rows already, so the self
-- member works everywhere without other changes. Idempotent.

alter table public.kids
  add column if not exists is_self boolean not null default false;

alter table public.kids alter column date_of_birth drop not null;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'kids_dob_required') then
    alter table public.kids
      add constraint kids_dob_required check (is_self or date_of_birth is not null);
  end if;
end $$;

create unique index if not exists kids_one_self_per_parent
  on public.kids (parent_id) where is_self;

-- profiles.gender → kids.gender (kids allow male / female / other).
create or replace function public.self_member_gender(p_gender text)
returns text
language sql
immutable
set search_path to ''
as $$
  select case p_gender
           when 'male' then 'male'
           when 'female' then 'female'
           when 'non_binary' then 'other'
           else null
         end;
$$;

-- Creates or refreshes the "You" member of [p_uid] from their profile.
create or replace function public.sync_self_member(p_uid uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  p public.profiles;
begin
  select * into p from public.profiles where id = p_uid;
  if not found or coalesce(btrim(p.first_name), '') = '' then
    return;
  end if;
  insert into public.kids (parent_id, first_name, last_name, gender, is_self)
  values (p_uid,
          btrim(p.first_name),
          nullif(btrim(p.last_name), ''),
          public.self_member_gender(p.gender),
          true)
  on conflict (parent_id) where is_self do update
     set first_name = excluded.first_name,
         last_name  = excluded.last_name,
         gender     = excluded.gender;
end;
$$;

revoke all on function public.sync_self_member(uuid) from public, anon, authenticated;

create or replace function public.profiles_sync_self_member()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
begin
  perform public.sync_self_member(new.id);
  return new;
end;
$$;

drop trigger if exists profiles_sync_self_member on public.profiles;
create trigger profiles_sync_self_member
  after insert or update of first_name, last_name, gender on public.profiles
  for each row execute function public.profiles_sync_self_member();

-- "You" stays while the account exists.
create or replace function public.kids_keep_self()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
begin
  if old.is_self and exists (select 1 from public.profiles where id = old.parent_id) then
    raise sqlstate 'PT409' using message = 'cannot_remove_self';
  end if;
  return old;
end;
$$;

drop trigger if exists kids_keep_self on public.kids;
create trigger kids_keep_self
  before delete on public.kids
  for each row execute function public.kids_keep_self();

-- Backfill every existing account.
select public.sync_self_member(id) from public.profiles;

create or replace function public.get_my_kids()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise sqlstate 'PT401' using message = 'not_authenticated';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id',               k.id,
             'isSelf',           k.is_self,
             'firstName',        k.first_name,
             'lastName',         k.last_name,
             'dateOfBirth',      k.date_of_birth,
             'age',              extract(year from age(current_date, k.date_of_birth))::int,
             'gender',           k.gender,
             'grade',            k.grade,
             'school',           case when s.id is null then null else jsonb_build_object('id', s.id, 'name', s.name) end,
             'needsBooster',     k.needs_booster,
             'needsCarSeat',     k.needs_car_seat,
             'healthNotes',      k.health_notes,
             'emergencyContact', case when k.emergency_contact_name is null then null
                                      else jsonb_build_object('name', k.emergency_contact_name,
                                                              'phone', k.emergency_contact_phone) end,
             'photoPath',        k.photo_path,
             'schoolIdCardPath', k.school_id_card_path
           ) order by k.is_self desc, k.created_at)
    from public.kids k
    left join public.schools s on s.id = k.school_id
    where k.parent_id = v_uid
  ), '[]'::jsonb);
end;
$$;

-- kidsCount: members the user added (not "You").
do $$
declare
  v_def text := pg_get_functiondef('public.get_my_status()'::regprocedure);
  v_new text;
begin
  if v_def like '%k.parent_id = v_uid and not k.is_self%' then return; end if;
  v_new := replace(v_def,
    '(select count(*) from public.kids k where k.parent_id = v_uid)::int',
    '(select count(*) from public.kids k where k.parent_id = v_uid and not k.is_self)::int');
  if v_new = v_def then raise exception 'get_my_status patch did not match'; end if;
  execute v_new;
end $$;
