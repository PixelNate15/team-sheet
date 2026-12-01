-- Chat retention: a nightly job clears old chat messages.
--   * Fixture chats are deleted 5 days after the fixture (the whole thread,
--     notices and polls included).
--   * Club chat messages are deleted once they are 30 days old (notices and
--     polls included).
-- Poll votes go with their messages (on delete cascade).

create or replace function public.purge_old_chat_messages(p_now timestamptz default now())
returns int
language plpgsql volatile security definer set search_path = ''
as $$
declare
  -- Fixture dates are UK dates, so count the 5 days in UK time.
  v_today   date := (p_now at time zone 'Europe/London')::date;
  v_fixture int;
  v_club    int;
begin
  delete from public.chat_messages m
   using public.fixtures f
   where f.id = m.fixture_id
     and f.fixture_date <= v_today - 5;
  get diagnostics v_fixture = row_count;

  delete from public.chat_messages
   where fixture_id is null
     and created_at <= p_now - interval '30 days';
  get diagnostics v_club = row_count;

  return v_fixture + v_club;
end;
$$;
revoke execute on function public.purge_old_chat_messages(timestamptz) from public, anon, authenticated;

-- Every night at 03:00 UTC. Scheduling under an existing name replaces that job.
select cron.schedule('chat-retention', '0 3 * * *', $$select public.purge_old_chat_messages()$$);
