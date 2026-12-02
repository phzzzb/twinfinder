-- Update 3: robusteres Matching (auch für nicht-gegenseitige Twins) + Listening Age.
-- Im Supabase SQL Editor ausführen (alles ersetzen, dann Run). Profile bleiben erhalten.

-- Matching (Version 3)
-- Kern: Land + Alter + Sternzeichen der Twin-Beschreibung passen auf eine Person
--       (Alter darf das echte Alter oder das "Listening Age" sein).
-- Treffer, wenn der Kern in beide Richtungen passt ("gegenseitig"),
-- oder in eine Richtung plus mindestens eine Bestätigung:
-- gemeinsamer Artist, gemeinsamer Song, gleiche Stadt, Hörzeit oder Startmonat.
-- So klappt es auch, wenn Spotify-Twins nicht gegenseitig sind. Gleiche Logik wie app.js.

create extension if not exists unaccent with schema extensions;

alter table public.profiles add column if not exists my_listening_age smallint
  check (my_listening_age between 13 and 120);

-- "Rīga" / "riga " / "RIGA" -> "riga"
create or replace function public.norm_txt(t text) returns text
language sql stable as $$
  select regexp_replace(lower(extensions.unaccent(coalesce(t, ''))), '[^[:alnum:]]+', '', 'g')
$$;

-- Nur der Titel zählt: "When Love Takes Over – David Guetta" -> "whenlovetakesover"
create or replace function public.norm_song(t text) returns text
language sql stable as $$
  select public.norm_txt(split_part(split_part(split_part(coalesce(t, ''), ' – ', 1), ' — ', 1), ' - ', 1))
$$;

create or replace function public.person_fits(
  t_country text, t_age int, t_sign text,
  o_country text, o_age int, o_listening_age int, o_sign text
) returns boolean language sql immutable as $$
  select coalesce(t_country = o_country and t_sign = o_sign
                  and t_age is not null and (t_age = o_age or t_age = o_listening_age), false)
$$;

-- Welche Zusatzangaben der Twin-Beschreibung t passen auf Person o?
create or replace function public.detail_hits(
  t_city text, t_time text, t_since text, o_city text, o_time text, o_since text
) returns text[] language sql stable as $$
  select array_remove(array[
    case when public.norm_txt(t_city) <> '' and public.norm_txt(t_city) = public.norm_txt(o_city) then 'city' end,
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
      (norm_song(me.shared_song) <> '' and norm_song(me.shared_song) = norm_song(o.shared_song)) as sm,
      array(select distinct trim(v) from unnest(o.shared_artists) v
            where norm_txt(v) <> '' and norm_txt(v) in (select norm_txt(u) from unnest(me.shared_artists) u)) as ca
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
