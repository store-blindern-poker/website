-- 0027: the hall of fame is a list of tournaments, each with a photo, a
-- write-up and its results.
--
-- 0026 gave a season a champion_member_id. Within the hour it was clear that
-- was the wrong shape. The club's history starts before this database:
-- Season 1 (Fall 2025) and Season 2 (Spring 2026) were played on paper, and
-- their players are pseudonyms with no member row to point at. And what the
-- club wants to keep is not one name per season but the night itself: the
-- final, the special tournament, who went out in which level, a photo from
-- the table. So the hall of fame is its own small table, written by an
-- organiser after the night, and the champion of a season is simply the
-- winner of its final entry. champion_member_id and set_season_champion()
-- are removed here; nothing was ever stored in them.
--
-- WHY PSEUDONYMS ARE TEXT HERE, NOT MEMBER IDS. A results list is a record
-- of what was announced in the room, under the names people played under
-- that night. It must outlive a pseudonym change and a removed member, and
-- it must be able to hold players who never had an account. Nothing in this
-- table is a real name and nothing joins it to member_private.
--
-- PHOTOS live in the public "hall-of-fame" storage bucket for entries added
-- from the console. The three historic photos are committed under
-- assets/img/hof/ and referenced by path. Everyone pictured had already
-- appeared in the club's own Facebook posts of the same photos.
--
-- held_on and date_precision: the Pot-Limit Omaha special in Spring 2026 has
-- no recorded date. Rather than invent one, the row carries an approximate
-- date for ordering and date_precision = 'season', and the page shows the
-- season instead of a day. An organiser who finds the real date sets it and
-- switches the precision back to 'day'.
--
-- Error codes the console passes through:
--   P0065  a required field is missing (title, season, date)
--   P0066  results are not a list of {place, pseudonym, detail}

-- ---------------------------------------------------------------------------
-- 1. Take back 0026's champion field
-- ---------------------------------------------------------------------------
drop function if exists public.set_season_champion(uuid, text);
alter table public.seasons drop constraint if exists seasons_champion_enrolled;

drop view if exists public.v_hall_of_fame;
alter table public.seasons drop column if exists champion_member_id;

-- The season summary keeps everything but the champion: the hall of fame page
-- still shows the season in play, with its rounds and players.
create view public.v_hall_of_fame as
select s.id as season_id, s.slug, s.name, s.starts_on, s.ends_on,
       s.status, s.is_current,
       (select count(*) from public.nights n
         where n.season_id = s.id and n.status = 'settled'
           and n.counts_as_round and n.deleted_at is null)       as rounds,
       (select count(distinct e.member_id) from public.entries e
          join public.nights n on n.id = e.night_id
         where n.season_id = s.id and n.status = 'settled'
           and n.deleted_at is null and e.voided_at is null)     as players
  from public.seasons s;
grant select on public.v_hall_of_fame to anon, authenticated;

comment on view public.v_hall_of_fame is
  'One row per season in the database: settled rounds and distinct players. Champions come from hall_of_fame_entries of kind final.';

-- ---------------------------------------------------------------------------
-- 2. The entries
-- ---------------------------------------------------------------------------
create table if not exists public.hall_of_fame_entries (
  id              uuid primary key default gen_random_uuid(),
  kind            text not null default 'final'
                  check (kind in ('final','special','tournament')),
  season          text not null,          -- "Season 2, Spring 2026"
  title           text not null,          -- "Season 2 final"
  held_on         date not null,
  date_precision  text not null default 'day'
                  check (date_precision in ('day','season')),
  venue           text,
  start_time      time,
  end_time        time,
  players         integer check (players is null or players > 0),
  description     text,
  photo_url       text,
  photo_alt       text,
  album_url       text,
  -- [{ "place": 1, "pseudonym": "Whiskey", "detail": "Stack 42,700" }, ...]
  results         jsonb not null default '[]'::jsonb
                  check (jsonb_typeof(results) = 'array'),
  created_at      timestamptz not null default now(),
  created_by      uuid references public.members(id),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz
);

comment on table public.hall_of_fame_entries is
  'One finished tournament for the hall of fame: write-up, photo, results by pseudonym. Written only through save_hof_entry() and remove_hof_entry().';

alter table public.hall_of_fame_entries enable row level security;
revoke all on public.hall_of_fame_entries from anon, authenticated;

create or replace view public.v_hall_of_fame_entries as
select id, kind, season, title, held_on, date_precision, venue,
       start_time, end_time, players, description,
       photo_url, photo_alt, album_url, results
  from public.hall_of_fame_entries
 where deleted_at is null;
grant select on public.v_hall_of_fame_entries to anon, authenticated;

comment on view public.v_hall_of_fame_entries is
  'Public hall of fame entries, removed ones excluded. Pseudonyms only.';

