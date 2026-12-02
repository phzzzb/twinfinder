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
