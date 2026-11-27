-- 0028: the hall of fame in Norwegian too.
--
-- /no/hall-of-fame reads the same entries as the English page. Titles,
-- seasons and write-ups are prose an organiser typed, so they cannot be
-- translated by the page; each entry gets optional Norwegian fields, and the
-- Norwegian page falls back to the English text wherever one is empty. That
-- is the same rule js/i18n.js follows: Norwegian is added on top, and its
-- absence never breaks anything.
--
-- A result's Norwegian note lives inside the results array as "detail_nb",
-- next to "detail", so a line and its translation cannot drift apart.
--
-- save_hof_entry gains four parameters, so the 15-argument version from 0027
-- is dropped: two overloads make PostgREST refuse the call as ambiguous.

alter table public.hall_of_fame_entries add column if not exists season_nb text;
alter table public.hall_of_fame_entries add column if not exists title_nb text;
alter table public.hall_of_fame_entries add column if not exists description_nb text;
alter table public.hall_of_fame_entries add column if not exists photo_alt_nb text;

-- Columns appended at the end, so CREATE OR REPLACE keeps the grants.
create or replace view public.v_hall_of_fame_entries as
select id, kind, season, title, held_on, date_precision, venue,
       start_time, end_time, players, description,
       photo_url, photo_alt, album_url, results,
       season_nb, title_nb, description_nb, photo_alt_nb
  from public.hall_of_fame_entries
 where deleted_at is null;

drop function if exists public.save_hof_entry(uuid, text, text, text, date, text, text,
  time, time, integer, text, text, text, text, jsonb);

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
  p_results jsonb default '[]'::jsonb,
  p_season_nb text default null,
  p_title_nb text default null,
  p_description_nb text default null,
  p_photo_alt_nb text default null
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
       players, description, photo_url, photo_alt, album_url, results, created_by,
       season_nb, title_nb, description_nb, photo_alt_nb)
    values
      (coalesce(p_kind, 'final'), btrim(p_season), btrim(p_title), p_held_on,
       coalesce(p_date_precision, 'day'),
       nullif(btrim(coalesce(p_venue, '')), ''), p_start_time, p_end_time,
       p_players, nullif(btrim(coalesce(p_description, '')), ''),
       nullif(btrim(coalesce(p_photo_url, '')), ''),
       nullif(btrim(coalesce(p_photo_alt, '')), ''),
       nullif(btrim(coalesce(p_album_url, '')), ''),
       p_results, public.current_member_id(),
       nullif(btrim(coalesce(p_season_nb, '')), ''),
       nullif(btrim(coalesce(p_title_nb, '')), ''),
       nullif(btrim(coalesce(p_description_nb, '')), ''),
       nullif(btrim(coalesce(p_photo_alt_nb, '')), ''))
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
      season_nb = nullif(btrim(coalesce(p_season_nb, '')), ''),
      title_nb = nullif(btrim(coalesce(p_title_nb, '')), ''),
      description_nb = nullif(btrim(coalesce(p_description_nb, '')), ''),
      photo_alt_nb = nullif(btrim(coalesce(p_photo_alt_nb, '')), ''),
      updated_at = now()
    where id = p_id and deleted_at is null
    returning * into v_row;
    if v_row.id is null then raise exception 'no such entry'; end if;
  end if;
  return v_row;
end $$;
revoke all on function public.save_hof_entry(uuid, text, text, text, date, text, text,
  time, time, integer, text, text, text, text, jsonb, text, text, text, text)
  from public, anon, authenticated;
grant execute on function public.save_hof_entry(uuid, text, text, text, date, text, text,
  time, time, integer, text, text, text, text, jsonb, text, text, text, text)
  to authenticated;

-- The three historic entries, in the club's own Norwegian from the original
-- announcements. Only fills empty fields, so it never overwrites an edit.
update public.hall_of_fame_entries set
  season_nb = coalesce(season_nb, 'Sesong 1, høsten 2025'),
  title_nb = coalesce(title_nb, 'Finalen i sesong 1'),
  description_nb = coalesce(description_nb,
    'Etter ni runder var det klart for finale. Elleve finalister møttes i øverste etasje av Nils Henrik Abels hus, med utsikt over hele Oslo. Etter over tre timer med spill gikk de to siste spillerne all in, A2 mot K4, og jammen ble par i ess vinnerhånden.'),
  photo_alt_nb = coalesce(photo_alt_nb,
    'En finalist med sixpence og solbriller ved finalebordet i sesong 1, sjetonger i forgrunnen'),
  results = '[{"place":1,"pseudonym":"Wildcard","detail":"Champion","detail_nb":"Mester"}]'::jsonb
where title = 'Season 1 final' and season_nb is null;

