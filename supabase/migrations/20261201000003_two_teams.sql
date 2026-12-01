-- Players in two teams (decisions 47-52).
-- In club tennis a player can be in a men's or ladies' team AND a mixed team,
-- and captain one but not the other. So:
--   * every team has a type: mens, ladies or mixed, with its own ranking ladder;
--   * a player is in at most one "level" team (mens/ladies) and one mixed team;
--   * profiles record gender: men's teams take men, ladies' teams women, and
--     every mixed pair is a man and a woman;
--   * playing up stays within a type, with a separate count per type;
--   * a player can't be picked or borrowed for two fixtures on the same day.
-- Captain rights were already per team (can_manage_squad), so they're unchanged.

-- =====================================================================
-- 1. Gender, team types and two-team membership
-- =====================================================================
alter table public.profiles add column gender text check (gender in ('male', 'female'));

alter table public.squads add column team_type text not null default 'mens'
  check (team_type in ('mens', 'ladies', 'mixed'));
alter table public.squads drop constraint squads_club_id_ranking_key;
alter table public.squads add constraint squads_club_type_ranking_key unique (club_id, team_type, ranking);

-- The membership "slot" a team type uses: men's and ladies' share one.
create or replace function public.team_slot(p_type text)
returns text
language sql immutable set search_path = ''
as $$
  select case when p_type = 'mixed' then 'mixed' else 'level' end
$$;

alter table public.squad_players add column slot text;
update public.squad_players sp
   set slot = public.team_slot(s.team_type)
  from public.squads s where s.id = sp.squad_id;
alter table public.squad_players alter column slot set not null;
alter table public.squad_players add constraint squad_players_slot_check check (slot in ('level', 'mixed'));
alter table public.squad_players drop constraint squad_players_pkey;
alter table public.squad_players add primary key (user_id, squad_id);
alter table public.squad_players add constraint squad_players_one_per_slot unique (user_id, slot);

-- Can a player of this gender be in this type of team? (null gender: no.)
create or replace function public.gender_fits(p_gender text, p_type text)
returns boolean
language sql immutable set search_path = ''
as $$
  select p_gender is not null
     and (p_type = 'mixed' or (p_type = 'mens' and p_gender = 'male') or (p_type = 'ladies' and p_gender = 'female'))
$$;

-- Fill in the slot and check the player suits the team.
create or replace function public.squad_players_check()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_type   text;
  v_name   text;
  v_gender text;
  v_who    text;
begin
  select team_type, name into v_type, v_name from public.squads where id = new.squad_id;
  select gender, first_name || ' ' || surname into v_gender, v_who from public.profiles where id = new.user_id;
  new.slot := public.team_slot(v_type);
  if v_gender is null then
    raise exception '% hasn''t said whether they''re a man or a woman yet, so can''t join a team', v_who;
  end if;
  if not public.gender_fits(v_gender, v_type) then
    raise exception '% can''t join % (a % team)', v_who, v_name,
      case v_type when 'mens' then 'men''s' else 'ladies''' end;
  end if;
  return new;
end;
$$;
revoke execute on function public.squad_players_check() from public, anon, authenticated;
create trigger squad_players_check before insert or update on public.squad_players
  for each row execute function public.squad_players_check();

-- Changing a team's type re-checks its players (and their slots).
create or replace function public.squads_type_changed()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  update public.squad_players set squad_id = squad_id where squad_id = new.id;
  return new;
end;
$$;
revoke execute on function public.squads_type_changed() from public, anon, authenticated;
create trigger squads_type_changed after update of team_type on public.squads
  for each row when (old.team_type is distinct from new.team_type)
  execute function public.squads_type_changed();

-- A player can't change gender to one that doesn't suit their teams.
create or replace function public.profiles_gender_check()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from public.squad_players sp join public.squads s on s.id = sp.squad_id
              where sp.user_id = new.id and not public.gender_fits(new.gender, s.team_type)) then
    raise exception 'That doesn''t match the teams you''re in. Ask your captain to move you first.';
  end if;
  return new;
end;
$$;
revoke execute on function public.profiles_gender_check() from public, anon, authenticated;
create trigger profiles_gender_check before update of gender on public.profiles
  for each row when (old.gender is distinct from new.gender)
  execute function public.profiles_gender_check();

-- Sign-up can send gender with the name.
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, first_name, surname, gender)
  values (
    new.id,
    coalesce(nullif(btrim(new.raw_user_meta_data ->> 'first_name'), ''), 'New'),
    coalesce(nullif(btrim(new.raw_user_meta_data ->> 'surname'), ''), 'Player'),
    case when new.raw_user_meta_data ->> 'gender' in ('male', 'female') then new.raw_user_meta_data ->> 'gender' end
  );
  return new;
end;
$$;

-- Mixed rubbers must be a man and a woman (covers results entered and sent).
create or replace function public.match_players_mixed_check()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_type   text;
  v_rubber int;
