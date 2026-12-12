-- admin → Users: every account that has signed up to the app, with the clubs
-- each one is in and their role there.
--
-- Accounts live in auth.users, which the panel can't read from the browser
-- (only the clubs' rosters in club_members were readable), so the panel had no
-- list of them. admin_users() returns them to any platform admin: name, e-mail,
-- phone, how they sign in, when they signed up and last signed in, how many
-- devices they are signed in on, and their clubs. Read only.

create or replace function public.admin_users()
returns table (
  user_id uuid, email text, phone text, name text, providers text[],
  created_at timestamptz, last_sign_in_at timestamptz, devices bigint,
  is_admin boolean, clubs jsonb
) language sql stable security definer set search_path = public as $$
  select u.id,
    coalesce(u.email::text, ''),
    coalesce(nullif(p.phone, ''), u.phone::text, ''),
    coalesce(nullif(p.name, ''), nullif(u.raw_user_meta_data->>'name', ''), nullif(u.raw_user_meta_data->>'full_name', ''),
             (select cm.name from club_members cm where cm.profile_id = u.id order by cm.created_at limit 1),
             split_part(coalesce(u.email::text, ''), '@', 1)),
    coalesce((select array_agg(x) from jsonb_array_elements_text(
               case when jsonb_typeof(u.raw_app_meta_data->'providers') = 'array' then u.raw_app_meta_data->'providers'
                    when u.raw_app_meta_data ? 'provider' then jsonb_build_array(u.raw_app_meta_data->>'provider')
                    else '[]'::jsonb end) x), '{}'),
    u.created_at,
    u.last_sign_in_at,
    (select count(*) from auth.sessions s where s.user_id = u.id and (s.not_after is null or s.not_after > now())),
    exists (select 1 from platform_admins a where a.user_id = u.id),
    coalesce((
      select jsonb_agg(jsonb_build_object(
          'memberId', cm.id, 'clubId', c.id, 'clubName', c.name, 'city', c.city, 'role', cm.role,
          'status', cm.status, 'clubStatus', c.status, 'joinedOn', cm.joined_on, 'createdIt', c.created_by = u.id)
        order by (cm.role = 'owner') desc, c.name)
      from club_members cm join clubs c on c.id = cm.club_id
      where cm.profile_id = u.id), '[]'::jsonb)
  from auth.users u
  left join profiles p on p.id = u.id
  where is_platform_admin()
  order by u.created_at desc;
$$;
revoke all on function public.admin_users() from public, anon;
grant execute on function public.admin_users() to authenticated;

notify pgrst, 'reload schema';