-- One function for add and edit: p_id NULL adds. Every field is sent every
-- time, so an emptied box clears its field; the console always has the whole
-- row in front of it.
create or replace function public.save_hof_entry(
  p_id uuid,
  p_kind text,
  p_season text,
  p_title text,
  p_held_on date,
  p_date_precision text default 'day',
  p_venue text default null,
  p_start_time time default null,
  p_end_time time default null,
  p_players integer default null,
  p_description text default null,
  p_photo_url text default null,
  p_photo_alt text default null,
  p_album_url text default null,
  p_results jsonb default '[]'::jsonb
) returns public.hall_of_fame_entries
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_row public.hall_of_fame_entries; r jsonb;
begin
  if not public.is_admin() then raise exception 'admin only' using errcode = '42501'; end if;

  if nullif(btrim(coalesce(p_title, '')), '') is null
     or nullif(btrim(coalesce(p_season, '')), '') is null
     or p_held_on is null then
    raise exception 'an entry needs a title, a season and a date' using errcode = 'P0065';
  end if;

  if p_results is null or jsonb_typeof(p_results) <> 'array' then
    raise exception 'results must be a list' using errcode = 'P0066';
  end if;
  for r in select * from jsonb_array_elements(p_results) loop
    if jsonb_typeof(r) <> 'object'
       or jsonb_typeof(r -> 'place') <> 'number'
       or nullif(btrim(coalesce(r ->> 'pseudonym', '')), '') is null then
      raise exception 'every result needs a place number and a pseudonym' using errcode = 'P0066';
    end if;
  end loop;

  if p_id is null then
    insert into public.hall_of_fame_entries
      (kind, season, title, held_on, date_precision, venue, start_time, end_time,
       players, description, photo_url, photo_alt, album_url, results, created_by)
    values
      (coalesce(p_kind, 'final'), btrim(p_season), btrim(p_title), p_held_on,
       coalesce(p_date_precision, 'day'),
       nullif(btrim(coalesce(p_venue, '')), ''), p_start_time, p_end_time,
       p_players, nullif(btrim(coalesce(p_description, '')), ''),
       nullif(btrim(coalesce(p_photo_url, '')), ''),
       nullif(btrim(coalesce(p_photo_alt, '')), ''),
       nullif(btrim(coalesce(p_album_url, '')), ''),
       p_results, public.current_member_id())
    returning * into v_row;
  else
    update public.hall_of_fame_entries set
      kind = coalesce(p_kind, kind),
      season = btrim(p_season),
      title = btrim(p_title),
      held_on = p_held_on,
      date_precision = coalesce(p_date_precision, 'day'),
      venue = nullif(btrim(coalesce(p_venue, '')), ''),
      start_time = p_start_time,
      end_time = p_end_time,
      players = p_players,
      description = nullif(btrim(coalesce(p_description, '')), ''),
      photo_url = nullif(btrim(coalesce(p_photo_url, '')), ''),
      photo_alt = nullif(btrim(coalesce(p_photo_alt, '')), ''),
      album_url = nullif(btrim(coalesce(p_album_url, '')), ''),
      results = p_results,
      updated_at = now()
    where id = p_id and deleted_at is null
    returning * into v_row;
    if v_row.id is null then raise exception 'no such entry'; end if;
  end if;
  return v_row;
end $$;
revoke all on function public.save_hof_entry(uuid, text, text, text, date, text, text,
  time, time, integer, text, text, text, text, jsonb) from public, anon, authenticated;
grant execute on function public.save_hof_entry(uuid, text, text, text, date, text, text,
  time, time, integer, text, text, text, text, jsonb) to authenticated;