begin
  select s.team_type, m.rubber_number into v_type, v_rubber
    from public.matches m join public.fixtures f on f.id = m.fixture_id join public.squads s on s.id = f.squad_id
   where m.id = new.match_id;
  if v_type = 'mixed'
     and (select gender from public.profiles where id = new.user_id)
         is not distinct from (select gender from public.profiles where id = new.partner_user_id) then
    raise exception 'Rubber %: a mixed pair must be a man and a woman', v_rubber;
  end if;
  return new;
end;
$$;
revoke execute on function public.match_players_mixed_check() from public, anon, authenticated;
create trigger match_players_mixed_check before insert or update on public.match_players
  for each row execute function public.match_players_mixed_check();

-- What else a player is playing on a day: the other team's name, or null.
create or replace function public.playing_elsewhere(p_user uuid, p_date date, p_fixture bigint)
returns text
language sql stable security definer set search_path = ''
as $$
  select s.name
    from public.fixtures f join public.squads s on s.id = f.squad_id
   where f.fixture_date = p_date and f.id <> p_fixture
     and (exists (select 1 from public.team_selection_players t where t.fixture_id = f.id and t.user_id = p_user)
          or exists (select 1 from public.fixture_borrowed_players b where b.fixture_id = f.id and b.user_id = p_user))
   order by f.start_time
   limit 1
$$;
revoke execute on function public.playing_elsewhere(uuid, date, bigint) from public, anon, authenticated;

-- =====================================================================
-- 2. Playing up: same type only, counted per type
-- =====================================================================
drop function public.times_played_up(uuid, bigint);
create function public.times_played_up(p_user uuid, p_season bigint, p_type text)
returns int
language sql stable security definer set search_path = ''
as $$
  select count(*)::int
    from public.fixture_borrowed_players b
    join public.fixtures f on f.id = b.fixture_id
    join public.squads s on s.id = f.squad_id
   where b.user_id = p_user and f.season_id = p_season and s.team_type = p_type
$$;

