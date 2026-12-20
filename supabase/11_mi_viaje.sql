-- Black & Yellow · Página "Mi viaje": el cliente ve su conductor con N° de reserva + últimos 4 dígitos del teléfono
create or replace function public.trip_lookup(p_ref text, p_last4 text)
returns table(ref text, status text, service text, vehicle text, direction text, flight text, origin text, destination text,
  trip_date date, trip_time text, pax int, payment text, fare int, name text, lang text,
  driver_name text, driver_phone text, driver_vehicle text, driver_plate text)
language sql stable security definer set search_path = public as $$
  select upper(left(b.id::text, 8)), b.status, b.service, b.vehicle, b.direction, b.flight, b.origin, b.destination,
    b.trip_date, b.trip_time, b.pax, b.payment, b.fare, split_part(b.name, ' ', 1), coalesce(b.lang, 'es'),
    case when b.status = 'confirmada' then d.name end,
    case when b.status = 'confirmada' then d.phone end,
    case when b.status = 'confirmada' then d.vehicle end,
    case when b.status = 'confirmada' then d.plate end
  from public.bookings b left join public.drivers d on d.id = b.driver_id
  where length(coalesce(p_ref, '')) = 8 and length(coalesce(p_last4, '')) = 4
    and upper(left(b.id::text, 8)) = upper(p_ref)
    and right(regexp_replace(b.phone, '\D', '', 'g'), 4) = p_last4
    and b.trip_date >= (now() at time zone 'America/Santiago')::date - 3
  limit 1
$$;
revoke all on function public.trip_lookup(text, text) from public;
grant execute on function public.trip_lookup(text, text) to anon, authenticated;
