-- Update 1: strengeres Matching.
-- Stadt zählt nicht mehr (Spotify zeigt Städte je nach Sprache anders an, z. B. Köln/Cologne).
-- Treffer (mit Instagram-Name) erst ab 95 %, d. h. Land, Alter, Sternzeichen,
-- Hörzeit und "Spotify seit" müssen alle exakt stimmen.
-- Im Supabase SQL Editor ausführen. schema.sql enthält diese Version bereits.

create or replace function public.twin_score(
  t_city text, t_country text, t_age int, t_sign text, t_time text, t_since text,
  o_city text, o_country text, o_age int, o_sign text, o_time text, o_since text
) returns int language sql immutable as $$
  select case when t_country is null or t_country <> o_country then 0 else
      20
    + case when t_age is not null and t_age = o_age then 20 else 0 end
    + case when t_sign is not null and t_sign = o_sign then 20 else 0 end
    + case when t_time is not null and t_time = o_time then 15 else 0 end
    + case when t_since is not null and t_since = o_since then 25 else 0 end
  end
$$;

create or replace function public.find_twins()
returns table (
  instagram text, city text, country text, age smallint, sign text,
  listen_time text, since text, fwd int, rev int,
  common_artists text[], shared_song text, twin_song text
)
language sql stable security definer set search_path = public as $$
  with me as (select * from profiles where id = auth.uid())
  select o.instagram, o.my_city, o.my_country, o.my_age, o.my_sign,
         o.my_time, o.my_since, s.fwd, s.rev, a.common,
         o.shared_song, o.twin_song
  from me
  cross join profiles o
  cross join lateral (
    select
      twin_score(me.twin_city, me.twin_country, me.twin_age, me.twin_sign, me.twin_time, me.twin_since,
                 o.my_city,    o.my_country,    o.my_age,    o.my_sign,    o.my_time,    o.my_since) as fwd,
      twin_score(o.twin_city,  o.twin_country,  o.twin_age,  o.twin_sign,  o.twin_time,  o.twin_since,
                 me.my_city,   me.my_country,   me.my_age,   me.my_sign,   me.my_time,   me.my_since) as rev
  ) s
  cross join lateral (
    select coalesce(array_agg(x order by x), '{}') as common from (
      select lower(trim(u)) as x from unnest(me.shared_artists) u where trim(u) <> ''
      intersect
      select lower(trim(v)) from unnest(o.shared_artists) v
    ) q
  ) a
  where o.id <> me.id and (s.fwd >= 95 or s.rev >= 95)
  order by s.fwd + s.rev desc
  limit 50
$$;

revoke all on function public.find_twins() from public, anon;
grant execute on function public.find_twins() to authenticated;
