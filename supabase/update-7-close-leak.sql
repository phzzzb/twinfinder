-- Update 7: Datenschutzlücke schließen.
-- Twin-Beschreibungen (Stadt, Hörzeit, Startmonat) sind öffentlich im Feed. Bisher zählten sie
-- als Bestätigung, wenn jemand die Beschreibung eines anderen erfüllt ("r"). So hätte man mit
-- kopierten Feed-Daten ein Match erzwingen und den Instagram-Namen sehen können.
-- Jetzt zählt in diese Richtung nur, was nirgends öffentlich steht: gemeinsame Artists oder Song.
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
         case when f then hf else '{}' end
  from pairs
  -- f: your twin description fits them. Needs their private age + sign, so 1 confirmation is enough.
  -- r: you fit their (public) twin description. Anyone can copy that from the feed, so only
  --    non-public confirmations count, and one guessable popular artist is not enough.
  where (f and r)
     or (f and (cardinality(ca) > 0 or sm or cardinality(hf) > 0))
     or (r and (cardinality(ca) >= 2 or sm))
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
              where (f and r) or (f and (ca or sm or hf)) or (r and (ca or sm or hr)))
  )
$$;
