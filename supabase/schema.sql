-- Twinfinder: Datenbank-Schema für Supabase
-- Im Supabase-Dashboard unter "SQL Editor" komplett ausführen.

create table if not exists public.profiles (
  id            uuid primary key references auth.users(id) on delete cascade,
  instagram     text not null unique check (instagram ~ '^[a-z0-9._]{1,30}$'),

  -- Über dich (so würde dein Twin dich in seinem Wrapped sehen)
  my_city       text not null default '' check (char_length(my_city) <= 80),
  my_country    char(2) not null,
  my_age        smallint check (my_age between 13 and 120),
  my_listening_age smallint check (my_listening_age between 13 and 120),
  my_sign       text check (my_sign in ('widder','stier','zwillinge','krebs','loewe','jungfrau','waage','skorpion','schuetze','steinbock','wassermann','fische')),
  my_time       text check (my_time in ('morgen','vormittag','mittag','nachmittag','abend','nacht')),
  my_since      text check (my_since ~ '^\d{4}-\d{2}$'),

  -- Dein Twin, wie er in deinem Wrapped beschrieben wird
  twin_city     text not null default '' check (char_length(twin_city) <= 80),
  twin_country  char(2) not null,
  twin_age      smallint check (twin_age between 13 and 120),
  twin_sign     text check (twin_sign in ('widder','stier','zwillinge','krebs','loewe','jungfrau','waage','skorpion','schuetze','steinbock','wassermann','fische')),
  twin_time     text check (twin_time in ('morgen','vormittag','mittag','nachmittag','abend','nacht')),
  twin_since    text check (twin_since ~ '^\d{4}-\d{2}$'),

  -- Was euch verbindet
  shared_artists text[] not null default '{}' check (cardinality(shared_artists) <= 4),
  shared_song    text not null default '' check (char_length(shared_song) <= 200),
  twin_song      text not null default '' check (char_length(twin_song) <= 200),

  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

alter table public.profiles enable row level security;

-- Nötig, wenn "Grant API access to new tables automatically" aus ist.
-- Was jemand tatsächlich sieht, regeln die Policies darunter.
revoke all on public.profiles from anon;
grant select, insert, update, delete on public.profiles to authenticated;

-- Jeder sieht und ändert nur das eigene Profil. Andere Profile sind nur
-- über find_twins() erreichbar, und dort nur, wenn sie wirklich passen.
drop policy if exists "eigenes Profil lesen" on public.profiles;
drop policy if exists "eigenes Profil anlegen" on public.profiles;
drop policy if exists "eigenes Profil ändern" on public.profiles;
drop policy if exists "eigenes Profil löschen" on public.profiles;
create policy "eigenes Profil lesen"   on public.profiles for select to authenticated using (auth.uid() = id);
create policy "eigenes Profil anlegen" on public.profiles for insert to authenticated with check (auth.uid() = id);
create policy "eigenes Profil ändern"  on public.profiles for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);
create policy "eigenes Profil löschen" on public.profiles for delete to authenticated using (auth.uid() = id);

-- Matching (Version 3)
-- Kern: Land + Alter + Sternzeichen der Twin-Beschreibung passen auf eine Person
--       (Alter darf das echte Alter oder das "Listening Age" sein).
-- Treffer, wenn der Kern in beide Richtungen passt ("gegenseitig"),
-- oder in eine Richtung plus mindestens eine Bestätigung:
-- gemeinsamer Artist, gemeinsamer Song, gleiche Stadt, Hörzeit oder Startmonat.
-- So klappt es auch, wenn Spotify-Twins nicht gegenseitig sind. Gleiche Logik wie app.js.

create extension if not exists unaccent with schema extensions;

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

-- Anzahl Profile für die Startseite (ohne Login sichtbar, verrät nichts anderes).
create or replace function public.twin_count()
returns bigint language sql stable security definer set search_path = public as $$
  select count(*) from profiles
$$;

revoke all on function public.find_twins() from public, anon;
grant execute on function public.find_twins() to authenticated;
grant execute on function public.twin_count() to anon, authenticated;

-- ===== Update 4 (öffentliche Suche) =====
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

-- ===== Update 5 (Besucher) =====
-- Update 5: echter Besucherzähler (nur eine Zahl, keine IP, kein Cookie).
create table if not exists public.site_stats (id int primary key default 1 check (id = 1), visits bigint not null default 0);
insert into public.site_stats (id, visits) values (1, 0) on conflict do nothing;
alter table public.site_stats enable row level security;
revoke all on public.site_stats from anon, authenticated;

