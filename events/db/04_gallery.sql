-- Resident photo gallery: residents upload, an organizer approves, residents like and comment. Additive only.
-- Files live in the private bucket "portal-photos" as <user id>/<photo id>.jpg plus a small copy ending in -s.jpg.
create table public.portal_photos (
  id uuid primary key default gen_random_uuid(),
  resident_id uuid not null references public.portal_residents(id),
  event_id uuid references public.portal_events(id),
  caption text not null default '' check (length(caption) <= 200),
  path text not null unique,                    -- file name without "-s" and ".jpg"
  status text not null default 'waiting' check (status in ('waiting','approved','declined','removed')),
  agreed_at timestamptz not null default now(),  -- when the resident ticked the box allowing it on the Cabin Branch website
  created_at timestamptz not null default now(),
  reviewed_at timestamptz
);
create index portal_photos_resident on public.portal_photos(resident_id);
create index portal_photos_event on public.portal_photos(event_id);
create table public.portal_photo_likes (
  photo_id uuid not null references public.portal_photos(id),
  resident_id uuid not null references public.portal_residents(id),
  liked boolean not null default true,
  primary key (photo_id, resident_id)
);
create index portal_photo_likes_resident on public.portal_photo_likes(resident_id);
create table public.portal_photo_comments (
  id uuid primary key default gen_random_uuid(),
  photo_id uuid not null references public.portal_photos(id),
  resident_id uuid not null references public.portal_residents(id),
  body text not null check (length(body) between 1 and 500),
  hidden boolean not null default false,
  created_at timestamptz not null default now()
);
create index portal_photo_comments_photo on public.portal_photo_comments(photo_id);
create index portal_photo_comments_resident on public.portal_photo_comments(resident_id);
alter table public.portal_photos enable row level security;
alter table public.portal_photo_likes enable row level security;
alter table public.portal_photo_comments enable row level security;
revoke all on public.portal_photos, public.portal_photo_likes, public.portal_photo_comments from anon, authenticated;

-- THE SWITCH: true = anyone with the link sees approved photos (Heidy, Dec 28, 2026); names and comments stay for signed-in residents.
-- false = only signed-in residents see any photo.
create function public.portal_gallery_public() returns boolean language sql immutable set search_path to '' as $$ select true $$;

create function public.portal_short_name(n text) returns text language sql immutable set search_path to '' as $$
  select split_part(btrim(n), ' ', 1) || case when btrim(n) ~ '\s' then ' ' || upper(left(regexp_replace(btrim(n), '^.*\s', ''), 1)) || '.' else '' end
$$;

create function public.portal_gallery() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident(); org boolean := public.is_admin();
begin
  if me is null and not public.portal_gallery_public() then return jsonb_build_object('locked', true, 'photos', '[]'::jsonb); end if;
  return jsonb_build_object('locked', false, 'photos', (select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id, 'path', p.path, 'caption', p.caption, 'event_id', p.event_id, 'status', p.status, 'created_at', p.created_at,
      'event', (select e.title from public.portal_events e where e.id = p.event_id and (e.published or org)),
      'by', case when me is not null then public.portal_short_name(r.full_name) end, 'mine', coalesce(p.resident_id = me, false),
      'likes', (select count(*) from public.portal_photo_likes l where l.photo_id = p.id and l.liked),
      'liked', exists (select 1 from public.portal_photo_likes l where l.photo_id = p.id and l.liked and l.resident_id = me),
      'comments', case when me is null then '[]'::jsonb else (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'by', public.portal_short_name(cr.full_name), 'body', c.body,
          'created_at', c.created_at, 'mine', c.resident_id = me) order by c.created_at), '[]'::jsonb)
        from public.portal_photo_comments c join public.portal_residents cr on cr.id = c.resident_id where c.photo_id = p.id and not c.hidden) end
    ) order by p.created_at desc), '[]'::jsonb)
    from public.portal_photos p join public.portal_residents r on r.id = p.resident_id
    where p.status = 'approved' or (p.status = 'waiting' and (p.resident_id = me or org))));
end $$;

create function public.portal_photo_add(p jsonb) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident(); pa text := coalesce(p->>'path',''); ev uuid := nullif(p->>'event_id','')::uuid;
begin
  if me is null then raise exception 'Please sign in again to share photos.'; end if;
  if coalesce((p->>'agreed')::boolean, false) is not true then raise exception 'Please check the box to agree that the photo can be used on the Cabin Branch website.'; end if;
  if split_part(pa, '/', 1) <> auth.uid()::text or (select count(*) from storage.objects o where o.bucket_id = 'portal-photos' and o.name in (pa || '.jpg', pa || '-s.jpg')) <> 2 then
    raise exception 'The photo did not upload. Please try again.'; end if;
  if (select count(*) from public.portal_photos x where x.resident_id = me and x.status = 'waiting') >= 30 then raise exception 'You already have 30 photos waiting for approval. Please try again once they have been looked at.'; end if;
  if ev is not null and not exists (select 1 from public.portal_events e where e.id = ev and e.published) then ev := null; end if;
  insert into public.portal_photos (resident_id, event_id, caption, path, status, reviewed_at)
    values (me, ev, left(btrim(coalesce(p->>'caption','')), 200), pa, case when public.is_admin() then 'approved' else 'waiting' end, case when public.is_admin() then now() end);
  return 'ok';
