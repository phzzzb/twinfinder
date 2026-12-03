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