-- Zählt einen Besuch und gibt alle Zahlen für die Startseite zurück.
create or replace function public.hit()
returns json language sql volatile security definer set search_path = public, extensions as $$
  with u as (update site_stats set visits = visits + 1 where id = 1 returning visits)
  select (twin_stats()::jsonb || jsonb_build_object('visits', (select visits from u)))::json
$$;

revoke all on function public.hit() from public;
grant execute on function public.hit() to anon, authenticated;

-- ===== Update 6 (Tippfehler-tolerant) =====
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
-- Update 8: Alter darf um 1 Jahr abweichen (Wrapped-Daten sind von früher im Jahr, dazwischen kann ein Geburtstag liegen).
create or replace function public.person_fits(
  t_country text, t_age int, t_sign text,
  o_country text, o_age int, o_listening_age int, o_sign text
) returns boolean language sql immutable as $$
  select coalesce(t_country = o_country and t_sign = o_sign and t_age is not null
                  and (abs(t_age - o_age) <= 1 or abs(t_age - o_listening_age) <= 1), false)
$$;

-- "Is someone looking for you?" ebenfalls mit ±1 Jahr.
create or replace function public.looking_for(p_country text, p_age int, p_sign text)
returns table (from_country text, twin_city text, twin_country text, twin_age smallint,
               twin_sign text, twin_time text, twin_since text)
language sql stable security definer set search_path = public as $$
  select my_country, twin_city, twin_country, twin_age, twin_sign, twin_time, twin_since
  from profiles
  where twin_country = upper(p_country) and abs(twin_age - p_age) <= 1
    and (p_sign is null or p_sign = '' or twin_sign = p_sign)
  order by abs(twin_age - p_age), created_at desc limit 30
$$;
revoke all on function public.looking_for(text, int, text) from public;
grant execute on function public.looking_for(text, int, text) to anon, authenticated;
-- Update 9: Partner-API. Andere Audio-Twin-Seiten können fragen, ob der Twin ihres Nutzers hier ist.
-- Nur Profile mit Haken "share_partners". Nie Instagram, nie die interne ID.
alter table public.profiles add column if not exists share_partners boolean not null default false;

-- Sternzeichen: englisch oder deutsch rein, interner Schlüssel raus (und zurück auf Englisch).
create or replace function public.sign_key(t text) returns text language sql immutable as $$
  select case lower(trim(coalesce(t, '')))
    when 'aries' then 'widder' when 'taurus' then 'stier' when 'gemini' then 'zwillinge'
    when 'cancer' then 'krebs' when 'leo' then 'loewe' when 'virgo' then 'jungfrau'
    when 'libra' then 'waage' when 'scorpio' then 'skorpion' when 'sagittarius' then 'schuetze'
    when 'capricorn' then 'steinbock' when 'aquarius' then 'wassermann' when 'pisces' then 'fische'
    else lower(trim(coalesce(t, ''))) end
$$;
create or replace function public.sign_en(k text) returns text language sql immutable as $$
  select case k
    when 'widder' then 'aries' when 'stier' then 'taurus' when 'zwillinge' then 'gemini'
    when 'krebs' then 'cancer' when 'loewe' then 'leo' when 'jungfrau' then 'virgo'
    when 'waage' then 'libra' when 'skorpion' then 'scorpio' when 'schuetze' then 'sagittarius'
    when 'steinbock' then 'capricorn' when 'wassermann' then 'aquarius' when 'fische' then 'pisces' end
$$;
create or replace function public.time_en(k text) returns text language sql immutable as $$
  select case k when 'morgen' then 'morning' when 'vormittag' then 'late morning' when 'mittag' then 'midday'
    when 'nachmittag' then 'afternoon' when 'abend' then 'evening' when 'nacht' then 'night' end
$$;

-- p_*:      the partner's user, as Wrapped would describe them (age may be real or listening age)
-- p_twin_*: the twin from that user's own Wrapped card
create or replace function public.partner_match(
  p_country text, p_age int, p_sign text,
  p_twin_country text, p_twin_age int, p_twin_sign text
) returns table (
  kind text, city text, country text, age smallint, listening_age smallint, sign text,
  listens text, since text, artists text[], song text, site text
)
language sql stable security definer set search_path = public, extensions as $$
  select * from (
    -- Someone here fits the twin on your user's card.
    select 'your_twin_may_be_here'::text, my_city, my_country::text, my_age, my_listening_age, sign_en(my_sign),
           time_en(my_time), my_since, shared_artists, shared_song, 'https://audiotwin.pages.dev'::text
    from profiles
    where share_partners
      and person_fits(upper(p_twin_country), p_twin_age, sign_key(p_twin_sign), my_country, my_age, my_listening_age, my_sign)
    union all
    -- Someone here has a twin card that describes your user.
    select 'someone_here_is_looking_for_you', twin_city, twin_country::text, twin_age, null::smallint, sign_en(twin_sign),
           time_en(twin_time), twin_since, shared_artists, shared_song, 'https://audiotwin.pages.dev'
    from profiles
    where share_partners
      and person_fits(twin_country, twin_age, twin_sign, upper(p_country), p_age, p_age, sign_key(p_sign))
  ) x
  limit 50
