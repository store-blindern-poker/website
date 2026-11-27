-- 0026: a night has a start and an end, and the club has a memory.
--
-- TWO THINGS, applied together because the second reads the first.
--
-- 1. TIMES ON A NIGHT.
--
-- nights has carried a date since 0001 and never a time. The events page
-- filled the gap with the house hours, 18:00 to 20:30, or with whatever
-- data/events.json said for the same date. So a night that started at 17:00,
-- or a finale that ran late, could not be advertised from the console at
-- all: js/app.js said so in a comment, "the honest fix is columns on nights
-- plus fields in admin.html". This is those columns.
--
-- start_time and end_time are plain `time`, Oslo wall-clock, for the same
-- reason played_on is a plain date: the night happens in one room in one
-- city, and a timestamptz would invite a conversion that can only go wrong
-- twice a year. NULL means the house hours. The page fills them in; the
-- database does not pretend to know them.
--
-- NEITHER FREEZES. 0012 froze the five fields that carry arithmetic. A start
-- time carries none: nothing is booked against it at check-in and
-- recompute_season() never reads it. Moving doors from 18:00 to 18:30 on the
-- day is exactly the late change the editable fields exist for.
--
-- update_night takes them as TEXT, with the same convention as the venue:
-- NULL leaves the field alone, an empty string clears it back to the house
-- hours, anything else is cast to time and refused if it is not one. A time
-- parameter would have no way to say "clear".
--
-- 2. THE HALL OF FAME.
--
-- rules.html has promised since launch that the hall of fame is permanent,
-- and nothing in the database could produce one. Three anon-readable views,
-- pseudonyms only, and one admin write:
--
--   seasons.champion_member_id + set_season_champion()
--     The champion is crowned at the final table, which is not a scoring
--     event: Fall 2026 had a separate "final table" night that touched no
--     points. So the champion is NOT whoever tops the points table, and the
--     database cannot work it out. An organiser records it. Until they do,
--     the page shows the points podium and says the title is not settled.
--
--   v_hall_of_fame      one row per season: champion, players, rounds.
--   v_season_podiums    top three of each season by settled points.
--   v_past_nights       every settled night, with its times and headcount.
--                       This is the view js/app.js deferred in its "PAST
--                       NIGHTS" comment. No code column, no RSVP counts.
--   v_round_podiums     top three of each settled, points-bearing night by
--                       net points, positive results only.
--
-- WHAT THIS MAKES PUBLIC. v_round_podiums publishes, under a pseudonym, a
-- player's net result on a night they placed top three in. 0024 already
-- publishes everyone's change on the last round, and 0025 everyone's balance
-- after every round of the current season, so this is the same class of
-- fact the board has always shown, kept past the end of a season. Only
-- positive results are listed: the hall of fame names good nights, and a
-- table of everybody's worst Friday is not something this club needs. No
-- real name, no email and no member_id is reachable from any of these views.
--
-- pseudonym_at_time throughout, never members.pseudonym: 0005 keeps past
-- seasons under the name they were played under, and "under the pseudonym
-- it was won under" is what rules.html promises.
--
-- Signatures change on create_night (10 to 12 arguments) and update_night
-- (12 to 14). The old ones are DROPPED, as 0012 and 0015 did, because two
-- overloads make PostgREST refuse the call as ambiguous.

-- ---------------------------------------------------------------------------
-- 1. Times
-- ---------------------------------------------------------------------------
alter table public.nights add column if not exists start_time time;
alter table public.nights add column if not exists end_time time;

comment on column public.nights.start_time is
  'Oslo wall-clock start. NULL means the house hours (18:00), filled in by the page. Never frozen: carries no arithmetic.';
comment on column public.nights.end_time is
  'Oslo wall-clock end. NULL means the house hours (20:30). May be earlier than start_time for a night that runs past midnight.';

-- Column-level grant on nights (code is excluded), so new columns get no
-- access until named. js/sb.js selects nights by named columns and will fail
-- outright if this grant is missing, so it ships in the same file.
grant select (start_time, end_time) on public.nights to authenticated;

drop function if exists public.create_night(uuid, date, text, public.night_kind,
  integer, integer, boolean, boolean, text, text);

