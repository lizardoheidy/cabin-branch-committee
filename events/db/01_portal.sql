-- Resident events portal. Additive only: nothing used by the committee voting site is changed.
-- Tables have row-level security on and no policies, so the browser can only go through the functions below.

create table public.portal_events (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  title text not null,
  summary text not null default '',
  when_text text not null default '',           -- shown when there are no dated sessions, or as the overview line
  location text not null default '',
  groups text[] not null default '{everyone}',  -- everyone / families / adults
  sort_date date not null,
  tentative boolean not null default true,      -- true = date planned, may change
  featured boolean not null default false,
  published boolean not null default false,     -- false = organizers only
  source_event uuid,                            -- proposal on the committee site
  created_at timestamptz not null default now()
);
create table public.portal_sessions (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.portal_events(id),
  starts_at timestamptz not null,
  ends_at timestamptz,
  label text not null default '',
  adults_only boolean not null default false,
  capacity int check (capacity > 0),            -- null = no limit
  max_party int not null default 10 check (max_party between 1 and 50),
  rsvp_open boolean not null default false,
  cancelled boolean not null default false,
  unique (event_id, starts_at)
);
create table public.portal_residents (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique,   -- no foreign key on purpose: the committee site replaces logins during first-time setup
  email text not null unique,
  full_name text not null,
  address text not null,
  blocked boolean not null default false,
  created_at timestamptz not null default now()
);
create table public.portal_rsvps (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.portal_sessions(id),
  resident_id uuid not null references public.portal_residents(id),
  adults int not null default 0 check (adults >= 0),
  kids int not null default 0 check (kids >= 0),
  status text not null default 'going' check (status in ('going','cancelled')),
  updated_at timestamptz not null default now(),
  unique (session_id, resident_id)
);
create index portal_rsvps_resident on public.portal_rsvps(resident_id);
-- Official Cabin Branch address list. While empty, any address is accepted and shown to organizers as "not checked".
create table public.portal_addresses (
  norm text primary key,
  address text not null
);
alter table public.portal_events enable row level security;
alter table public.portal_sessions enable row level security;
alter table public.portal_residents enable row level security;
alter table public.portal_rsvps enable row level security;
alter table public.portal_addresses enable row level security;
revoke all on public.portal_events, public.portal_sessions, public.portal_residents, public.portal_rsvps, public.portal_addresses from anon, authenticated;

-- ---------- helpers (not callable from the browser) ----------
create function public.portal_current_resident() returns uuid language sql stable security definer set search_path to '' as $$
  select id from public.portal_residents where user_id = auth.uid() and not blocked limit 1
$$;

create function public.portal_going(p_session uuid) returns int language sql stable security definer set search_path to '' as $$
  select coalesce(sum(adults + kids), 0)::int from public.portal_rsvps where session_id = p_session and status = 'going'
$$;

create function public.portal_require_organizer() returns void language plpgsql stable security definer set search_path to '' as $$
begin
  if not public.is_admin() then raise exception 'Organizers only.'; end if;
end $$;

-- ---------- residents ----------
create function public.portal_list() returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(to_jsonb(e) - 'source_event' - 'created_at' || jsonb_build_object('sessions', (
    select coalesce(jsonb_agg(to_jsonb(s) - 'event_id' || jsonb_build_object(
      'spots_left', case when s.capacity is null then null else greatest(s.capacity - public.portal_going(s.id), 0) end) order by s.starts_at), '[]'::jsonb)
    from public.portal_sessions s where s.event_id = e.id)) order by e.sort_date, e.title), '[]'::jsonb)
  from public.portal_events e where e.published or public.is_admin()
$$;

create function public.portal_register(p_email text, p_name text, p_address text, p_password text) returns text
language plpgsql security definer set search_path to '' as $$
declare em text := lower(btrim(coalesce(p_email,''))); nm text := btrim(coalesce(p_name,'')); ad text := btrim(coalesce(p_address,''));
  res public.portal_residents%rowtype; new_id uuid := gen_random_uuid();
