-- "Playing for": men's team, ladies' team or either.
--
-- profiles.gender gains a third value, 'either', for players who can play for
-- a men's or a ladies' team. Stored values stay 'male' / 'female' so nothing
-- else has to move; the app now labels them "Men's team" / "Ladies' team".
--
-- Rules (decided by Nathan, 2 Dec 2026):
--   * An Either player can be put in any one men's or ladies' team, plus a
--     mixed team, like everyone else.
--   * In mixed, an Either player can partner anyone. Only two men's players
--     or two ladies' players together is refused.

-- 1. The new value ------------------------------------------------------------
alter table public.profiles drop constraint profiles_gender_check;
alter table public.profiles add constraint profiles_gender_check
  check (gender in ('male', 'female', 'either'));

-- 2. Which teams a player suits -----------------------------------------------
create or replace function public.gender_fits(p_gender text, p_type text)
returns boolean
language sql immutable set search_path = ''
as $$
  select p_gender is not null
     and (p_type = 'mixed' or p_gender = 'either'
          or (p_type = 'mens' and p_gender = 'male') or (p_type = 'ladies' and p_gender = 'female'))
$$;

-- Can these two players be a mixed pair? Refused only for two men's players or
-- two ladies' players. (Unknown genders aren't refused here; team membership
-- already requires one.)
create or replace function public.mixed_pair_ok(p_a text, p_b text)
returns boolean
language sql immutable set search_path = ''
as $$
  select not (p_a in ('male', 'female') and p_a = p_b)
$$;
revoke execute on function public.mixed_pair_ok(text, text) from public, anon, authenticated;

-- 3. Sign-up can send 'either' ---------------------------------------------------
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
    case when new.raw_user_meta_data ->> 'gender' in ('male', 'female', 'either') then new.raw_user_meta_data ->> 'gender' end
  );
  return new;
end;
$$;

-- 4. Mixed results ---------------------------------------------------------------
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
     and not public.mixed_pair_ok((select gender from public.profiles where id = new.user_id),
                                  (select gender from public.profiles where id = new.partner_user_id)) then
    raise exception 'Rubber %: a mixed pair can''t be two men''s players or two ladies'' players', v_rubber;
  end if;
  return new;
end;
$$;

-- 5. Recommended team and saving a team ------------------------------------------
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
  -- A mixed team needs two pairs that aren't two men's or two ladies' players:
  -- at least two players who can partner a man (ladies' or either) and two
  -- who can partner a woman (men's or either).
  if v_mixed and (coalesce(array_length(array_positions(v_gens, 'female'), 1), 0)
                  + coalesce(array_length(array_positions(v_gens, 'either'), 1), 0) < 2
               or coalesce(array_length(array_positions(v_gens, 'male'), 1), 0)
                  + coalesce(array_length(array_positions(v_gens, 'either'), 1), 0) < 2) then
    return;
  end if;

  while v_pair < 2 and coalesce(array_length(v_ids, 1), 0) >= 2 loop
    v_pair   := v_pair + 1;
    v_p1     := v_ids[1];
    v_p1form := v_forms[1];
    v_p1gen  := v_gens[1];

    -- Possible partners: everyone else; in a mixed team, anyone who makes a
    -- valid pair and (for the first pair) still leaves a valid second pair.
    v_cands := array(select g from generate_series(2, array_length(v_ids, 1)) g
                      where not v_mixed
                         or (public.mixed_pair_ok(v_p1gen, v_gens[g])
                             and (v_pair = 2 or (
                               select count(*) >= 2
                                      and (bool_or(t.gg = 'either') or (bool_or(t.gg = 'male') and bool_or(t.gg = 'female')))
                                 from unnest(v_gens) with ordinality as t(gg, o)
                                where t.o <> 1 and t.o <> g))));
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

    -- Mixed pairs can't be two men's players or two ladies' players.
    if (select s.team_type from public.squads s where s.id = public.fixture_squad(v_id)) = 'mixed' then
      select t.pair_number into v_pair
        from public.team_selection_players t join public.profiles p on p.id = t.user_id
       where t.fixture_id = v_id
       group by t.pair_number
      having count(*) = 2 and not public.mixed_pair_ok(min(p.gender), max(p.gender))
       limit 1;
      if v_pair is not null then
        raise exception 'Pair %: a mixed pair can''t be two men''s players or two ladies'' players', v_pair;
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

-- 6. Drop-out suggestions -----------------------------------------------------------
-- In a mixed team the replacement must make a valid pair with the partner left
-- behind (before: the same gender as the player who dropped out, which no
-- longer works with Either players).
drop function public.suggest_replacement(bigint);
drop function public.suggest_replacement_raw(bigint, text);
create function public.suggest_replacement_raw(p_fixture bigint, p_mixed boolean default false, p_partner_gender text default null)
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
     and (not p_mixed or public.mixed_pair_ok(p_partner_gender, p.gender))
     and public.playing_elsewhere(p.id, f.fixture_date, f.id) is null
     and not exists (select 1 from public.team_selection_players t where t.fixture_id = p_fixture and t.user_id = a.user_id)
     and (exists (select 1 from public.squad_players sp where sp.user_id = a.user_id and sp.squad_id = f.squad_id)
          or exists (select 1 from public.fixture_borrowed_players b where b.user_id = a.user_id and b.fixture_id = p_fixture))
   order by public.form_score_raw(p.id) desc nulls last, p.first_name
   limit 1
$$;
revoke execute on function public.suggest_replacement_raw(bigint, boolean, text) from public, anon, authenticated;

create function public.suggest_replacement(p_fixture bigint)
returns table (user_id uuid, name text, form numeric)
language sql stable security definer set search_path = ''
as $$
  select * from public.suggest_replacement_raw(p_fixture)
   where public.can_manage_squad(public.fixture_squad(p_fixture))
$$;
revoke execute on function public.suggest_replacement(bigint) from public, anon;
grant execute on function public.suggest_replacement(bigint) to authenticated;

create or replace function public.notify_dropout()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_fixture public.fixtures%rowtype;
  v_captain uuid;
  v_type    text;
  v_name    text;
  v_partner text;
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
  select first_name into v_name from public.profiles where id = new.user_id;
  -- In a mixed team the replacement has to make a valid pair with the partner left behind.
  if v_type = 'mixed' then
    select p.gender into v_partner
      from public.team_selection_players me
      join public.team_selection_players t on t.fixture_id = me.fixture_id and t.pair_number = me.pair_number and t.user_id <> me.user_id
      join public.profiles p on p.id = t.user_id
     where me.fixture_id = new.fixture_id and me.user_id = new.user_id
     limit 1;
  end if;
  select * into v_sugg from public.suggest_replacement_raw(new.fixture_id, v_type = 'mixed', v_partner);
  perform public.send_push(array[v_captain],
    v_name || ' can''t play ' || (case when v_fixture.is_home then 'vs ' else '@ ' end) || v_fixture.opponent_name,
    case when v_sugg.user_id is not null then 'Suggested replacement: ' || v_sugg.name || '.'
         else 'Nobody else is available. You could borrow someone from a lower team.' end,
    jsonb_build_object('type', 'fixture', 'fixture_id', new.fixture_id));
  return new;
end;
$$;