end $$;

create function public.portal_photo_like(p_photo uuid, p_on boolean) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident();
begin
  if me is null then raise exception 'Please sign in again to like photos.'; end if;
  if not exists (select 1 from public.portal_photos where id = p_photo and status = 'approved') then raise exception 'This photo is not available.'; end if;
  insert into public.portal_photo_likes (photo_id, resident_id, liked) values (p_photo, me, coalesce(p_on, true))
    on conflict (photo_id, resident_id) do update set liked = excluded.liked;
  return 'ok';
end $$;

create function public.portal_photo_comment(p_photo uuid, p_body text) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident(); b text := btrim(coalesce(p_body,''));
begin
  if me is null then raise exception 'Please sign in again to comment.'; end if;
  if not exists (select 1 from public.portal_photos where id = p_photo and status = 'approved') then raise exception 'This photo is not available.'; end if;
  if b = '' then raise exception 'Please write a comment first.'; end if;
  if length(b) > 500 then raise exception 'Please keep comments under 500 characters.'; end if;
  if (select count(*) from public.portal_photo_comments where resident_id = me and created_at > now() - interval '1 hour') >= 30 then raise exception 'That is a lot of comments. Please take a short break and try again.'; end if;
  insert into public.portal_photo_comments (photo_id, resident_id, body) values (p_photo, me, b);
  return 'ok';
end $$;

-- The writer or an organizer can take a comment down; the owner or an organizer can take a photo down.
create function public.portal_comment_hide(p_comment uuid) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident();
begin
  update public.portal_photo_comments set hidden = true where id = p_comment and (resident_id = me or public.is_admin());
  if not found then raise exception 'You can only take down your own comments.'; end if;
  return 'ok';
end $$;

create function public.portal_photo_remove(p_photo uuid) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident();
begin
  update public.portal_photos set status = 'removed', reviewed_at = now() where id = p_photo and (resident_id = me or public.is_admin());
  if not found then raise exception 'You can only take down your own photos.'; end if;
  return 'ok';
end $$;

create function public.portal_admin_photo(p_photo uuid, p_ok boolean) returns text language plpgsql security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  update public.portal_photos set status = case when p_ok then 'approved' else 'declined' end, reviewed_at = now() where id = p_photo and status = 'waiting';
  if not found then raise exception 'This photo is no longer waiting for approval.'; end if;
  return 'ok';
end $$;

-- ---------- file access ----------
create function public.portal_photo_visible(p_name text) returns boolean language sql stable security definer set search_path to '' as $$
  select p_name like auth.uid()::text || '/%' or public.is_admin() or ((public.portal_current_resident() is not null or public.portal_gallery_public())
    and exists (select 1 from public.portal_photos p where p.status = 'approved' and p.path = regexp_replace(p_name, '(-s)?\.jpg$', '')))
$$;
create function public.portal_photo_can_upload(p_name text) returns boolean language sql stable security definer set search_path to '' as $$
  select public.portal_current_resident() is not null and p_name ~ ('^' || auth.uid()::text || '/[0-9a-f-]{36}(-s)?\.jpg$')
    and (select count(*) from storage.objects o where o.bucket_id = 'portal-photos' and o.name like auth.uid()::text || '/%') < 400
    -- a file cannot be swapped for another one after its photo was sent in or approved
    and not exists (select 1 from public.portal_photos p where p.path = regexp_replace(p_name, '(-s)?\.jpg$', ''))
$$;

revoke all on function public.portal_gallery_public(), public.portal_short_name(text), public.portal_gallery(), public.portal_photo_add(jsonb), public.portal_photo_like(uuid,boolean),
  public.portal_photo_comment(uuid,text), public.portal_comment_hide(uuid), public.portal_photo_remove(uuid), public.portal_admin_photo(uuid,boolean),
  public.portal_photo_visible(text), public.portal_photo_can_upload(text) from public, anon, authenticated;
grant execute on function public.portal_gallery(), public.portal_photo_visible(text) to anon, authenticated;
grant execute on function public.portal_photo_add(jsonb), public.portal_photo_like(uuid,boolean), public.portal_photo_comment(uuid,text), public.portal_comment_hide(uuid),
  public.portal_photo_remove(uuid), public.portal_admin_photo(uuid,boolean), public.portal_photo_can_upload(text) to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values ('portal-photos', 'portal-photos', false, 4194304, array['image/jpeg']);
create policy portal_photos_read on storage.objects for select to anon, authenticated using (bucket_id = 'portal-photos' and public.portal_photo_visible(name));
create policy portal_photos_upload on storage.objects for insert to authenticated with check (bucket_id = 'portal-photos' and public.portal_photo_can_upload(name));
create policy portal_photos_delete on storage.objects for delete to authenticated using (bucket_id = 'portal-photos' and (name like (select auth.uid())::text || '/%' or public.is_admin()));