begin
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(em) > 200 then raise exception 'Please enter a valid email address.'; end if;
  if length(nm) < 3 or length(nm) > 100 then raise exception 'Please enter your full name.'; end if;
  if ad !~ '^\d+\s+\S*[A-Za-z]' or length(ad) > 200 then raise exception 'Please enter your street address, starting with the house number.'; end if;
  if length(coalesce(p_password,'')) < 8 then raise exception 'Password must be at least 8 characters.'; end if;
  if exists (select 1 from public.portal_addresses) and not exists (select 1 from public.portal_addresses where norm = public.norm_address(ad)) then
    raise exception 'ADDRESS_NOT_FOUND';
  end if;
  if exists (select 1 from auth.users where lower(email) = em) then raise exception 'EMAIL_IN_USE'; end if;
  if (select count(*) from public.portal_residents where created_at > now() - interval '1 hour') >= 400 then
    raise exception 'A lot of people are signing up right now. Please try again in an hour.';
  end if;
  select * into res from public.portal_residents where email = em;
  -- Same email registered before but its login is gone: only the same household may take the record back.
  if found and public.norm_address(res.address) <> public.norm_address(ad) then raise exception 'EMAIL_IN_USE'; end if;

  perform set_config('cbc.claiming', 'on', true);   -- the committee site blocks every other way of creating a login
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, recovery_token, email_change_token_new, email_change, email_change_token_current, reauthentication_token)
  values ('00000000-0000-0000-0000-000000000000', new_id, 'authenticated', 'authenticated', em,
    extensions.crypt(p_password, extensions.gen_salt('bf')), now(),
    '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now(), '', '', '', '', '', '');
  insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (gen_random_uuid(), new_id, new_id::text,
    jsonb_build_object('sub', new_id::text, 'email', em, 'email_verified', true), 'email', now(), now(), now());
  perform set_config('cbc.claiming', 'off', true);

  if res.id is not null then
    update public.portal_residents set user_id = new_id, full_name = nm where id = res.id;
  else
    insert into public.portal_residents (user_id, email, full_name, address) values (new_id, em, nm, ad);
  end if;
  return 'ok';
end $$;

-- Who am I, and what have I signed up for. Committee members get a resident record from the committee list automatically.
create function public.portal_me() returns jsonb language plpgsql security definer set search_path to '' as $$
declare m public.members%rowtype; r public.portal_residents%rowtype;
begin
  if auth.uid() is null then return null; end if;
  select * into r from public.portal_residents where user_id = auth.uid();
  if not found then
    select * into m from public.members where user_id = auth.uid() and active;
    if not found then return null; end if;
    insert into public.portal_residents (user_id, email, full_name, address) values (m.user_id, lower(m.email), m.full_name, m.address)
      on conflict (email) do update set user_id = excluded.user_id, full_name = excluded.full_name, address = excluded.address
      returning * into r;
  end if;
  return jsonb_build_object('full_name', r.full_name, 'email', r.email, 'address', r.address, 'blocked', r.blocked,
    'organizer', public.is_admin(),
    'rsvps', (select coalesce(jsonb_agg(jsonb_build_object('session_id', v.session_id, 'adults', v.adults, 'kids', v.kids)), '[]'::jsonb)
              from public.portal_rsvps v where v.resident_id = r.id and v.status <> 'cancelled'));
end $$;

create function public.portal_rsvp(p_session uuid, p_adults int, p_kids int) returns text
language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident(); s public.portal_sessions%rowtype; old public.portal_rsvps%rowtype;
  a int := coalesce(p_adults,0); k int := coalesce(p_kids,0); room int;
begin
  if me is null then raise exception 'Please sign in again to RSVP.'; end if;
  select * into s from public.portal_sessions where id = p_session for update;   -- one RSVP at a time per date, so a class cannot be overfilled
  if not found or not exists (select 1 from public.portal_events e where e.id = s.event_id and e.published) then raise exception 'This event is not available.'; end if;
  if s.cancelled then raise exception 'This date has been cancelled.'; end if;
  if not s.rsvp_open or s.starts_at <= now() then raise exception 'RSVP is closed for this date.'; end if;
  if a < 0 or k < 0 or a + k < 1 then raise exception 'Please choose how many people are coming.'; end if;
  if s.adults_only and k > 0 then raise exception 'This date is for adults only.'; end if;
  if a < 1 then raise exception 'At least one adult needs to come along.'; end if;
  if a + k > s.max_party then raise exception 'You can RSVP for up to % people from your household.', s.max_party; end if;
  select * into old from public.portal_rsvps where session_id = p_session and resident_id = me;
  if s.capacity is not null then
    room := s.capacity - public.portal_going(p_session) + case when old.status = 'going' then old.adults + old.kids else 0 end;
    if a + k > room then
      if old.status = 'going' then raise exception 'There is only room for % people from your household.', greatest(room,0); end if;
      if room <= 0 then raise exception 'This date is full.'; end if;
      raise exception 'Only % left. Please choose fewer people.', case when room = 1 then '1 spot is' else room || ' spots are' end;
    end if;
  end if;
  insert into public.portal_rsvps (session_id, resident_id, adults, kids) values (p_session, me, a, k)
    on conflict (session_id, resident_id) do update set adults = excluded.adults, kids = excluded.kids, status = 'going', updated_at = now();
  return 'ok';
end $$;

create function public.portal_cancel(p_session uuid) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident();
begin
  if me is null then raise exception 'Please sign in again.'; end if;
  update public.portal_rsvps set status = 'cancelled', updated_at = now() where session_id = p_session and resident_id = me;
  return 'ok';
end $$;

-- ---------- organizers ----------
create function public.portal_admin_attendees(p_session uuid) returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  return (select coalesce(jsonb_agg(jsonb_build_object('name', r.full_name, 'email', r.email, 'address', r.address, 'adults', v.adults, 'kids', v.kids)
    order by r.full_name), '[]'::jsonb)
    from public.portal_rsvps v join public.portal_residents r on r.id = v.resident_id where v.session_id = p_session and v.status <> 'cancelled');
end $$;

create function public.portal_admin_residents() returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', r.full_name, 'email', r.email, 'address', r.address, 'blocked', r.blocked,
      'committee', exists (select 1 from public.members m where m.user_id = r.user_id and m.active),
      'address_ok', case when not exists (select 1 from public.portal_addresses) then null
                    else exists (select 1 from public.portal_addresses a where a.norm = public.norm_address(r.address)) end) order by r.created_at desc), '[]'::jsonb)
    from public.portal_residents r);
