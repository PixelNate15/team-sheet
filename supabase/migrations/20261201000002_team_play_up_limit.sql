-- League rules per team: the play-up limit (league rule 23b, "a maximum of
-- two occasions") becomes a setting on each team that its captain or a club
-- admin can change. When a team borrows a player, the borrowing team's limit
-- applies to the number of times that player has played up this season.

alter table public.squads
  add column play_up_limit int not null default 2 check (play_up_limit between 0 and 10);

-- "once", "twice", "3 times".
create or replace function public.times_text(p_n int)
returns text
language sql immutable set search_path = ''
as $$
  select case p_n when 1 then 'once' when 2 then 'twice' else p_n || ' times' end
$$;
revoke execute on function public.times_text(int) from public, anon, authenticated;

-- The captain (or an admin) changes their team's play-up limit.
create or replace function public.set_play_up_limit(p_squad bigint, p_limit int)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not public.can_manage_squad(p_squad) then
    raise exception 'Only the team''s captain or a club admin can change its rules';
  end if;
  if p_limit is null or p_limit not between 0 and 10 then
    raise exception 'The play-up limit must be between 0 and 10';
  end if;
  update public.squads set play_up_limit = p_limit where id = p_squad;
end;
$$;

-- borrow_player: as before, but the limit comes from the borrowing team.
create or replace function public.borrow_player(p_fixture bigint, p_user uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_fixture   public.fixtures%rowtype;
  v_ranking   int;
  v_limit     int;
  v_from      bigint;
  v_from_rank int;
  v_name      text;
  v_have      int;
  v_times     int;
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

  select ranking, play_up_limit into v_ranking, v_limit from public.squads where id = v_fixture.squad_id;
  select sp.squad_id, s.ranking into v_from, v_from_rank
    from public.squad_players sp join public.squads s on s.id = sp.squad_id
   where sp.user_id = p_user and s.club_id = v_fixture.club_id;
  if v_from is null or v_from_rank <= v_ranking then
    raise exception 'You can only borrow players from a lower team';
  end if;

  v_have := public.squad_available_count(p_fixture)
            + (select count(*) from public.fixture_borrowed_players where fixture_id = p_fixture);
  if v_have >= 4 then
    raise exception 'You already have 4 available players for this fixture';
  end if;

  select first_name || ' ' || surname into v_name from public.profiles where id = p_user;
  v_times := public.times_played_up(p_user, v_fixture.season_id);
  if v_limit = 0 then
    raise exception 'Your team''s rules don''t allow borrowing players (play-up limit 0)';
  end if;
  if v_times >= v_limit then
    raise exception '% has already played up % this season', v_name, public.times_text(v_times);
  end if;

  insert into public.fixture_borrowed_players (fixture_id, user_id, from_squad_id, borrowed_by)
  values (p_fixture, p_user, v_from, auth.uid());
  -- The captain borrows someone who's agreed to play, so mark them available (they can change it).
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

-- borrowable_players: now also returns the borrowing team's limit.
drop function public.borrowable_players(bigint);
create function public.borrowable_players(p_fixture bigint)
returns table (user_id uuid, first_name text, surname text, squad_name text, form numeric,
               times_played_up int, limit_reached boolean, borrowed boolean, injured boolean,
               play_up_limit int)
language sql stable security definer set search_path = ''
as $$
  select p.id, p.first_name, p.surname, s.name, public.form_score(p.id),
         public.times_played_up(p.id, f.season_id),
         public.times_played_up(p.id, f.season_id) >= own.play_up_limit,
         exists (select 1 from public.fixture_borrowed_players b where b.fixture_id = f.id and b.user_id = p.id),
         exists (select 1 from public.injuries i where i.user_id = p.id and i.is_current and not i.can_play),
         own.play_up_limit
    from public.fixtures f
    join public.squads own on own.id = f.squad_id
    join public.squads s on s.club_id = f.club_id and s.ranking > own.ranking
    join public.squad_players sp on sp.squad_id = s.id
    join public.profiles p on p.id = sp.user_id
   where f.id = p_fixture and public.can_manage_squad(f.squad_id)
   order by s.ranking, public.form_score(p.id) desc nulls last, p.first_name
$$;
