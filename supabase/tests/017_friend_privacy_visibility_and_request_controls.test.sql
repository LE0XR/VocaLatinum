begin;
select plan(8);

insert into auth.users (
  id, email, aud, role, email_confirmed_at, raw_app_meta_data, raw_user_meta_data
) values
 ('b1000000-0000-4000-8000-000000000001','privacy-public@example.invalid','authenticated','authenticated',now(),'{"provider":"email","providers":["email"]}','{}'),
 ('b2000000-0000-4000-8000-000000000002','privacy-private@example.invalid','authenticated','authenticated',now(),'{"provider":"email","providers":["email"]}','{}'),
 ('b3000000-0000-4000-8000-000000000003','privacy-target@example.invalid','authenticated','authenticated',now(),'{"provider":"email","providers":["email"]}','{}');

update public.profiles set display_name='Public Lernkonto', profile_visibility='public'
where user_id='b1000000-0000-4000-8000-000000000001';
update public.profiles set display_name='Privates Lernkonto', profile_visibility='private', allow_friend_requests=false
where user_id='b2000000-0000-4000-8000-000000000002';

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"b3000000-0000-4000-8000-000000000003","role":"authenticated"}',true);

select is((select count(*)::integer from public.search_profiles('Public')),1,
 'Public profile is discoverable by display-name prefix');
select is((select count(*)::integer from public.search_profiles('Privat')),0,
 'Private profile is not discoverable by display-name search');
select set_config('test.private_code',(select friend_code from public.profiles where user_id='b2000000-0000-4000-8000-000000000002'),true);
select is((select count(*)::integer from public.search_profiles(current_setting('test.private_code'))),1,
 'Private profile can still be found by its deliberately shared exact friend code');

select throws_ok(
 $q$select public.send_friend_request('b2000000-0000-4000-8000-000000000002'::uuid)$q$,
 'P0001','Friend requests are disabled for this profile',
 'Disabled friend requests are enforced by the server');

reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"b3000000-0000-4000-8000-000000000003","role":"authenticated"}',true);
select ok(public.update_my_friend_privacy('friends',true),'Authenticated user can set privacy choices');
select is((select profile_visibility from public.profiles where user_id='b3000000-0000-4000-8000-000000000003'),'friends',
 'Privacy setting is stored server-side');
select throws_ok(
 $q$select public.update_my_friend_privacy('invalid',true)$q$,
 'P0001','Invalid privacy settings','Invalid privacy enum is rejected');
reset role;

select ok(not has_function_privilege('anon','public.update_my_friend_privacy(text,boolean)','execute'),
 'Anonymous users cannot change privacy settings');
select * from finish();
rollback;
