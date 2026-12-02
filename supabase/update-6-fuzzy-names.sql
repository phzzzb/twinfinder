-- Update 6: fast gleiche Namen zählen als Treffer (Tippfehler aus der Screenshot-Erkennung).
create extension if not exists fuzzystrmatch with schema extensions;

-- a, b schon normalisiert. Gleich, oder 1 Tippfehler ab 5 Zeichen, 2 ab 10 Zeichen.
create or replace function public.fuzzy_eq(a text, b text) returns boolean
language sql immutable set search_path = public, extensions as $$
  select coalesce(a <> '' and b <> '' and (a = b or (
    least(length(a), length(b)) >= 5
    and extensions.levenshtein(left(a, 255), left(b, 255)) <= case when least(length(a), length(b)) >= 10 then 2 else 1 end)), false)
$$;

-- Stadt ebenfalls tolerant vergleichen.
create or replace function public.detail_hits(
  t_city text, t_time text, t_since text, o_city text, o_time text, o_since text
) returns text[] language sql stable set search_path = public, extensions as $$
  select array_remove(array[
    case when fuzzy_eq(public.norm_txt(t_city), public.norm_txt(o_city)) then 'city' end,
    case when t_time is not null and t_time = o_time then 'time' end,
    case when t_since is not null and t_since = o_since then 'since' end
  ], null)
$$;

drop function if exists public.find_twins();
create function public.find_twins()
returns table (
  instagram text, city text, country text, age smallint, sign text,
  fwd boolean, rev boolean, common_artists text[], song_match boolean,
  shared_song text, details text[]
)
language sql stable security definer set search_path = public, extensions as $$
  with me as (select * from profiles where id = auth.uid()),
  pairs as (
    select o.*,
      person_fits(me.twin_country, me.twin_age, me.twin_sign, o.my_country, o.my_age, o.my_listening_age, o.my_sign) as f,
      person_fits(o.twin_country, o.twin_age, o.twin_sign, me.my_country, me.my_age, me.my_listening_age, me.my_sign) as r,
      detail_hits(me.twin_city, me.twin_time, me.twin_since, o.my_city, o.my_time, o.my_since) as hf,
      detail_hits(o.twin_city, o.twin_time, o.twin_since, me.my_city, me.my_time, me.my_since) as hr,
      fuzzy_eq(norm_song(me.shared_song), norm_song(o.shared_song)) as sm,
      array(select distinct trim(v) from unnest(o.shared_artists) v
            where exists (select 1 from unnest(me.shared_artists) u where fuzzy_eq(norm_txt(v), norm_txt(u)))) as ca
    from me cross join profiles o
    where o.id <> me.id
  )
  select instagram, my_city, my_country, my_age, my_sign, f, r, ca, sm, shared_song,
         array(select distinct x from unnest(case when f then hf else '{}' end || case when r then hr else '{}' end) x)
  from pairs
  where (f and r)
     or ((f or r) and (cardinality(ca) > 0 or sm
                       or (f and cardinality(hf) > 0) or (r and cardinality(hr) > 0)))
  order by (f and r) desc, cardinality(ca) desc, sm desc
  limit 50
$$;
revoke all on function public.find_twins() from public, anon;
grant execute on function public.find_twins() to authenticated;

create or replace function public.twin_stats()
returns json language sql stable security definer set search_path = public, extensions as $$
  with pairs as (
    select
      person_fits(a.twin_country, a.twin_age, a.twin_sign, b.my_country, b.my_age, b.my_listening_age, b.my_sign) as f,
      person_fits(b.twin_country, b.twin_age, b.twin_sign, a.my_country, a.my_age, a.my_listening_age, a.my_sign) as r,
      cardinality(detail_hits(a.twin_city, a.twin_time, a.twin_since, b.my_city, b.my_time, b.my_since)) > 0 as hf,
      cardinality(detail_hits(b.twin_city, b.twin_time, b.twin_since, a.my_city, a.my_time, a.my_since)) > 0 as hr,
      fuzzy_eq(norm_song(a.shared_song), norm_song(b.shared_song)) as sm,
      exists (select 1 from unnest(a.shared_artists) x join unnest(b.shared_artists) y
              on fuzzy_eq(norm_txt(x), norm_txt(y))) as ca
    from profiles a join profiles b
      on a.id < b.id and (a.twin_country = b.my_country or b.twin_country = a.my_country)
  )
  select json_build_object(
    'people', (select count(*) from profiles),
    'pairs', (select count(*) from pairs
              where (f and r) or ((f or r) and (ca or sm or (f and hf) or (r and hr))))
  )
$$;
