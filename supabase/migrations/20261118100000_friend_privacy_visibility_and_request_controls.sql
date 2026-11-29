-- VocaLatinum: serverseitige Profil-Sichtbarkeit und Anfrage-Erlaubnis
-- Diese Regeln ergänzen die lokalen UI-Einstellungen; Online-Wirkung erst nach Deployment.
begin;

alter table public.profiles
  add column if not exists profile_visibility text not null default 'private'
    check (profile_visibility in ('private','friends','public')),
  add column if not exists allow_friend_requests boolean not null default true;

create or replace function public.update_my_friend_privacy(
  p_visibility text,
  p_allow_friend_requests boolean
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = 'P0001';
  end if;
  if p_visibility not in ('private','friends','public') or p_visibility is null
     or p_allow_friend_requests is null then
    raise exception 'Invalid privacy settings' using errcode = 'P0001';
  end if;
  update public.profiles
  set profile_visibility = p_visibility,
      allow_friend_requests = p_allow_friend_requests
  where user_id = auth.uid();
  if not found then
    raise exception 'Profile not found' using errcode = 'P0001';
  end if;
  return true;
end;
$$;

create or replace function public.search_profiles(p_query text)
returns table (display_name text, friend_code text)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_query text := upper(trim(coalesce(p_query, '')));
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p_query, ''))) < 3 then
    raise exception 'Search query must contain at least 3 characters' using errcode = 'P0001';
  end if;
  if not private.consume_profile_search_limit() then
    raise exception 'Search rate limit exceeded; try again later' using errcode = 'P0001';
  end if;
  return query
    select p.display_name, p.friend_code
    from public.profiles p
    where p.user_id <> auth.uid()
      and (
        upper(p.friend_code) = v_query
        or (
          p.profile_visibility = 'public'
          and left(lower(p.display_name), char_length(trim(p_query))) =
              lower(trim(p_query))
        )
      )
    order by case when upper(p.friend_code) = v_query then 0 else 1 end,
      lower(p.display_name), p.friend_code
    limit 20;
end;
$$;

create or replace function public.send_friend_request(p_recipient_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sender_id uuid := auth.uid();
  v_request_id uuid;
begin
  if v_sender_id is null then
    raise exception 'Authentication required' using errcode = 'P0001';
  end if;
  if p_recipient_id is null or p_recipient_id = v_sender_id then
    raise exception 'Invalid recipient' using errcode = 'P0001';
  end if;
  if not exists (select 1 from auth.users u where u.id = p_recipient_id) then
    raise exception 'Recipient not found' using errcode = 'P0001';
  end if;
  if not exists (
    select 1 from public.profiles p
    where p.user_id = p_recipient_id and p.allow_friend_requests
  ) then
    raise exception 'Friend requests are disabled for this profile' using errcode = 'P0001';
  end if;
  if exists (
    select 1 from public.friendships f
    where f.user_a = least(v_sender_id, p_recipient_id)
      and f.user_b = greatest(v_sender_id, p_recipient_id)
  ) then
    raise exception 'Already friends' using errcode = 'P0001';
  end if;
  if exists (
    select 1 from public.friend_requests fr
    where fr.status = 'pending'
      and least(fr.sender_id, fr.recipient_id) = least(v_sender_id, p_recipient_id)
      and greatest(fr.sender_id, fr.recipient_id) = greatest(v_sender_id, p_recipient_id)
  ) then
    raise exception 'A pending request already exists between these accounts' using errcode = 'P0001';
  end if;
  if not private.consume_friend_request_limit() then
    raise exception 'Friend request rate limit exceeded; try again later' using errcode = 'P0001';
  end if;
  insert into public.friend_requests (sender_id, recipient_id)
  values (v_sender_id, p_recipient_id)
  returning id into v_request_id;
  return v_request_id;
end;
$$;

revoke all on function public.update_my_friend_privacy(text, boolean) from public, anon, authenticated;
grant execute on function public.update_my_friend_privacy(text, boolean) to authenticated;
revoke all on function public.search_profiles(text) from public, anon, authenticated;
grant execute on function public.search_profiles(text) to authenticated;
revoke all on function public.send_friend_request(uuid) from public, anon, authenticated;
grant execute on function public.send_friend_request(uuid) to authenticated;

commit;
