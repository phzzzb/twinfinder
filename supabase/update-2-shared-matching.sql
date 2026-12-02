-- Update 2: Matching über Land, Alter, Sternzeichen und gemeinsame Artists/Song.
-- Im Supabase SQL Editor ausführen (alles ersetzen, dann Run). Profile bleiben erhalten.

-- Matching (Version 2): nur Dinge, die jeder sicher weiß, plus das, was beide
-- Twins identisch in ihrem Wrapped sehen.
--   Land (Pflicht) 15 · Alter 20 · Sternzeichen 15
--   gemeinsame Artists: beide 30, einer 15 · gemeinsamer Song 20
-- Treffer ab 80, z. B. Land + Alter + Sternzeichen + beide Artists.
-- Stadt, Hörzeit und Startmonat zählen nicht. Gleiche Logik wie twinScore() in app.js.

create or replace function public.norm_txt(t text) returns text
language sql immutable as $$
  select regexp_replace(lower(coalesce(t, '')), '[^[:alnum:]]+', '', 'g')
$$;

-- Nur der Titel zählt: "When Love Takes Over – David Guetta" -> "whenlovetakesover"
create or replace function public.norm_song(t text) returns text
language sql immutable as $$
  select public.norm_txt(split_part(split_part(split_part(coalesce(t, ''), ' – ', 1), ' — ', 1), ' - ', 1))
$$;

create or replace function public.shared_score(a_artists text[], a_song text, b_artists text[], b_song text)
returns int language sql immutable as $$
  select
    case (select count(distinct public.norm_txt(x)) from unnest(a_artists) x
          where public.norm_txt(x) <> ''
            and public.norm_txt(x) in (select public.norm_txt(y) from unnest(b_artists) y))
      when 0 then 0 when 1 then 15 else 30 end
  + case when public.norm_song(a_song) <> '' and public.norm_song(a_song) = public.norm_song(b_song) then 20 else 0 end
$$;

-- Passt Person o (Land, Alter, Sternzeichen) zur Twin-Beschreibung t? 0 wenn das Land nicht stimmt.
create or replace function public.person_score(t_country text, t_age int, t_sign text, o_country text, o_age int, o_sign text)
returns int language sql immutable as $$
  select case when t_country is null or t_country <> o_country then 0 else
      15
    + case when t_age is not null and t_age = o_age then 20 else 0 end
    + case when t_sign is not null and t_sign = o_sign then 15 else 0 end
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
    select shared_score(me.shared_artists, me.shared_song, o.shared_artists, o.shared_song) as shared,
           person_score(me.twin_country, me.twin_age, me.twin_sign, o.my_country, o.my_age, o.my_sign) as p_fwd,
           person_score(o.twin_country, o.twin_age, o.twin_sign, me.my_country, me.my_age, me.my_sign) as p_rev
  ) b
  cross join lateral (
    select case when b.p_fwd = 0 then 0 else b.p_fwd + b.shared end as fwd,
           case when b.p_rev = 0 then 0 else b.p_rev + b.shared end as rev
  ) s
  cross join lateral (
    select coalesce(array_agg(distinct trim(v)), '{}') as common
    from unnest(o.shared_artists) v
    where norm_txt(v) <> '' and norm_txt(v) in (select norm_txt(u) from unnest(me.shared_artists) u)
  ) a
  where o.id <> me.id and (s.fwd >= 80 or s.rev >= 80)
  order by s.fwd + s.rev desc
  limit 50
$$;

revoke all on function public.find_twins() from public, anon;
grant execute on function public.find_twins() to authenticated;
