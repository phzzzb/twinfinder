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
