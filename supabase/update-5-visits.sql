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
