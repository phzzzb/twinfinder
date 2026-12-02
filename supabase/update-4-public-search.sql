-- Update 4: öffentliche Suche ohne Login.
-- Gibt nur Twin-Beschreibungen + Land des Suchenden heraus, nie Instagram oder die eigene Stadt.

-- Neueste Twin-Beschreibungen für den Feed auf der Startseite.
create or replace function public.recent_looking()
returns table (from_country text, twin_city text, twin_country text, twin_age smallint,
               twin_sign text, twin_time text, twin_since text)
language sql stable security definer set search_path = public as $$
  select my_country, twin_city, twin_country, twin_age, twin_sign, twin_time, twin_since
  from profiles order by created_at desc limit 24
$$;

-- "Is someone looking for you?": Twin-Beschreibungen, die auf Land + Alter + Sternzeichen passen.
create or replace function public.looking_for(p_country text, p_age int, p_sign text)
returns table (from_country text, twin_city text, twin_country text, twin_age smallint,
               twin_sign text, twin_time text, twin_since text)
language sql stable security definer set search_path = public as $$
  select my_country, twin_city, twin_country, twin_age, twin_sign, twin_time, twin_since
  from profiles
  where twin_country = upper(p_country) and twin_age = p_age
    and (p_sign is null or p_sign = '' or twin_sign = p_sign)
  order by created_at desc limit 30
$$;

-- Personen + gefundene Paare (gleiche Regel wie find_twins).
create or replace function public.twin_stats()
returns json language sql stable security definer set search_path = public, extensions as $$
  with pairs as (
    select
      person_fits(a.twin_country, a.twin_age, a.twin_sign, b.my_country, b.my_age, b.my_listening_age, b.my_sign) as f,
      person_fits(b.twin_country, b.twin_age, b.twin_sign, a.my_country, a.my_age, a.my_listening_age, a.my_sign) as r,
      cardinality(detail_hits(a.twin_city, a.twin_time, a.twin_since, b.my_city, b.my_time, b.my_since)) > 0 as hf,
      cardinality(detail_hits(b.twin_city, b.twin_time, b.twin_since, a.my_city, a.my_time, a.my_since)) > 0 as hr,
      (norm_song(a.shared_song) <> '' and norm_song(a.shared_song) = norm_song(b.shared_song)) as sm,
      exists (select 1 from unnest(a.shared_artists) x join unnest(b.shared_artists) y
              on norm_txt(x) <> '' and norm_txt(x) = norm_txt(y)) as ca
    from profiles a join profiles b
      on a.id < b.id and (a.twin_country = b.my_country or b.twin_country = a.my_country)
  )
  select json_build_object(
    'people', (select count(*) from profiles),
    'pairs', (select count(*) from pairs
              where (f and r) or ((f or r) and (ca or sm or (f and hf) or (r and hr))))
  )
$$;

revoke all on function public.recent_looking() from public;
revoke all on function public.looking_for(text, int, text) from public;
revoke all on function public.twin_stats() from public;
grant execute on function public.recent_looking() to anon, authenticated;
grant execute on function public.looking_for(text, int, text) to anon, authenticated;
grant execute on function public.twin_stats() to anon, authenticated;
