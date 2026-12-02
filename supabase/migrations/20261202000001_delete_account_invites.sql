-- Deleting an account also deletes the club invites sent to that player.
--
-- An invite holds the invited player's name and email. Until now it stayed
-- after the player deleted their account (accepted_by was just set to null),
-- so the store pages had to say "your name and email stay until a captain
-- removes the invite". Now every invite to the player's email address (in
-- any club, accepted or not, ignoring case) and every invite they accepted is
-- deleted with the account.

create or replace function public.delete_my_account()
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_email text;
begin
  if v_uid is null then
    raise exception 'Not signed in';
  end if;

  select lower(btrim(email)) into v_email from auth.users where id = v_uid;

  delete from public.club_invites
   where accepted_by = v_uid
      or (v_email is not null and lower(btrim(email)) = v_email);

  delete from auth.users where id = v_uid;
end;
$$;

-- Same privileges as before: signed-in users only.
revoke execute on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
