-- 25) Número de móvil de cada conductor (Móvil 25, Móvil 40…) y varios vehículos por móvil.
--     El móvil es único entre los conductores ACTIVOS: si un conductor se va, se desactiva (su historial queda)
--     y su número se puede asignar a un conductor nuevo.
alter table public.drivers add column if not exists mobile integer check (mobile is null or mobile > 0);
drop index if exists public.drivers_mobile_idx;
create unique index if not exists drivers_mobile_active_idx on public.drivers (mobile) where mobile is not null and active;
-- Otros vehículos del mismo móvil (por ejemplo sedán y van): [{"t":"Van","v":"Hyundai H1","p":"ABCD12"}]
alter table public.drivers add column if not exists vehicles jsonb not null default '[]'::jsonb;
-- Vehículo con el que se hace cada viaje (se guarda al asignar)
alter table public.bookings add column if not exists drv_vehicle text;
alter table public.bookings add column if not exists drv_plate text;

-- El cliente ve el vehículo asignado a su viaje (Mi viaje y Mi cuenta)
create or replace function public.trip_lookup(p_ref text, p_last4 text)
returns table(ref text, status text, service text, vehicle text, direction text, flight text, origin text, destination text,
  trip_date date, trip_time text, pax int, payment text, fare int, name text, lang text,
  driver_name text, driver_phone text, driver_vehicle text, driver_plate text,
  trip_state text, driver_lat double precision, driver_lng double precision, driver_loc_at timestamptz)
language sql stable security definer set search_path = public as $$
  select upper(left(b.id::text, 8)), b.status, b.service, b.vehicle, b.direction, b.flight, b.origin, b.destination,
    b.trip_date, b.trip_time, b.pax, b.payment, b.fare, split_part(b.name, ' ', 1), coalesce(b.lang, 'es'),
    case when b.status = 'confirmada' then d.name end,
    case when b.status = 'confirmada' then d.phone end,
    case when b.status = 'confirmada' then coalesce(b.drv_vehicle, d.vehicle) end,
    case when b.status = 'confirmada' then coalesce(b.drv_plate, d.plate) end,
    b.trip_state,
    case when b.status = 'confirmada' and b.trip_state in ('en_camino', 'llegue', 'en_viaje') then b.driver_lat end,
    case when b.status = 'confirmada' and b.trip_state in ('en_camino', 'llegue', 'en_viaje') then b.driver_lng end,
    case when b.status = 'confirmada' and b.trip_state in ('en_camino', 'llegue', 'en_viaje') then b.driver_loc_at end
  from public.bookings b left join public.drivers d on d.id = b.driver_id
  where length(coalesce(p_ref, '')) = 8 and length(coalesce(p_last4, '')) = 4
    and upper(left(b.id::text, 8)) = upper(p_ref)
    and right(regexp_replace(b.phone, '\D', '', 'g'), 4) = p_last4
    and b.trip_date >= (now() at time zone 'America/Santiago')::date - 3
  limit 1
$$;
revoke all on function public.trip_lookup(text, text) from public;
grant execute on function public.trip_lookup(text, text) to anon, authenticated;

create or replace function public.my_trips()
returns table(id uuid, created_at timestamptz, status text, service text, vehicle text, direction text, flight text,
  origin text, destination text, trip_date date, trip_time text, pax int, bags int, fare int, payment text, comments text,
  name text, email text, phone text, voucher_status text, voucher_number int, voucher_company text, voucher_rut text,
  voucher_cost_center text, voucher_note text, voucher_extra int, driver_name text, driver_phone text, driver_vehicle text, driver_plate text,
  invoice_status text, invoice_folio text)
language sql stable security definer set search_path = public as $$
  select b.id, b.created_at, b.status, b.service, b.vehicle, b.direction, b.flight, b.origin, b.destination, b.trip_date,
    b.trip_time, b.pax, b.bags, b.fare, b.payment, b.comments, b.name, b.email, b.phone, b.voucher_status, b.voucher_number,
    b.voucher_company, b.voucher_rut, b.voucher_cost_center, b.voucher_note, b.voucher_extra, d.name, d.phone, coalesce(b.drv_vehicle, d.vehicle), coalesce(b.drv_plate, d.plate),
    b.invoice_status, b.invoice_folio
  from public.bookings b left join public.drivers d on d.id = b.driver_id
  where auth.uid() is not null and (b.user_id = auth.uid() or lower(b.email) = public.my_email())
  order by b.trip_date desc, b.trip_time desc
  limit 200
$$;
revoke all on function public.my_trips() from public, anon;
grant execute on function public.my_trips() to authenticated;
