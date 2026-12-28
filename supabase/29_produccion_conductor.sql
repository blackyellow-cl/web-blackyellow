-- 29) "Mi producción" en la app del conductor: sus viajes realizados (y "no se presentó" pagados por B&Y) en un rango de fechas.
create or replace function public.driver_production(p_from date, p_to date)
returns table(id uuid, trip_date date, trip_time text, origin text, destination text, fare int, payment text, status text, trip_state text)
language sql stable security definer set search_path = public as $$
  select b.id, b.trip_date, b.trip_time, b.origin, b.destination, b.fare, b.payment, b.status, b.trip_state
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