update public.hall_of_fame_entries set
  season_nb = coalesce(season_nb, 'Sesong 2, våren 2026'),
  title_nb = coalesce(title_nb, 'Pot-Limit Omaha Extreme'),
  description_nb = coalesce(description_nb,
    'Årets spesialturnering: poker med en vri. 28 spillere, og alle som deltok fikk 5 000 poeng.'),
  photo_alt_nb = coalesce(photo_alt_nb,
    'De tre vinnerne av Pot-Limit Omaha Extreme, én med et lykkehjul, sjetonger på bordet foran')
where title = 'Pot-Limit Omaha Extreme' and season_nb is null;

update public.hall_of_fame_entries set
  season_nb = coalesce(season_nb, 'Sesong 2, våren 2026'),
  title_nb = coalesce(title_nb, 'Finalen i sesong 2'),
  description_nb = coalesce(description_nb,
    'Sytten finalister en søndag i Abelstua, med blindene opp hvert tolvte minutt. Under står stacken hver spiller startet med, og når de røk ut, som tiden som var igjen av levelet. Takk til Bluff for blindstrukturen. Med det var sesong 2 over.'),
  photo_alt_nb = coalesce(photo_alt_nb, 'Topp tre fra sesong 2 i Abelstua, med premiene sine'),
  results = '[{"place":1,"pseudonym":"Whiskey","detail":"Started on 42,700. Winner","detail_nb":"Startet med 42 700. Vinner"},
    {"place":2,"pseudonym":"The Goass","detail":"Started on 41,858. Out in level 21, 05:32 left","detail_nb":"Startet med 41 858. Ute i level 21, 05:32 igjen"},
    {"place":3,"pseudonym":"Kitaï","detail":"Started on 42,331. Out in level 20, 08:15 left","detail_nb":"Startet med 42 331. Ute i level 20, 08:15 igjen"},
    {"place":4,"pseudonym":"Big Bear","detail":"Started on 53,951. Out in level 19, 10:15 left","detail_nb":"Startet med 53 951. Ute i level 19, 10:15 igjen"},
    {"place":5,"pseudonym":"The Artist","detail":"Started on 49,883. Out in level 18, 07:45 left","detail_nb":"Startet med 49 883. Ute i level 18, 07:45 igjen"},
    {"place":6,"pseudonym":"Bluff","detail":"Started on 59,830. Out in level 17, 01:50 left","detail_nb":"Startet med 59 830. Ute i level 17, 01:50 igjen"},
    {"place":7,"pseudonym":"Cruze","detail":"Started on 100,000. Out in level 16, 09:40 left","detail_nb":"Startet med 100 000. Ute i level 16, 09:40 igjen"},
    {"place":8,"pseudonym":"Walrus","detail":"Started on 66,161. Out in level 15, 00:00 left","detail_nb":"Startet med 66 161. Ute i level 15, 00:00 igjen"},
    {"place":9,"pseudonym":"Imposter","detail":"Started on 52,723. Out in level 15, 05:42 left","detail_nb":"Startet med 52 723. Ute i level 15, 05:42 igjen"},
    {"place":10,"pseudonym":"Happy","detail":"Started on 74,649. Out in level 14, 05:22 left","detail_nb":"Startet med 74 649. Ute i level 14, 05:22 igjen"},
    {"place":11,"pseudonym":"The Duke","detail":"Started on 50,633. Out in level 13, 10:38 left","detail_nb":"Startet med 50 633. Ute i level 13, 10:38 igjen"},
    {"place":12,"pseudonym":"Fork","detail":"Started on 24,761. Out in level 12, 01:07 left","detail_nb":"Startet med 24 761. Ute i level 12, 01:07 igjen"},
    {"place":13,"pseudonym":"Hennessy","detail":"Started on 35,784. Out in level 11, 01:30 left","detail_nb":"Startet med 35 784. Ute i level 11, 01:30 igjen"},
    {"place":14,"pseudonym":"Kingpin","detail":"Started on 80,866. Out in level 11, 02:50 left","detail_nb":"Startet med 80 866. Ute i level 11, 02:50 igjen"},
    {"place":15,"pseudonym":"Katsuo","detail":"Started on 46,274. Out in level 11, 08:50 left","detail_nb":"Startet med 46 274. Ute i level 11, 08:50 igjen"},
    {"place":16,"pseudonym":"Amelia","detail":"Started on 13,544. Out in level 8, 08:42 left","detail_nb":"Startet med 13 544. Ute i level 8, 08:42 igjen"},
    {"place":17,"pseudonym":"Aces","detail":"Started on 24,834. Out in level 6, 01:00 left","detail_nb":"Startet med 24 834. Ute i level 6, 01:00 igjen"}]'::jsonb
where title = 'Season 2 final' and season_nb is null;
