-- 27) "En servicio" / "Desconectado" en la app del conductor.
-- Bloque 1 de 3
alter table public.drivers add column if not exists online boolean not null default false;
alter table public.drivers add column if not exists online_at timestamptz;
alter table public.drivers add column if not exists seen_at timestamptz;
alter table public.drivers add column if not exists last_lat double precision;
alter table public.drivers add column if not exists last_lng double precision;

-- Bloque 2 de 3: el conductor entra o sale de servicio
create or replace function public.driver_online(p_on boolean)
returns boolean language sql security definer set search_path = public as $$
  update public.drivers set online = p_on,
         online_at = case when p_on then now() else online_at end,
         seen_at = now()
   where id = public.my_driver_id()
  returning online
$$;
revoke all on function public.driver_online(boolean) from public;
grant execute on function public.driver_online(boolean) to authenticated;

-- Bloque 3 de 3: la app avisa que sigue conectada (cada 2 min, con ubicación). Tras 8 horas se desconecta sola.
create or replace function public.driver_ping(p_lat double precision, p_lng double precision)
returns boolean language sql security definer set search_path = public as $$
  update public.drivers set
         online = (online_at > now() - interval '8 hours'),
         seen_at = now(),
         last_lat = case when p_lat between -60 and -15 and p_lng between -80 and -60 then p_lat else last_lat end,
         last_lng = case when p_lat between -60 and -15 and p_lng between -80 and -60 then p_lng else last_lng end
   where id = public.my_driver_id() and online
  returning online
$$;
revoke all on function public.driver_ping(double precision, double precision) from public;
grant execute on function public.driver_ping(double precision, double precision) to authenticated;
create or replace function public.driver_status()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(online and online_at > now() - interval '8 hours', false) from public.drivers where id = public.my_driver_id()
$$;
revoke all on function public.driver_status() from public;
grant execute on function public.driver_status() to authenticated;