$$;
revoke all on function public.partner_match(text, int, text, text, int, text) from public;
grant execute on function public.partner_match(text, int, text, text, int, text) to anon, authenticated;
-- Update 10: E-Mail, wenn ein passender Twin dazukommt + Profil wirklich löschen.
-- Die E-Mail selbst liegt in Supabase Auth (auth.users), nicht in profiles.
-- Mails gehen über Brevo. API-Key und Absender stehen im Vault (eigener Schritt, siehe Anleitung).
create extension if not exists pg_net with schema extensions;

-- Gleiche Regel wie find_twins(), aus Sicht von m (bekommt die Mail) auf den Neuen o.
create or replace function public.is_match(m public.profiles, o public.profiles) returns boolean
language sql stable set search_path = public, extensions as $$
  with x as (
    select
      person_fits(m.twin_country, m.twin_age, m.twin_sign, o.my_country, o.my_age, o.my_listening_age, o.my_sign) as f,
      person_fits(o.twin_country, o.twin_age, o.twin_sign, m.my_country, m.my_age, m.my_listening_age, m.my_sign) as r,
      cardinality(detail_hits(m.twin_city, m.twin_time, m.twin_since, o.my_city, o.my_time, o.my_since)) as hf,
      fuzzy_eq(norm_song(m.shared_song), norm_song(o.shared_song)) as sm,
      (select count(*) from unnest(o.shared_artists) v
        where exists (select 1 from unnest(m.shared_artists) u where fuzzy_eq(norm_txt(v), norm_txt(u)))) as ca
  )
  select (f and r) or (f and (ca > 0 or sm or hf > 0)) or (r and (ca >= 2 or sm)) from x
$$;
revoke all on function public.is_match(public.profiles, public.profiles) from public, anon, authenticated;

-- Wer wurde über wen schon benachrichtigt (damit niemand doppelt Mails bekommt).
create table if not exists public.notify_log (
  profile_id uuid not null references auth.users(id) on delete cascade,
  about      uuid not null references auth.users(id) on delete cascade,
  sent_at    timestamptz not null default now(),
  primary key (profile_id, about)
);
alter table public.notify_log enable row level security;
revoke all on public.notify_log from anon, authenticated;

create or replace function public.notify_matches() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare
  k text; sender text; rec record;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'brevo_api_key';
  select decrypted_secret into sender from vault.decrypted_secrets where name = 'brevo_sender';
  if k is null or sender is null then return new; end if;

  for rec in
    select p.id, u.email
    from profiles p join auth.users u on u.id = p.id
    where p.id <> new.id
      and u.email is not null and u.email_confirmed_at is not null
      and is_match(p, new)
      and not exists (select 1 from notify_log l where l.profile_id = p.id and l.about = new.id)
    limit 20
  loop
    insert into notify_log (profile_id, about) values (rec.id, new.id) on conflict do nothing;
    perform net.http_post(
      url := 'https://api.brevo.com/v3/smtp/email',
      headers := jsonb_build_object('api-key', k, 'content-type', 'application/json', 'accept', 'application/json'),
      body := jsonb_build_object(
        'sender', jsonb_build_object('name', 'Twinfinder', 'email', sender),
        'to', jsonb_build_array(jsonb_build_object('email', rec.email)),
        'subject', 'Your Audio Twin may have just joined',
        'htmlContent',
          '<div style="font-family:system-ui,sans-serif;font-size:16px;line-height:1.5">'
          || '<p>Someone who fits your Spotify Wrapped <b>Audio Twin</b> just joined Twinfinder.</p>'
          || '<p><a href="https://audiotwin.pages.dev/?login=1" style="background:#cdf564;color:#121212;padding:12px 20px;border-radius:999px;text-decoration:none;font-weight:700">See who it is</a></p>'
          || '<p style="color:#888;font-size:12px">You get this because you asked to be told when your twin joins. '
          || 'To stop, delete your profile on audiotwin.pages.dev.</p></div>'
      ));
  end loop;
  return new;
exception when others then
  return new; -- a mail problem must never block saving a profile
end $$;

drop trigger if exists notify_matches on public.profiles;
create trigger notify_matches
  after insert or update of twin_country, twin_age, twin_sign, my_country, my_age, my_listening_age, my_sign, shared_artists, shared_song
  on public.profiles for each row execute function public.notify_matches();

