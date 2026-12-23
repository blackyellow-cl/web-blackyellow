-- 22) Clientes particulares: pedir factura (en vez de vale) por un viaje realizado
alter table public.bookings add column if not exists invoice_status text check (invoice_status in ('solicitada', 'emitida', 'rechazada'));
alter table public.bookings add column if not exists invoice_name text;
alter table public.bookings add column if not exists invoice_rut text;
alter table public.bookings add column if not exists invoice_giro text;
alter table public.bookings add column if not exists invoice_address text;
alter table public.bookings add column if not exists invoice_comuna text;
alter table public.bookings add column if not exists invoice_email text;
alter table public.bookings add column if not exists invoice_requested_at timestamptz;
alter table public.bookings add column if not exists invoice_folio text;
alter table public.bookings add column if not exists invoice_issued_at timestamptz;

create or replace function public.request_invoice(p_booking uuid, p_name text, p_rut text, p_giro text, p_address text, p_comuna text, p_email text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id = p_booking;
  if b.id is null then raise exception 'not found'; end if;
  if not (b.user_id = auth.uid() or lower(b.email) = public.my_email()) then raise exception 'forbidden'; end if;
  if b.status <> 'realizada' then raise exception 'not completed'; end if;
  if b.voucher_status in ('solicitado', 'aprobado') then raise exception 'voucher requested'; end if;
  if b.invoice_status in ('solicitada', 'emitida') then raise exception 'already requested'; end if;
  if coalesce(trim(p_name), '') = '' or coalesce(trim(p_rut), '') = '' or coalesce(trim(p_giro), '') = ''
     or coalesce(trim(p_address), '') = '' or coalesce(trim(p_comuna), '') = '' or coalesce(trim(p_email), '') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'
    then raise exception 'missing data'; end if;
  update public.bookings set invoice_status = 'solicitada', invoice_requested_at = now(),
    invoice_name = left(trim(p_name), 150), invoice_rut = left(upper(trim(p_rut)), 15), invoice_giro = left(trim(p_giro), 150),
    invoice_address = left(trim(p_address), 200), invoice_comuna = left(trim(p_comuna), 80), invoice_email = left(lower(trim(p_email)), 150),
    user_id = coalesce(b.user_id, auth.uid())
  where id = p_booking;
end $$;
revoke all on function public.request_invoice(uuid, text, text, text, text, text, text) from public, anon;
grant execute on function public.request_invoice(uuid, text, text, text, text, text, text) to authenticated;

-- Un viaje con factura pedida no puede pedir vale
create or replace function public.request_voucher(p_booking uuid, p_company text, p_rut text, p_cost_center text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id = p_booking;
  if b.id is null then raise exception 'not found'; end if;
  if not (b.user_id = auth.uid() or lower(b.email) = public.my_email()) then raise exception 'forbidden'; end if;
  if b.status <> 'realizada' then raise exception 'not completed'; end if;
  if b.voucher_status in ('solicitado','aprobado') then raise exception 'already requested'; end if;
  if b.invoice_status in ('solicitada','emitida') then raise exception 'invoice requested'; end if;
  update public.bookings set voucher_status = 'solicitado', voucher_requested_at = now(),
    voucher_company = nullif(trim(p_company),''), voucher_rut = nullif(trim(p_rut),''),
    voucher_cost_center = nullif(trim(p_cost_center),''), voucher_note = nullif(trim(p_note),''),
    user_id = coalesce(b.user_id, auth.uid())
  where id = p_booking;
end $$;

-- Emitir (con N° de folio) o rechazar: solo administradores
create or replace function public.review_invoice(p_booking uuid, p_issue boolean, p_folio text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  if p_issue and coalesce(trim(p_folio), '') = '' then raise exception 'folio'; end if;
  update public.bookings set invoice_status = case when p_issue then 'emitida' else 'rechazada' end,
    invoice_folio = case when p_issue then trim(p_folio) else invoice_folio end,
    invoice_issued_at = case when p_issue then now() else invoice_issued_at end
  where id = p_booking and invoice_status = 'solicitada';
end $$;
revoke all on function public.review_invoice(uuid, boolean, text) from public, anon;
grant execute on function public.review_invoice(uuid, boolean, text) to authenticated;

-- Historial del cliente con el estado de la factura
drop function if exists public.my_trips();
create function public.my_trips()
returns table(id uuid, created_at timestamptz, status text, service text, vehicle text, direction text, flight text,
  origin text, destination text, trip_date date, trip_time text, pax int, bags int, fare int, payment text, comments text,
  name text, email text, phone text, voucher_status text, voucher_number int, voucher_company text, voucher_rut text,
  voucher_cost_center text, voucher_note text, voucher_extra int, driver_name text, driver_phone text, driver_vehicle text, driver_plate text,
  invoice_status text, invoice_folio text)
language sql stable security definer set search_path = public as $$
  select b.id, b.created_at, b.status, b.service, b.vehicle, b.direction, b.flight, b.origin, b.destination, b.trip_date,
    b.trip_time, b.pax, b.bags, b.fare, b.payment, b.comments, b.name, b.email, b.phone, b.voucher_status, b.voucher_number,
    b.voucher_company, b.voucher_rut, b.voucher_cost_center, b.voucher_note, b.voucher_extra, d.name, d.phone, d.vehicle, d.plate,
    b.invoice_status, b.invoice_folio
  from public.bookings b left join public.drivers d on d.id = b.driver_id
  where auth.uid() is not null and (b.user_id = auth.uid() or lower(b.email) = public.my_email())
  order by b.trip_date desc, b.trip_time desc
  limit 200
$$;
revoke all on function public.my_trips() from public, anon;
grant execute on function public.my_trips() to authenticated;