create or replace function public.borrow_player(p_fixture bigint, p_user uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_fixture   public.fixtures%rowtype;
  v_ranking   int;
  v_limit     int;
  v_type      text;
  v_from      bigint;
  v_from_rank int;
  v_name      text;
  v_have      int;
  v_times     int;
  v_busy      text;
begin
  select * into v_fixture from public.fixtures where id = p_fixture;
  if v_fixture.id is null or not public.can_manage_squad(v_fixture.squad_id) then
    raise exception 'Only the squad captain can borrow players';
  end if;
  if v_fixture.fixture_date < current_date then
    raise exception 'This fixture has already been played';
  end if;
  if v_fixture.season_id is null then
    raise exception 'This fixture isn''t in a season';
  end if;
  if exists (select 1 from public.fixture_borrowed_players where fixture_id = p_fixture and user_id = p_user) then
    return;
  end if;

  select ranking, play_up_limit, team_type into v_ranking, v_limit, v_type
    from public.squads where id = v_fixture.squad_id;
  -- The player's team of the same type.
  select sp.squad_id, s.ranking into v_from, v_from_rank
    from public.squad_players sp join public.squads s on s.id = sp.squad_id
   where sp.user_id = p_user and s.club_id = v_fixture.club_id and s.team_type = v_type;
  if v_from is null or v_from_rank <= v_ranking then
    raise exception 'You can only borrow players from a lower team of the same type';
  end if;

  v_have := public.squad_available_count(p_fixture)
            + (select count(*) from public.fixture_borrowed_players where fixture_id = p_fixture);
  if v_have >= 4 then
    raise exception 'You already have 4 available players for this fixture';
  end if;

  select first_name || ' ' || surname into v_name from public.profiles where id = p_user;
  v_busy := public.playing_elsewhere(p_user, v_fixture.fixture_date, p_fixture);
  if v_busy is not null then
    raise exception '% is already playing for % that day', v_name, v_busy;
  end if;
  v_times := public.times_played_up(p_user, v_fixture.season_id, v_type);
  if v_limit = 0 then
    raise exception 'Your team''s rules don''t allow borrowing players (play-up limit 0)';
  end if;
  if v_times >= v_limit then
    raise exception '% has already played up % this season', v_name, public.times_text(v_times);
  end if;

  insert into public.fixture_borrowed_players (fixture_id, user_id, from_squad_id, borrowed_by)
  values (p_fixture, p_user, v_from, auth.uid());
  insert into public.availability (fixture_id, user_id, is_available)
  values (p_fixture, p_user, true)
  on conflict (fixture_id, user_id) do update set is_available = true, reason = null, submitted_at = now();

  perform public.send_push(array[p_user], 'You''re playing up',
    (select name from public.squads where id = v_fixture.squad_id) || ' need you '
      || (case when v_fixture.is_home then 'vs ' else '@ ' end) || v_fixture.opponent_name
      || ' on ' || to_char(v_fixture.fixture_date, 'Dy DD Mon') || '.',
    jsonb_build_object('type', 'fixture', 'fixture_id', p_fixture));
end;
$$;

drop function public.borrowable_players(bigint);
create function public.borrowable_players(p_fixture bigint)
returns table (user_id uuid, first_name text, surname text, squad_name text, form numeric,
               times_played_up int, limit_reached boolean, borrowed boolean, injured boolean,
               play_up_limit int, gender text, playing_elsewhere text)
language sql stable security definer set search_path = ''
as $$
  select p.id, p.first_name, p.surname, s.name, public.form_score(p.id),
         public.times_played_up(p.id, f.season_id, own.team_type),
         public.times_played_up(p.id, f.season_id, own.team_type) >= own.play_up_limit,
         exists (select 1 from public.fixture_borrowed_players b where b.fixture_id = f.id and b.user_id = p.id),
         exists (select 1 from public.injuries i where i.user_id = p.id and i.is_current and not i.can_play),
         own.play_up_limit,
         p.gender,
         public.playing_elsewhere(p.id, f.fixture_date, f.id)
    from public.fixtures f
    join public.squads own on own.id = f.squad_id
    join public.squads s on s.club_id = f.club_id and s.team_type = own.team_type and s.ranking > own.ranking
    join public.squad_players sp on sp.squad_id = s.id
    join public.profiles p on p.id = sp.user_id
   where f.id = p_fixture and public.can_manage_squad(f.squad_id)
   order by s.ranking, public.form_score(p.id) desc nulls last, p.first_name
$$;

create or replace function public.selection_balance(p_squad bigint)
returns table (user_id uuid, name text, said_yes int, picked int, rubbers int, played_up int, fixtures int)
language sql stable security definer set search_path = ''
as $$
  with season as (
    select se.id, s.team_type from public.squads s join public.seasons se on se.club_id = s.club_id and se.is_current
     where s.id = p_squad
  ), fx as (
    select f.id from public.fixtures f, season
     where f.squad_id = p_squad and f.season_id = season.id and f.fixture_date <= current_date
  )
  select p.id, p.first_name || ' ' || p.surname,
         (select count(*)::int from fx
           where exists (select 1 from public.availability a where a.fixture_id = fx.id and a.user_id = p.id and a.is_available)
              or exists (select 1 from public.team_selection_players t where t.fixture_id = fx.id and t.user_id = p.id)),
         (select count(*)::int from public.team_selection_players t where t.user_id = p.id and t.fixture_id in (select id from fx)),
         (select count(*)::int from public.match_players mp join public.matches m on m.id = mp.match_id
           where mp.user_id = p.id and m.fixture_id in (select id from fx)),
         coalesce((select public.times_played_up(p.id, season.id, season.team_type) from season), 0),
         (select count(*)::int from fx)
    from public.squad_players sp
    join public.profiles p on p.id = sp.user_id
   where sp.squad_id = p_squad and public.can_manage_squad(p_squad)
   order by p.first_name, p.surname
$$;

-- =====================================================================
-- 3. Picking the team: same-day clashes, mixed pairs
-- =====================================================================
drop function public.available_players(bigint);
create function public.available_players(p_fixture bigint)
returns table (user_id uuid, first_name text, surname text, form numeric, gender text, playing_elsewhere text)
language sql stable security definer set search_path = ''
as $$
  select p.id, p.first_name, p.surname, public.form_score(p.id), p.gender,
         public.playing_elsewhere(p.id, f.fixture_date, f.id)
  from public.availability a
  join public.fixtures f on f.id = a.fixture_id
  join public.profiles p on p.id = a.user_id
  left join public.injuries i on i.user_id = a.user_id and i.is_current
  where a.fixture_id = p_fixture
    and a.is_available
    and (i.id is null or i.can_play)
    and f.club_id = public.my_club_id()
  order by p.first_name, p.surname
$$;

-- Recommended team (as before: best player, then the partner they've played
-- with most among those close in form). Players already playing elsewhere that
-- day are left out, and in a mixed team every pair is a man and a woman.
create or replace function public.recommended_team(p_fixture bigint)
returns table (pair_number int, selection_order int, user_id uuid, first_name text, surname text, form numeric)
language plpgsql stable security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_mixed  boolean;
  v_ids    uuid[];
  v_forms  numeric[];
  v_gens   text[];
  v_pair   int := 0;
  v_p1     uuid;
  v_p1form numeric;
  v_p1gen  text;
  v_cands  int[];
  v_ref    numeric;
  v_best   int;
  v_bestc  int;
  v_count  int;
  i        int;
begin
  if not public.can_manage_squad(public.fixture_squad(p_fixture)) then
    raise exception 'Only the squad captain can see the recommended team';
  end if;
  select s.team_type = 'mixed' into v_mixed
    from public.fixtures f join public.squads s on s.id = f.squad_id where f.id = p_fixture;

  select array_agg(a.user_id order by a.form desc nulls last),
         array_agg(a.form    order by a.form desc nulls last),
         array_agg(a.gender  order by a.form desc nulls last)
    into v_ids, v_forms, v_gens
    from public.available_players(p_fixture) a
   where a.playing_elsewhere is null;

  if v_ids is null or array_length(v_ids, 1) < 4 or v_forms[1] is null then
    return;
  end if;
  -- A mixed team needs at least two men and two women.
  if v_mixed and (coalesce(array_length(array_positions(v_gens, 'male'), 1), 0) < 2
                  or coalesce(array_length(array_positions(v_gens, 'female'), 1), 0) < 2) then
    return;
  end if;

  while v_pair < 2 and coalesce(array_length(v_ids, 1), 0) >= 2 loop
    v_pair   := v_pair + 1;
    v_p1     := v_ids[1];
    v_p1form := v_forms[1];
    v_p1gen  := v_gens[1];

    -- Possible partners: everyone else, or the other gender in a mixed team.
    v_cands := array(select g from generate_series(2, array_length(v_ids, 1)) g
                      where not v_mixed or v_gens[g] is distinct from v_p1gen);
    exit when coalesce(array_length(v_cands, 1), 0) = 0;

    v_ref   := v_forms[v_cands[1]];
    v_best  := null;
    v_bestc := -1;
    if v_ref is not null then
      foreach i in array v_cands loop
        if v_forms[i] is not null and abs(v_ref - v_forms[i]) <= 0.05 then
          select count(*) into v_count
            from public.match_players mp
            join public.matches m on m.id = mp.match_id
           where mp.user_id = v_p1
             and mp.partner_user_id = v_ids[i]
             and m.match_date >= (current_date - interval '3 years')::date;
          if v_count > v_bestc then
            v_bestc := v_count;
            v_best  := i;
          end if;
        end if;
      end loop;
    end if;
    if v_best is null then
      v_best := v_cands[1];
    end if;

    return query
      select v_pair, 1, p.id, p.first_name, p.surname, v_p1form
        from public.profiles p where p.id = v_p1;
    return query
      select v_pair, 2, p.id, p.first_name, p.surname, v_forms[v_best]
        from public.profiles p where p.id = v_ids[v_best];

    select array_agg(t.u order by t.o), array_agg(t.f order by t.o), array_agg(t.g order by t.o)
      into v_ids, v_forms, v_gens
      from unnest(v_ids, v_forms, v_gens) with ordinality as t(u, f, g, o)
     where t.o <> 1 and t.o <> v_best;
  end loop;
end;
$$;

create or replace function public.save_fixture(
  p_fixture_id      bigint,
  p_squad_id        bigint,
  p_opponent_name   text,
  p_fixture_date    date,
  p_start_time      time,
  p_location        text,
  p_is_home         boolean,
  p_league_position int,
  p_notes           text,
  p_players         jsonb   -- [{user_id, pair_number, selection_order}] or null to leave unchanged
)
returns bigint
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_id         bigint := p_fixture_id;
  v_club       bigint;
  v_division   bigint;
  v_season     bigint;
  v_old_team   uuid[];
  v_new_team   uuid[];
  v_squad_users uuid[];
  v_is_new     boolean := p_fixture_id is null;
  v_label      text;
  v_clash      record;
  v_pair       int;
begin
  if v_is_new then
    if not public.can_manage_squad(p_squad_id) then
      raise exception 'Only the squad captain can add fixtures';
    end if;
    if p_fixture_date < current_date then
      raise exception 'The fixture date cannot be in the past';
    end if;
    select club_id, division_id into v_club, v_division from public.squads where id = p_squad_id;
    select id into v_season from public.seasons where club_id = v_club and is_current;
    if v_season is null then
      raise exception 'There is no current season. Ask a club admin to start one.';
    end if;

    insert into public.fixtures (club_id, squad_id, season_id, division_id, created_by, opponent_name,
                                 fixture_date, start_time, location, is_home, opponent_league_position, notes)
    values (v_club, p_squad_id, v_season, v_division, auth.uid(), btrim(p_opponent_name),
            p_fixture_date, p_start_time, btrim(p_location), p_is_home, p_league_position, nullif(btrim(p_notes), ''))
    returning id into v_id;
  else
    if not public.can_manage_squad(public.fixture_squad(v_id)) then
      raise exception 'Only the squad captain can edit this fixture';
    end if;
    update public.fixtures
       set opponent_name = btrim(p_opponent_name),
           fixture_date = p_fixture_date,
           start_time = p_start_time,
           location = btrim(p_location),
           is_home = p_is_home,
           opponent_league_position = p_league_position,
           notes = nullif(btrim(p_notes), '')
     where id = v_id
    returning club_id into v_club;
  end if;

  if p_players is not null then
    select array_agg(user_id order by pair_number, selection_order) into v_old_team
      from public.team_selection_players where fixture_id = v_id;

    delete from public.team_selection_players where fixture_id = v_id;

    insert into public.team_selection_players (fixture_id, user_id, pair_number, selection_order)
    select v_id, x.user_id, x.pair_number, x.selection_order
      from jsonb_to_recordset(p_players) as x(user_id uuid, pair_number int, selection_order int)
     where x.user_id is not null;

    -- Only the squad's own players, plus anyone borrowed for this fixture.
    if exists (
      select 1 from public.team_selection_players t
       where t.fixture_id = v_id
         and not exists (select 1 from public.squad_players sp
                          where sp.user_id = t.user_id and sp.squad_id = public.fixture_squad(v_id))
         and not exists (select 1 from public.fixture_borrowed_players b
                          where b.user_id = t.user_id and b.fixture_id = v_id)
    ) then
      raise exception 'Only players in this team, or players borrowed for this fixture, can be selected';
    end if;

    -- Mixed pairs are a man and a woman.
    if (select s.team_type from public.squads s where s.id = public.fixture_squad(v_id)) = 'mixed' then
      select t.pair_number into v_pair
        from public.team_selection_players t join public.profiles p on p.id = t.user_id
       where t.fixture_id = v_id
       group by t.pair_number
      having count(*) = 2 and count(distinct p.gender) < 2
       limit 1;
      if v_pair is not null then
        raise exception 'Pair %: a mixed pair must be a man and a woman', v_pair;
      end if;
    end if;

    select array_agg(user_id order by pair_number, selection_order) into v_new_team
      from public.team_selection_players where fixture_id = v_id;

    update public.fixtures
       set team_selected_at = case when v_new_team is null then null else now() end
     where id = v_id;
  end if;

  -- Nobody picked here can be playing for another team that day (also checked
  -- when only the date changes).
  select p.first_name || ' ' || p.surname as who, public.playing_elsewhere(t.user_id, p_fixture_date, v_id) as team
    into v_clash
    from public.team_selection_players t join public.profiles p on p.id = t.user_id
   where t.fixture_id = v_id and public.playing_elsewhere(t.user_id, p_fixture_date, v_id) is not null
   limit 1;
  if v_clash.who is not null then
    raise exception '% is already playing for % that day', v_clash.who, v_clash.team;
  end if;

  -- Notifications
  v_label := (case when p_is_home then 'vs ' else '@ ' end) || btrim(p_opponent_name)
             || ' on ' || to_char(p_fixture_date, 'Dy DD Mon');

  if v_is_new then
    select array_agg(user_id) into v_squad_users from public.squad_players where squad_id = p_squad_id;
    perform public.send_push(v_squad_users, 'New fixture: ' || v_label,
                             'Let your captain know if you can play.',
                             jsonb_build_object('type', 'fixture', 'fixture_id', v_id));
  else
    select array_agg(user_id) into v_squad_users
      from public.squad_players where squad_id = public.fixture_squad(v_id);
    perform public.send_push(v_squad_users, 'Fixture updated: ' || v_label,
                             'Check the latest details.',
                             jsonb_build_object('type', 'fixture', 'fixture_id', v_id));
  end if;

  if v_new_team is not null and v_new_team is distinct from v_old_team then
    perform public.send_push(v_new_team, 'You''ve been selected! ' || v_label,
                             'Tap to see your partner and match details.',
                             jsonb_build_object('type', 'fixture', 'fixture_id', v_id));
  end if;

  return v_id;
end;
$$;

-- Replacement suggestions skip players busy elsewhere; in a mixed team the
-- replacement is the same gender as the player who dropped out.
drop function public.suggest_replacement(bigint);
drop function public.suggest_replacement_raw(bigint);
create function public.suggest_replacement_raw(p_fixture bigint, p_gender text default null)
returns table (user_id uuid, name text, form numeric)
language sql stable security definer set search_path = ''
as $$
  select p.id, p.first_name || ' ' || p.surname, public.form_score_raw(p.id)
    from public.availability a
    join public.fixtures f on f.id = a.fixture_id
    join public.profiles p on p.id = a.user_id
    left join public.injuries i on i.user_id = a.user_id and i.is_current
   where a.fixture_id = p_fixture and a.is_available
     and (i.id is null or i.can_play)
     and (p_gender is null or p.gender = p_gender)
     and public.playing_elsewhere(p.id, f.fixture_date, f.id) is null
     and not exists (select 1 from public.team_selection_players t where t.fixture_id = p_fixture and t.user_id = a.user_id)
     and (exists (select 1 from public.squad_players sp where sp.user_id = a.user_id and sp.squad_id = f.squad_id)
          or exists (select 1 from public.fixture_borrowed_players b where b.user_id = a.user_id and b.fixture_id = p_fixture))
   order by public.form_score_raw(p.id) desc nulls last, p.first_name
   limit 1
$$;
revoke execute on function public.suggest_replacement_raw(bigint, text) from public, anon, authenticated;

create function public.suggest_replacement(p_fixture bigint)
returns table (user_id uuid, name text, form numeric)
language sql stable security definer set search_path = ''
as $$
  select * from public.suggest_replacement_raw(p_fixture)
   where public.can_manage_squad(public.fixture_squad(p_fixture))
$$;

create or replace function public.notify_dropout()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_fixture public.fixtures%rowtype;
  v_captain uuid;
  v_type    text;
  v_name    text;
  v_gender  text;
  v_sugg    record;
begin
  if new.is_available or (tg_op = 'UPDATE' and old.is_available = false) then
    return new;
  end if;
  select * into v_fixture from public.fixtures where id = new.fixture_id;
  if v_fixture.fixture_date < current_date
     or not exists (select 1 from public.team_selection_players where fixture_id = new.fixture_id and user_id = new.user_id) then
    return new;
  end if;
  select captain_id, team_type into v_captain, v_type from public.squads where id = v_fixture.squad_id;
  if v_captain is null or v_captain = new.user_id then
    return new;
  end if;
  select first_name, gender into v_name, v_gender from public.profiles where id = new.user_id;
  select * into v_sugg from public.suggest_replacement_raw(new.fixture_id, case when v_type = 'mixed' then v_gender end);
  perform public.send_push(array[v_captain],
    v_name || ' can''t play ' || (case when v_fixture.is_home then 'vs ' else '@ ' end) || v_fixture.opponent_name,
    case when v_sugg.user_id is not null then 'Suggested replacement: ' || v_sugg.name || '.'
         else 'Nobody else is available. You could borrow someone from a lower team.' end,
    jsonb_build_object('type', 'fixture', 'fixture_id', new.fixture_id));
  return new;
end;
$$;

-- =====================================================================
-- 4. Managing who is in which team
-- =====================================================================
drop function public.create_club(text, text, text, text, int);
create function public.create_club(
  p_club_name     text,
  p_season_name   text,
  p_squad_name    text,
  p_division_name text,
  p_team_count    int,
  p_team_type     text default 'mens'
)
returns bigint
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_code     text;
  v_club     bigint;
  v_division bigint;
  v_squad    bigint;
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  if exists (select 1 from public.club_members where user_id = auth.uid()) then
    raise exception 'You are already a member of a club';
  end if;

  loop
    v_code := public.generate_join_code();
    exit when not exists (select 1 from public.clubs where join_code = v_code);
  end loop;

  insert into public.clubs (name, join_code, created_by)
  values (btrim(p_club_name), v_code, auth.uid())
  returning id into v_club;

  insert into public.club_members (club_id, user_id, role) values (v_club, auth.uid(), 'admin');
  insert into public.seasons (club_id, name, is_current) values (v_club, btrim(p_season_name), true);

  insert into public.divisions (club_id, name, team_count)
  values (v_club, btrim(p_division_name), p_team_count)
  returning id into v_division;

  insert into public.squads (club_id, name, ranking, division_id, captain_id, team_type)
  values (v_club, btrim(p_squad_name), 1, v_division, auth.uid(), p_team_type)
  returning id into v_squad;

  insert into public.squad_players (user_id, squad_id) values (auth.uid(), v_squad);

  return v_club;
end;
$$;

-- Add players to a team. A player already in a team of the same slot moves
-- across if that team is lower of the same type (admins: any team). Players
-- whose gender doesn't suit the team are skipped.
create or replace function public.add_players_to_squad(p_squad bigint, p_users uuid[])
returns int
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_squad public.squads%rowtype;
  v_slot  text;
  v_admin boolean;
  v_user  uuid;
  v_cur   public.squads%rowtype;
  v_count int := 0;
begin
  if not public.can_manage_squad(p_squad) then
    raise exception 'Only the squad captain can add players';
  end if;
  select * into v_squad from public.squads where id = p_squad;
  v_slot  := public.team_slot(v_squad.team_type);
  v_admin := public.is_club_admin(v_squad.club_id);

  for v_user in
    select cm.user_id
      from public.club_members cm join public.profiles p on p.id = cm.user_id
     where cm.club_id = v_squad.club_id and cm.user_id = any (p_users)
       and public.gender_fits(p.gender, v_squad.team_type)
  loop
    select s.* into v_cur
      from public.squad_players sp join public.squads s on s.id = sp.squad_id
     where sp.user_id = v_user and sp.slot = v_slot;
    continue when v_cur.id = p_squad;
    continue when v_cur.id is not null and not v_admin
                  and not (v_cur.team_type = v_squad.team_type and v_cur.ranking > v_squad.ranking);
    delete from public.squad_players where user_id = v_user and slot = v_slot;
    insert into public.squad_players (user_id, squad_id) values (v_user, p_squad);
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- Move a player from a team to the next team down of the same type (or out).
drop function public.move_player_down(uuid);
create function public.move_player_down(p_user uuid, p_squad bigint)
returns text
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_squad public.squads%rowtype;
  v_lower bigint;
  v_name  text;
begin
  select * into v_squad from public.squads where id = p_squad;
  if not exists (select 1 from public.squad_players where user_id = p_user and squad_id = p_squad) then
    raise exception 'That player is not in this team';
  end if;
  if not public.can_manage_squad(p_squad) then
    raise exception 'Only the squad captain can move players';
  end if;
  if p_user = auth.uid() then
    raise exception 'You cannot move yourself';
  end if;

  select id, name into v_lower, v_name from public.squads
   where club_id = v_squad.club_id and team_type = v_squad.team_type and ranking > v_squad.ranking
   order by ranking limit 1;

  delete from public.squad_players where user_id = p_user and squad_id = p_squad;
  if v_lower is null then
    return null;
  end if;
  insert into public.squad_players (user_id, squad_id) values (p_user, v_lower);
  return v_name;
end;
$$;

-- Admin: put a member in a team (replacing their team of the same slot), or
-- take them out of a slot ('level' or 'mixed') with p_squad null.
drop function public.admin_set_player_squad(uuid, bigint);
create function public.admin_set_player_squad(p_user uuid, p_squad bigint, p_slot text default null)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_club bigint := public.my_club_id();
  v_slot text;
begin
  if not public.is_club_admin(v_club) then
    raise exception 'Only club admins can do this';
  end if;
  if not exists (select 1 from public.club_members where user_id = p_user and club_id = v_club) then
    raise exception 'That player is not in your club';
  end if;
  if p_squad is null then
    delete from public.squad_players where user_id = p_user and (p_slot is null or slot = p_slot);
    return;
  end if;
  select public.team_slot(team_type) into v_slot from public.squads where id = p_squad and club_id = v_club;
  if v_slot is null then
    raise exception 'Unknown squad';
  end if;
  if exists (select 1 from public.squad_players where user_id = p_user and squad_id = p_squad) then
    return;
  end if;
  delete from public.squad_players where user_id = p_user and slot = v_slot;
  insert into public.squad_players (user_id, squad_id) values (p_user, p_squad);
end;
$$;

-- Accepting an invite adds the team only if it suits the player.
create or replace function public.accept_invite(p_invite bigint)
returns bigint
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_invite public.club_invites%rowtype;
begin
  select * into v_invite from public.club_invites where id = p_invite and accepted_at is null;
  if v_invite.id is null
     or lower(v_invite.email) <> (select lower(email) from auth.users where id = auth.uid()) then
    raise exception 'That invite isn''t for this account';
  end if;
  if exists (select 1 from public.club_members where user_id = auth.uid()) then
    raise exception 'You are already a member of a club';
  end if;

  insert into public.club_members (club_id, user_id, role) values (v_invite.club_id, auth.uid(), 'member');
  if v_invite.squad_id is not null
     and public.gender_fits((select gender from public.profiles where id = auth.uid()),
                            (select team_type from public.squads where id = v_invite.squad_id)) then
    insert into public.squad_players (user_id, squad_id) values (auth.uid(), v_invite.squad_id)
    on conflict do nothing;
  end if;
  update public.club_invites set accepted_at = now(), accepted_by = auth.uid() where id = p_invite;
  return v_invite.club_id;
end;
$$;

-- =====================================================================
-- 5. Views of players and fixtures
-- =====================================================================
drop function public.club_players();
create function public.club_players()
returns table (
  user_id                     uuid,
  first_name                  text,
  surname                     text,
  role                        text,
  gender                      text,
  squad_ids                   bigint[],
  squad_name                  text,
  level_squad_id              bigint,
  level_ranking               int,
  mixed_squad_id              bigint,
  mixed_ranking               int,
  division_name               text,
  is_captain                  boolean,
  games_played                int,
  wins                        int,
  win_percentage              numeric,
  last_match_date             date,
  injury_description          text,
  injury_can_play             boolean,
  fixtures_played_this_season int,
  form                        numeric
)
language sql stable security definer set search_path = ''
as $$
  select
    p.id, p.first_name, p.surname, cm.role, p.gender,
    coalesce(array(select sp.squad_id from public.squad_players sp where sp.user_id = p.id order by sp.slot), '{}'),
    nullif(concat_ws(' · ', lv.name, mx.name), ''),
    lv.id, lv.ranking, mx.id, mx.ranking,
    coalesce(dl.name, dm.name),
    exists (select 1 from public.squads cs where cs.captain_id = p.id),
    coalesce(st.games_played, 0)::int,
    coalesce(st.wins, 0)::int,
    case when coalesce(st.games_played, 0) = 0 then 0
         else round(st.wins::numeric * 100 / st.games_played, 1) end,
    st.last_match_date,
    i.description,
    i.can_play,
    coalesce(st.fixtures_this_season, 0)::int,
    public.form_score(p.id)
  from public.club_members cm
  join public.profiles p on p.id = cm.user_id
  left join public.squad_players spl on spl.user_id = p.id and spl.slot = 'level'
  left join public.squads lv on lv.id = spl.squad_id
  left join public.divisions dl on dl.id = lv.division_id
  left join public.squad_players spm on spm.user_id = p.id and spm.slot = 'mixed'
  left join public.squads mx on mx.id = spm.squad_id
  left join public.divisions dm on dm.id = mx.division_id
  left join public.injuries i on i.user_id = p.id and i.is_current
  left join lateral (
    select count(*) as games_played,
           count(*) filter (where m.did_win) as wins,
           max(m.match_date) as last_match_date,
           count(distinct m.fixture_id) filter (where se.is_current) as fixtures_this_season
      from public.match_players mp
      join public.matches m on m.id = mp.match_id
      join public.fixtures f on f.id = m.fixture_id
      left join public.seasons se on se.id = f.season_id
     where mp.user_id = p.id
  ) st on true
  where cm.club_id = public.my_club_id()
  order by coalesce(lv.ranking, mx.ranking) nulls last, p.first_name, p.surname
$$;

drop function public.my_fixtures();
create function public.my_fixtures()
returns table (
  id               bigint,
  opponent_name    text,
  fixture_date     date,
  start_time       time,
  location         text,
  is_home          boolean,
  notes            text,
  division_name    text,
  squad_name       text,
  is_available     boolean,
  reason           text,
  is_selected      boolean,
  pair_number      int,
  partner_name     text,
  team_selected    boolean,
  is_borrowed      boolean,
  squad_id         bigint,
  team_type        text
)
language sql stable security definer set search_path = ''
as $$
  select
    f.id, f.opponent_name, f.fixture_date, f.start_time, f.location, f.is_home, f.notes,
    d.name, s.name,
    a.is_available, a.reason,
    tsp.user_id is not null, tsp.pair_number,
    (select pp.first_name || ' ' || pp.surname
       from public.team_selection_players t2
       join public.profiles pp on pp.id = t2.user_id
      where t2.fixture_id = f.id and t2.pair_number = tsp.pair_number and t2.user_id <> auth.uid()),
    f.team_selected_at is not null,
    b.user_id is not null,
    s.id, s.team_type
  from public.fixtures f
  join public.squads s on s.id = f.squad_id
  left join public.divisions d on d.id = f.division_id
  left join public.fixture_borrowed_players b on b.fixture_id = f.id and b.user_id = auth.uid()
  left join public.availability a on a.fixture_id = f.id and a.user_id = auth.uid()
  left join public.team_selection_players tsp on tsp.fixture_id = f.id and tsp.user_id = auth.uid()
  where f.fixture_date >= current_date
    and (b.user_id is not null
         or exists (select 1 from public.squad_players sp where sp.user_id = auth.uid() and sp.squad_id = f.squad_id))
  order by f.fixture_date, f.start_time
$$;

drop function public.my_results();
create function public.my_results()
returns table (
  match_id          bigint,
  fixture_id        bigint,
  opponent_name     text,
  fixture_date      date,
  is_home           boolean,
  rubber_number     int,
  pair_number       int,
  opponent_pair     int,
  did_win           boolean,
  sets_won          int,
  sets_lost         int,
  games_won         int,
  games_lost        int,
  set_1_won         int,
  set_1_lost        int,
  set_2_won         int,
  set_2_lost        int,
  champ_tie         text,
  partner_id        uuid,
  partner_name      text,
  feedback_given    boolean,
  team_sets_won     int,
  team_sets_lost    int,
  squad_name        text,
  team_type         text
)
language sql stable security definer set search_path = ''
as $$
  select
    m.id, f.id, f.opponent_name, f.fixture_date, f.is_home,
    m.rubber_number, m.pair_number, m.opponent_pair_number,
    m.did_win, m.sets_won, m.sets_lost, m.games_won, m.games_lost,
    m.set_1_won, m.set_1_lost, m.set_2_won, m.set_2_lost, m.champ_tie::text,
    mp.partner_user_id, pp.first_name || ' ' || pp.surname,
    exists (
      select 1
        from public.partner_feedback pf
        join public.matches x on x.id = pf.match_id
       where x.fixture_id = f.id
         and pf.reviewer_id = auth.uid()
         and pf.reviewed_id = mp.partner_user_id),
    (select sum(x.sets_won)::int from public.matches x where x.fixture_id = f.id),
    (select sum(x.sets_lost)::int from public.matches x where x.fixture_id = f.id),
    s.name, s.team_type
  from public.match_players mp
  join public.matches m on m.id = mp.match_id
  join public.fixtures f on f.id = m.fixture_id
  join public.squads s on s.id = f.squad_id
  join public.profiles pp on pp.id = mp.partner_user_id
  where mp.user_id = auth.uid()
    and m.match_date >= (current_date - interval '6 months')::date
  order by f.fixture_date desc, m.rubber_number
$$;

-- Partner stats, optionally for one team type (null = everything).
drop function public.partner_stats(uuid);
create function public.partner_stats(p_user uuid, p_type text default null)
returns table (
  partner_id     uuid,
  first_name     text,
  surname        text,
  rubbers        int,
  wins           int,
  win_percentage numeric,
  games_won      int,
  games_lost     int,
  last_played    date
)
language sql stable security definer set search_path = ''
as $$
  select
    mp.partner_user_id, p.first_name, p.surname,
    count(*)::int,
    count(*) filter (where m.did_win)::int,
    round(count(*) filter (where m.did_win)::numeric * 100 / count(*), 1),
    sum(m.games_won)::int,
    sum(m.games_lost)::int,
    max(m.match_date)
  from public.match_players mp
  join public.matches m  on m.id = mp.match_id
  join public.fixtures f on f.id = m.fixture_id
  join public.squads s   on s.id = f.squad_id
  join public.profiles p on p.id = mp.partner_user_id
  where mp.user_id = p_user
    and (p_type is null or s.team_type = p_type)
    and (p_user = auth.uid() or public.same_club(p_user))
  group by mp.partner_user_id, p.first_name, p.surname
  order by 6 desc, 4 desc, 9 desc
$$;

-- Internal helpers stay private (new functions are granted to signed-in users by default).
revoke execute on function public.team_slot(text) from public, anon, authenticated;
revoke execute on function public.gender_fits(text, text) from public, anon, authenticated;
revoke execute on function public.times_played_up(uuid, bigint, text) from public, anon, authenticated;