-- "Profil löschen" löscht jetzt das ganze Konto inkl. E-Mail (das Profil hängt per cascade dran).
create or replace function public.delete_me() returns void
language sql security definer set search_path = public as $$
  delete from auth.users where id = auth.uid();
$$;
revoke all on function public.delete_me() from public, anon;
grant execute on function public.delete_me() to authenticated;
-- Update 11: Open Twin Exchange (datensparsame Partner-API).
-- Vorher: jeder konnte partner_match aufrufen und bekam Stadt, Alter, Artists, Song zurück.
-- Jetzt: nur Partnerseiten mit eigenem Schlüssel. Sie schicken die Daten IHRES Nutzers,
-- wir vergleichen hier, und zurück kommt nur "ja, vielleicht hier" + Stärke + Link. Keine Profildaten.
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.partner_sites (
  id          bigint generated always as identity primary key,
  name        text not null,
  url         text not null,
  key_hash    text not null unique,
  active      boolean not null default true,
  win_start   timestamptz not null default now(),
  win_count   int not null default 0,
  created_at  timestamptz not null default now()
);
alter table public.partner_sites enable row level security;
revoke all on public.partner_sites from anon, authenticated;

-- Nur im SQL Editor (als Admin) aufrufen: legt eine Partnerseite an und gibt den Schlüssel EINMAL aus.
create or replace function public.add_partner(p_name text, p_url text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare k text := 'tx_' || encode(extensions.gen_random_bytes(24), 'hex');
begin
  insert into partner_sites (name, url, key_hash) values (p_name, p_url, encode(extensions.digest(k, 'sha256'), 'hex'));
  return k;
end $$;
revoke all on function public.add_partner(text, text) from public, anon, authenticated;

-- Die alte, offene Version abschalten.
drop function if exists public.partner_match(text, int, text, text, int, text);

-- p_*:      der Nutzer der Partnerseite, wie Wrapped ihn beschreiben würde (Alter = echtes oder Hör-Alter)
-- p_twin_*: der Twin von seiner eigenen Wrapped-Karte
-- Antwort: kind, strength ('strong' = Stadt/Artist/Song passen auch, sonst 'possible'), site. Sonst nichts.
create or replace function public.exchange_match(
  p_key text,
  p_country text, p_age int, p_sign text, p_city text,
  p_twin_country text, p_twin_age int, p_twin_sign text, p_twin_city text,
  p_artists text[] default '{}', p_song text default null
) returns table (kind text, strength text, site text)
language plpgsql volatile security definer set search_path = public, extensions as $$
declare ps partner_sites;
begin
  select * into ps from partner_sites
   where key_hash = encode(extensions.digest(coalesce(p_key, ''), 'sha256'), 'hex') and active;
  if ps.id is null then raise exception 'invalid partner key' using errcode = '28000'; end if;

  -- höchstens 600 Anfragen pro Stunde und Partner
  if ps.win_start < now() - interval '1 hour' then
    update partner_sites set win_start = now(), win_count = 1 where id = ps.id;
  elsif ps.win_count >= 600 then
    raise exception 'rate limit' using errcode = '54000';
  else
    update partner_sites set win_count = win_count + 1 where id = ps.id;
  end if;

  return query
  with c as (
    select
      person_fits(upper(p_twin_country), p_twin_age, sign_key(p_twin_sign), my_country, my_age, my_listening_age, my_sign) as fits_twin,
      person_fits(twin_country, twin_age, twin_sign, upper(p_country), p_age, p_age, sign_key(p_sign)) as fits_user,
      fuzzy_eq(norm_txt(p_twin_city), norm_txt(my_city)) as city_twin,
      fuzzy_eq(norm_txt(twin_city), norm_txt(p_city)) as city_user,
      fuzzy_eq(norm_song(p_song), norm_song(shared_song))
        or exists (select 1 from unnest(shared_artists) u, unnest(coalesce(p_artists, '{}')) v
                   where fuzzy_eq(norm_txt(u), norm_txt(v))) as taste
    from profiles where share_partners
  )
  select distinct k, s, 'https://audiotwin.pages.dev/'::text from (
    select 'your_twin_may_be_here'::text k, case when city_twin or taste then 'strong' else 'possible' end s from c where fits_twin
    union all
    select 'someone_here_is_looking_for_you', case when city_user or taste then 'strong' else 'possible' end from c where fits_user
  ) x;
end $$;
revoke all on function public.exchange_match(text, text, int, text, text, text, int, text, text, text[], text) from public;
grant execute on function public.exchange_match(text, text, int, text, text, text, int, text, text, text[], text) to anon, authenticated;