create or replace function public.create_night(
  p_season_id uuid,
  p_played_on date,
  p_title text default null,
  p_kind public.night_kind default 'tournament',
  p_stack_size integer default null,
  p_attendance_bonus integer default null,
  p_counts_as_round boolean default true,
  p_affects_points boolean default true,
  p_location text default null,
  p_location_url text default null,
  p_start_time time default null,
  p_end_time time default null
) returns public.nights
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_row public.nights; v_no smallint;
begin
  if not public.is_admin() then raise exception 'admin only' using errcode = '42501'; end if;
  select coalesce(max(night_no), 0) + 1 into v_no
    from public.nights where season_id = p_season_id;
  insert into public.nights
    (season_id, night_no, played_on, title, kind, counts_as_round, affects_points,
     stack_size, attendance_bonus, location, location_url, start_time, end_time)
  values
    (p_season_id, v_no, p_played_on, nullif(btrim(coalesce(p_title,'')), ''), p_kind,
     p_counts_as_round, coalesce(p_affects_points, true),
     coalesce(p_stack_size, 10000), coalesce(p_attendance_bonus, 5000),
     nullif(btrim(coalesce(p_location,'')), ''),
     nullif(btrim(coalesce(p_location_url,'')), ''),
     p_start_time, p_end_time)
  returning * into v_row;
  return v_row;
end $$;
revoke all on function public.create_night(uuid, date, text, public.night_kind,
  integer, integer, boolean, boolean, text, text, time, time)
  from public, anon, authenticated;
grant execute on function public.create_night(uuid, date, text, public.night_kind,
  integer, integer, boolean, boolean, text, text, time, time)
  to authenticated;

-- The body is 0019's, unchanged except for the two time fields: parsed up
-- front, so a bad value is refused before anything is written, and applied
-- in the same UPDATE as everything else.
drop function if exists public.update_night(uuid, text, text, text, text, date,
  public.night_kind, integer, integer, boolean, boolean, integer);

create or replace function public.update_night(
  p_night_id uuid,
  p_title text default null, p_location text default null,
  p_location_url text default null, p_notes text default null,
  p_played_on date default null, p_kind public.night_kind default null,
  p_stack_size integer default null, p_attendance_bonus integer default null,
  p_counts_as_round boolean default null, p_affects_points boolean default null,
  p_capacity integer default null,
  p_start_time text default null, p_end_time text default null)
returns public.nights
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_night public.nights; v_entries int; v_row public.nights;
  v_start time; v_end time;
