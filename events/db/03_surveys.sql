-- Survey after every event date, open to every resident with an account, whether or not they went. Additive only.
create table public.portal_surveys (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.portal_sessions(id),
  resident_id uuid not null references public.portal_residents(id),   -- one answer per account; never shown to organizers
  attended boolean not null,
  rating int check (rating between 1 and 5),
  reason text not null default '' check (length(reason) <= 100),
  again text not null default '' check (again in ('','yes','maybe','no')),
  comment text not null default '' check (length(comment) <= 1000),
  updated_at timestamptz not null default now(),
  unique (session_id, resident_id)
);
create index portal_surveys_resident on public.portal_surveys(resident_id);
alter table public.portal_surveys enable row level security;
revoke all on public.portal_surveys from anon, authenticated;

create function public.portal_my_surveys() returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(to_jsonb(v) - 'id' - 'resident_id' - 'updated_at'), '[]'::jsonb)
  from public.portal_surveys v where v.resident_id = public.portal_current_resident()
$$;

create function public.portal_survey(p jsonb) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident(); s public.portal_sessions%rowtype; went boolean := (p->>'attended')::boolean; rate int := (p->>'rating')::int;
begin
  if me is null then raise exception 'Please sign in again to answer the survey.'; end if;
  select x.* into s from public.portal_sessions x join public.portal_events e on e.id = x.event_id where x.id = (p->>'session_id')::uuid and e.published;
  if not found or s.cancelled then raise exception 'This event is not available.'; end if;
  if coalesce(s.ends_at, s.starts_at + interval '2 hours') > now() then raise exception 'The survey opens after the event.'; end if;
  if s.starts_at < now() - interval '46 days' then raise exception 'This survey is closed.'; end if;
  if went is null then raise exception 'Please tell us if you went.'; end if;
  if went and rate is null then raise exception 'Please choose a rating from 1 to 5.'; end if;
  insert into public.portal_surveys (session_id, resident_id, attended, rating, reason, again, comment)
    values (s.id, me, went, case when went then rate end, case when went then '' else left(coalesce(p->>'reason',''),100) end, coalesce(p->>'again',''), left(coalesce(p->>'comment',''),1000))
    on conflict (session_id, resident_id) do update set attended = excluded.attended, rating = excluded.rating, reason = excluded.reason, again = excluded.again, comment = excluded.comment, updated_at = now();
  return 'ok';
end $$;

-- Answers without names; random order, so they can't be matched to the RSVP list by timing.
create function public.portal_admin_surveys(p_session uuid) returns jsonb language plpgsql security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  return (select coalesce(jsonb_agg(jsonb_build_object('attended', v.attended, 'rating', v.rating, 'reason', v.reason, 'again', v.again, 'comment', v.comment) order by random()), '[]'::jsonb)
    from public.portal_surveys v where v.session_id = p_session);
end $$;

revoke all on function public.portal_my_surveys(), public.portal_survey(jsonb), public.portal_admin_surveys(uuid) from public, anon, authenticated;
grant execute on function public.portal_my_surveys(), public.portal_survey(jsonb), public.portal_admin_surveys(uuid) to authenticated;
