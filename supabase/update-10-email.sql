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