end $$;

create function public.portal_admin_block(p_resident uuid, p_blocked boolean) returns text language plpgsql security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  update public.portal_residents set blocked = coalesce(p_blocked, false) where id = p_resident;
  return 'ok';
end $$;

-- No email service is set up, so a forgotten password is replaced with a temporary one the organizer passes on.
create function public.portal_admin_temp_password(p_resident uuid) returns text language plpgsql security definer set search_path to '' as $$
declare uid uuid; tmp text;
begin
  perform public.portal_require_organizer();
  select user_id into uid from public.portal_residents where id = p_resident;
  if exists (select 1 from public.members m where m.user_id = uid) then raise exception 'This is a committee member. Reset their login on the committee site.'; end if;
  tmp := 'cabin-' || encode(extensions.gen_random_bytes(5), 'hex');
  update auth.users set encrypted_password = extensions.crypt(tmp, extensions.gen_salt('bf')), updated_at = now() where id = uid;
  if not found then raise exception 'This person has no login. Ask them to create an account again with the same email and address.'; end if;
  return tmp;
end $$;

create function public.portal_admin_save_event(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $$
declare v uuid := nullif(p->>'id','')::uuid; t text := btrim(coalesce(p->>'title',''));
begin
  perform public.portal_require_organizer();
  if t = '' then raise exception 'The event needs a name.'; end if;
  if nullif(p->>'sort_date','') is null then raise exception 'Pick a date, even a rough one. It decides where the event sits in the list.'; end if;
  if v is null then
    insert into public.portal_events (slug, title, sort_date)
      values (btrim(regexp_replace(lower(t), '[^a-z0-9]+', '-', 'g'), '-') || '-' || substr(gen_random_uuid()::text, 1, 6), t, (p->>'sort_date')::date) returning id into v;
  end if;
  update public.portal_events set title = t, summary = coalesce(p->>'summary',''), when_text = coalesce(p->>'when_text',''), location = coalesce(p->>'location',''),
    sort_date = (p->>'sort_date')::date, tentative = coalesce((p->>'tentative')::boolean, true), published = coalesce((p->>'published')::boolean, false),
    groups = case when jsonb_typeof(p->'groups') = 'array' then array(select jsonb_array_elements_text(p->'groups')) else groups end
  where id = v;
  return v;
end $$;

-- Times arrive as plain Eastern wall-clock text, e.g. 2027-01-11T18:30
create function public.portal_admin_save_session(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $$
declare v uuid := nullif(p->>'id','')::uuid; st timestamptz; en timestamptz;
begin
  perform public.portal_require_organizer();
  st := (nullif(p->>'start','')::timestamp) at time zone 'America/New_York';
  en := (nullif(p->>'end','')::timestamp) at time zone 'America/New_York';
  if st is null then raise exception 'Pick a start date and time.'; end if;
  if en is not null and en <= st then raise exception 'The end time must be after the start time.'; end if;
  if v is null then
    insert into public.portal_sessions (event_id, starts_at) values ((p->>'event_id')::uuid, st) returning id into v;
  end if;
  update public.portal_sessions set starts_at = st, ends_at = en, label = coalesce(p->>'label',''), adults_only = coalesce((p->>'adults_only')::boolean,false),
    capacity = nullif(p->>'capacity','')::int, max_party = coalesce(nullif(p->>'max_party','')::int, 10), rsvp_open = coalesce((p->>'rsvp_open')::boolean,false),
    cancelled = coalesce((p->>'cancelled')::boolean,false)
  where id = v;
  return v;
end $$;

-- ---------- who may call what ----------
do $$ declare f regprocedure; n text; begin
  for f, n in select p.oid::regprocedure, p.proname from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname like 'portal\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if n in ('portal_list','portal_register') then execute format('grant execute on function %s to anon, authenticated', f);
    elsif n in ('portal_me','portal_rsvp','portal_cancel') or n like 'portal\_admin\_%' then execute format('grant execute on function %s to authenticated', f);
    end if;
  end loop;
end $$;