begin
  if not public.is_admin() then raise exception 'admin only' using errcode = '42501'; end if;

  select * into strict v_night from public.nights where id = p_night_id;
  if v_night.status in ('settled','void') then
    raise exception 'that night is finished. Reopen it for corrections first'
      using errcode = 'P0060';
  end if;

  select count(*) into v_entries from public.entries
   where night_id = p_night_id and voided_at is null;

  -- Scoring fields are frozen once anyone has checked in. Capacity and the
  -- two times are NOT among them: they change nothing that has been scored.
  if v_entries > 0 and (
       (p_stack_size       is not null and p_stack_size       <> v_night.stack_size)
    or (p_attendance_bonus is not null and p_attendance_bonus <> v_night.attendance_bonus)
    or (p_counts_as_round  is not null and p_counts_as_round  <> v_night.counts_as_round)
    or (p_affects_points   is not null and p_affects_points   <> v_night.affects_points)
    or (p_played_on        is not null and p_played_on        <> v_night.played_on)
  ) then
    raise exception '% player(s) have already checked in, so the stack, bonus, date and scoring flags are locked. The title, venue, times, capacity and notes can still be changed',
      v_entries using errcode = 'P0061';
  end if;

  if p_stack_size is not null and p_stack_size < 0 then
    raise exception 'stack size cannot be negative';
  end if;
  if p_attendance_bonus is not null and p_attendance_bonus < 0 then
    raise exception 'attendance bonus cannot be negative';
  end if;
  if p_capacity is not null and p_capacity < 0 then
    raise exception 'capacity cannot be negative';
  end if;

  begin
    v_start := nullif(btrim(p_start_time), '')::time;
    v_end   := nullif(btrim(p_end_time), '')::time;
  exception when others then
    raise exception 'a time must look like 18:00' using errcode = 'P0063';
  end;

  -- Same guard as 0019: a hand-set deadline must not end up before the night.
  if p_played_on is not null and p_played_on <> v_night.played_on
     and v_night.reports_close_at is not null
     and v_night.reports_close_at
         < ((p_played_on + 1) + time '00:00') at time zone 'Europe/Oslo' then
    raise exception 'this night has a reporting deadline of %. Moving the date does not move it, and it would then fall before the end of %. Ask whoever set it to clear it with set_reports_close, or to set it again for the new date',
      to_char(v_night.reports_close_at at time zone 'Europe/Oslo', 'HH24:MI on DD Mon'),
      to_char(p_played_on, 'DD Mon')
      using errcode = 'P0062';
  end if;

  update public.nights set
    title            = case when p_title is null then title
                            else nullif(btrim(p_title), '') end,
    location         = case when p_location is null then location
                            else nullif(btrim(p_location), '') end,
    location_url     = case when p_location_url is null then location_url
                            else nullif(btrim(p_location_url), '') end,
    notes            = case when p_notes is null then notes
                            else nullif(btrim(p_notes), '') end,
    played_on        = coalesce(p_played_on, played_on),
    kind             = coalesce(p_kind, kind),
    stack_size       = coalesce(p_stack_size, stack_size),
    attendance_bonus = coalesce(p_attendance_bonus, attendance_bonus),
    counts_as_round  = coalesce(p_counts_as_round, counts_as_round),
    affects_points   = coalesce(p_affects_points, affects_points),
    capacity         = case when p_capacity is null then capacity
                            when p_capacity = 0    then null
                            else p_capacity end,
    start_time       = case when p_start_time is null then start_time else v_start end,
    end_time         = case when p_end_time   is null then end_time   else v_end   end
  where id = p_night_id
  returning * into v_row;

  return v_row;
end $$;
revoke all on function public.update_night(uuid, text, text, text, text, date,
  public.night_kind, integer, integer, boolean, boolean, integer, text, text)
  from public, anon, authenticated;
grant execute on function public.update_night(uuid, text, text, text, text, date,
  public.night_kind, integer, integer, boolean, boolean, integer, text, text)
  to authenticated;

-- Appended at the end, so CREATE OR REPLACE is enough and the existing
-- grants to anon and authenticated stay as 0015 left them.
create or replace view public.v_upcoming_nights as
  select n.id as night_id, n.season_id, n.played_on, n.title, n.kind,
         n.status, n.counts_as_round, n.affects_points,
         n.stack_size, n.attendance_bonus, n.reports_close_at,
         n.location, n.location_url, n.capacity,
         (select count(*) from public.rsvps r
           where r.night_id = n.id and r.response = 'going')     as going_count,
         (select count(*) from public.rsvps r
           where r.night_id = n.id and r.response = 'not_going') as not_going_count,
         n.start_time, n.end_time
    from public.nights n
   where n.status not in ('settled','void')
     and n.deleted_at is null
     and n.played_on >= current_date;

-- ---------------------------------------------------------------------------
-- 2. The champion
-- ---------------------------------------------------------------------------
alter table public.seasons add column if not exists champion_member_id uuid;
alter table public.seasons drop constraint if exists seasons_champion_enrolled;
-- The champion must have played the season. A composite key on the
-- enrolment, so a typo cannot crown somebody who never sat down.
alter table public.seasons add constraint seasons_champion_enrolled
  foreign key (id, champion_member_id)
  references public.season_enrollments (season_id, member_id)
  on delete restrict;

comment on column public.seasons.champion_member_id is
  'Crowned at the final table and recorded by an organiser with set_season_champion(). Not derived from points: the final table is not a scoring event.';

-- By pseudonym, because that is what an organiser knows, and matched against
-- the name the member played THAT season under, case-insensitively. NULL or
-- an empty string takes the title back, for a mistake.
create or replace function public.set_season_champion(
  p_season_id uuid, p_pseudonym text)
returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_member uuid; v_name text;
begin
  if not public.is_admin() then raise exception 'admin only' using errcode = '42501'; end if;
  perform 1 from public.seasons where id = p_season_id;
  if not found then raise exception 'no such season'; end if;

  if nullif(btrim(coalesce(p_pseudonym, '')), '') is null then
    update public.seasons set champion_member_id = null where id = p_season_id;
    return null;
  end if;

  select en.member_id, en.pseudonym_at_time into v_member, v_name
    from public.season_enrollments en
   where en.season_id = p_season_id
     and lower(btrim(en.pseudonym_at_time)) = lower(btrim(p_pseudonym))
   limit 1;
  if v_member is null then
    raise exception 'nobody played this season as "%". Check the spelling against the leaderboard',
      btrim(p_pseudonym) using errcode = 'P0064';
  end if;

  update public.seasons set champion_member_id = v_member where id = p_season_id;
  return v_name;
end $$;
revoke all on function public.set_season_champion(uuid, text) from public, anon, authenticated;
grant execute on function public.set_season_champion(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. The views. All run as owner, like every public view here (see the
-- migrations README): anon has no access to any base table.
-- ---------------------------------------------------------------------------

create or replace view public.v_hall_of_fame as
select s.id as season_id, s.slug, s.name, s.starts_on, s.ends_on,
       s.status, s.is_current,
       ch.pseudonym_at_time                                      as champion,
       (select count(*) from public.nights n
         where n.season_id = s.id and n.status = 'settled'
           and n.counts_as_round and n.deleted_at is null)       as rounds,
       (select count(distinct e.member_id) from public.entries e
          join public.nights n on n.id = e.night_id
         where n.season_id = s.id and n.status = 'settled'
           and n.deleted_at is null and e.voided_at is null)     as players
  from public.seasons s
  left join public.season_enrollments ch
    on ch.season_id = s.id and ch.member_id = s.champion_member_id;
grant select on public.v_hall_of_fame to anon, authenticated;

comment on view public.v_hall_of_fame is
  'One row per season for the hall of fame: the crowned champion (NULL until recorded), settled rounds and distinct players. Pseudonyms only.';

-- Settled points, never the live column: a podium must not flicker while a
-- round is in progress.
create or replace view public.v_season_podiums as
select * from (
  select sc.season_id,
         rank() over (partition by sc.season_id order by sc.points desc) as place,
         en.pseudonym_at_time as pseudonym,
         sc.points,
         sc.nights_played
    from public.season_scores sc
    join public.season_enrollments en
      on en.season_id = sc.season_id and en.member_id = sc.member_id
   where en.ranked and sc.nights_played > 0
) p
where p.place <= 3;
grant select on public.v_season_podiums to anon, authenticated;

comment on view public.v_season_podiums is
  'Top three of each season by settled points. Ties share a place. Pseudonyms only.';

create or replace view public.v_past_nights as
select n.id as night_id, n.season_id, n.night_no, n.played_on,
       n.start_time, n.end_time, n.title, n.kind,
       n.counts_as_round, n.affects_points, n.location,
       (select count(*) from public.entries e
         where e.night_id = n.id and e.voided_at is null) as players
  from public.nights n
 where n.status = 'settled'
   and n.deleted_at is null;
grant select on public.v_past_nights to anon, authenticated;

comment on view public.v_past_nights is
  'Every settled, not removed night: when, where, what kind and how many played. No code, no RSVPs.';

create or replace view public.v_round_podiums as
select * from (
  select n.season_id, n.id as night_id,
         rank() over (partition by n.id order by e.net_points desc) as place,
         en.pseudonym_at_time as pseudonym,
         e.net_points
    from public.entries e
    join public.nights n on n.id = e.night_id
    join public.season_enrollments en
      on en.season_id = e.season_id and en.member_id = e.member_id
   where n.status = 'settled'
     and n.deleted_at is null
     and n.affects_points
     and e.voided_at is null
     and e.net_points is not null
     and e.net_points > 0
     and en.ranked
) p
where p.place <= 3;
grant select on public.v_round_podiums to anon, authenticated;

comment on view public.v_round_podiums is
  'Top three net results of each settled night that counts for points, positive results only. Pseudonyms only.';
