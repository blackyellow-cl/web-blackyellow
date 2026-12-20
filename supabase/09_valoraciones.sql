-- Black & Yellow · Valoraciones después de cada viaje
create table if not exists public.ratings (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.bookings(id) on delete cascade,
  role text not null check (role in ('pasajero','conductor')),   -- quién valora
  token uuid not null unique default gen_random_uuid(),
  stars int check (stars between 1 and 5),
  ok boolean,
  comment text check (char_length(comment) <= 1000),
  sent_at timestamptz not null default now(),
  rated_at timestamptz,
  alert_sent boolean not null default false,
  unique (booking_id, role)
);
alter table public.ratings enable row level security;
drop policy if exists ratings_admin on public.ratings;
create policy ratings_admin on public.ratings for select using (public.is_admin());
grant select, insert, update on public.ratings to service_role;

-- Datos mínimos para mostrar la página de valoración (sin datos personales completos)
create or replace function public.rating_info(p_token uuid)
returns table(role text, trip_date date, trip_time text, origin text, destination text, other_name text, lang text, rated boolean, stars int)
language sql stable security definer set search_path = public as $$
  select r.role, b.trip_date, b.trip_time, b.origin, b.destination,
    split_part(case when r.role = 'pasajero' then coalesce(d.name,'') else b.name end, ' ', 1),
    case when r.role = 'pasajero' then coalesce(b.lang,'es') else 'es' end,
    r.rated_at is not null, r.stars
  from public.ratings r join public.bookings b on b.id = r.booking_id left join public.drivers d on d.id = b.driver_id
  where r.token = p_token
$$;

create or replace function public.submit_rating(p_token uuid, p_stars int, p_ok boolean, p_comment text)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if p_stars is null or p_stars < 1 or p_stars > 5 then raise exception 'stars'; end if;
  update public.ratings set stars = p_stars, ok = coalesce(p_ok, true), comment = nullif(left(trim(coalesce(p_comment,'')),1000),''), rated_at = now()
   where token = p_token and rated_at is null;
  return found;
end $$;

revoke all on function public.rating_info(uuid) from public;
revoke all on function public.submit_rating(uuid,int,boolean,text) from public;
grant execute on function public.rating_info(uuid) to anon, authenticated;
grant execute on function public.submit_rating(uuid,int,boolean,text) to anon, authenticated;