-- Soft delete, like nights and members: a removed entry is gone from the page
-- and still in the table, so a mis-tap is a one-line SQL restore.
create or replace function public.remove_hof_entry(p_id uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.is_admin() then raise exception 'admin only' using errcode = '42501'; end if;
  update public.hall_of_fame_entries set deleted_at = now() where id = p_id;
end $$;
revoke all on function public.remove_hof_entry(uuid) from public, anon, authenticated;
grant execute on function public.remove_hof_entry(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Photo storage
-- Public read (the page is public), admin write. 5 MB cap and images only:
-- the console shrinks a photo to 1600px before upload, so a real one is a few
-- hundred kilobytes, and the cap only stops a mistake.
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('hall-of-fame', 'hall-of-fame', true, 5242880,
        array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
  set public = true, file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists hof_photos_admin_insert on storage.objects;
create policy hof_photos_admin_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'hall-of-fame' and public.is_admin());
drop policy if exists hof_photos_admin_update on storage.objects;
create policy hof_photos_admin_update on storage.objects for update to authenticated
  using (bucket_id = 'hall-of-fame' and public.is_admin());
drop policy if exists hof_photos_admin_delete on storage.objects;
create policy hof_photos_admin_delete on storage.objects for delete to authenticated
  using (bucket_id = 'hall-of-fame' and public.is_admin());

-- ---------------------------------------------------------------------------
-- 4. The history before this database, from the club's own announcements.
-- Guarded by title, so re-running this file never duplicates a row.
-- ---------------------------------------------------------------------------
insert into public.hall_of_fame_entries
  (kind, season, title, held_on, date_precision, venue, players, description,
   photo_url, photo_alt, results)
select 'final', 'Season 1, Fall 2025', 'Season 1 final', date '2025-11-22', 'day',
  'Nils Henrik Abels Hus, top floor', 11,
  'After nine rounds, eleven finalists met on the top floor of Nils Henrik Abels Hus, with the whole of Oslo out of the window. More than three hours in, the last two players went all in, A2 against K4. A pair of aces took it.',
  '/assets/img/hof/season-1-final.jpg',
  'A finalist in a flat cap and sunglasses at the Season 1 final table, chips in the foreground',
  '[{"place":1,"pseudonym":"Wildcard","detail":"Champion"}]'::jsonb
where not exists (select 1 from public.hall_of_fame_entries where title = 'Season 1 final');

insert into public.hall_of_fame_entries
  (kind, season, title, held_on, date_precision, players, description,
   photo_url, photo_alt, results)
select 'special', 'Season 2, Spring 2026', 'Pot-Limit Omaha Extreme', date '2026-04-01', 'season', 28,
  'The special tournament of the year: poker with a twist. 28 players, and everyone who took part got 5,000 points.',
  '/assets/img/hof/plo-extreme.jpg',
  'The three winners of Pot-Limit Omaha Extreme, one holding a prize wheel, chips on the table in front',
  '[{"place":1,"pseudonym":"Imposter"},
    {"place":2,"pseudonym":"The Artist"},
    {"place":3,"pseudonym":"Wildcard"},
    {"place":4,"pseudonym":"Whiskey"},
    {"place":5,"pseudonym":"Cruze"},
    {"place":6,"pseudonym":"Bluff"},
    {"place":7,"pseudonym":"Attorney"},
    {"place":8,"pseudonym":"Greven av Monte Carlo"},
    {"place":9,"pseudonym":"The Duke"},
    {"place":10,"pseudonym":"Lil Teh"},
    {"place":11,"pseudonym":"Black Widow"},
    {"place":12,"pseudonym":"Big J / Lil Zack"}]'::jsonb
where not exists (select 1 from public.hall_of_fame_entries where title = 'Pot-Limit Omaha Extreme');

insert into public.hall_of_fame_entries
  (kind, season, title, held_on, date_precision, venue, start_time, end_time, players,
   description, photo_url, photo_alt, album_url, results)
select 'final', 'Season 2, Spring 2026', 'Season 2 final', date '2026-05-10', 'day',
  'Abelstua, Nils Henrik Abels Hus', time '12:30', time '18:00', 17,
  'Seventeen finalists on a Sunday in Abelstua, with the blinds going up every twelve minutes. Below is the stack each player started with and when they went out, as the time left in that level. Thanks to Bluff for the blind structure. That was Season 2.',
  '/assets/img/hof/season-2-final.jpg',
  'The Season 2 top three in Abelstua, holding their prizes',
  'https://photos.google.com/share/AF1QipMzVUC3SdErPbBTB8xJm317fcE-wHH6i9zNnLOQb2kld_Mr2Mbk-X3rJndoqSCjug?key=WTY3WG1PS05hVDRTcXZleEx0UzR6aUJoVHFmZXZn',
  '[{"place":1,"pseudonym":"Whiskey","detail":"Started on 42,700. Winner"},
    {"place":2,"pseudonym":"The Goass","detail":"Started on 41,858. Out in level 21, 05:32 left"},
    {"place":3,"pseudonym":"Kitaï","detail":"Started on 42,331. Out in level 20, 08:15 left"},
    {"place":4,"pseudonym":"Big Bear","detail":"Started on 53,951. Out in level 19, 10:15 left"},
    {"place":5,"pseudonym":"The Artist","detail":"Started on 49,883. Out in level 18, 07:45 left"},
    {"place":6,"pseudonym":"Bluff","detail":"Started on 59,830. Out in level 17, 01:50 left"},
    {"place":7,"pseudonym":"Cruze","detail":"Started on 100,000. Out in level 16, 09:40 left"},
    {"place":8,"pseudonym":"Walrus","detail":"Started on 66,161. Out in level 15, 00:00 left"},
    {"place":9,"pseudonym":"Imposter","detail":"Started on 52,723. Out in level 15, 05:42 left"},
    {"place":10,"pseudonym":"Happy","detail":"Started on 74,649. Out in level 14, 05:22 left"},
    {"place":11,"pseudonym":"The Duke","detail":"Started on 50,633. Out in level 13, 10:38 left"},
    {"place":12,"pseudonym":"Fork","detail":"Started on 24,761. Out in level 12, 01:07 left"},
    {"place":13,"pseudonym":"Hennessy","detail":"Started on 35,784. Out in level 11, 01:30 left"},
    {"place":14,"pseudonym":"Kingpin","detail":"Started on 80,866. Out in level 11, 02:50 left"},
    {"place":15,"pseudonym":"Katsuo","detail":"Started on 46,274. Out in level 11, 08:50 left"},
    {"place":16,"pseudonym":"Amelia","detail":"Started on 13,544. Out in level 8, 08:42 left"},
    {"place":17,"pseudonym":"Aces","detail":"Started on 24,834. Out in level 6, 01:00 left"}]'::jsonb
where not exists (select 1 from public.hall_of_fame_entries where title = 'Season 2 final');
