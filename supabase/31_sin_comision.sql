-- 31) Viajes "sin comisión": el administrador puede liberar un viaje del 13% (cortesía, compensación, prueba).
-- Ejecutar DESPUÉS del SQL 29.
alter table public.bookings add column if not exists no_commission boolean not null default false;
alter table public.bookings add column if not exists no_commission_reason text;

-- "Mi producción" del conductor ahora informa qué viajes van sin comisión
drop function if exists public.driver_production(date, date);
create or replace function public.driver_production(p_from date, p_to date)
returns table(id uuid, trip_date date, trip_time text, origin text, destination text, fare int, payment text, status text, trip_state text, no_commission boolean)
language sql stable security definer set search_path = public as $$
  select b.id, b.trip_date, b.trip_time, b.origin, b.destination, b.fare, b.payment, b.status, b.trip_state, b.no_commission
    from public.bookings b
   where b.driver_id = public.my_driver_id() and public.my_driver_id() is not null
     and b.trip_date >= p_from and b.trip_date < p_to and p_to - p_from <= 70
     and (b.status = 'realizada'
          or (b.trip_state = 'no_show' and b.payment ~* '(online|paga b&y|transferencia|cortes|factura mensual)'))
   order by b.trip_date, b.trip_time
   limit 1000
$$;
revoke all on function public.driver_production(date, date) from public;
grant execute on function public.driver_production(date, date) to authenticated;
