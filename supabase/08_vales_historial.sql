alter table public.bookings add column if not exists voucher_approved_at timestamptz;
update public.bookings set voucher_approved_at = coalesce(voucher_approved_at, voucher_requested_at) where voucher_status = 'aprobado';

create or replace function public.review_voucher(p_booking uuid, p_approve boolean, p_extra int default 0)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  update public.bookings set
    voucher_status = case when p_approve then 'aprobado' else 'rechazado' end,
    voucher_extra = case when p_approve then greatest(coalesce(p_extra,0),0) else voucher_extra end,
    voucher_number = case when p_approve then coalesce(voucher_number, nextval('public.voucher_seq')) else voucher_number end,
    voucher_approved_at = case when p_approve then now() else voucher_approved_at end
  where id = p_booking and voucher_status = 'solicitado';
end $$;

drop function if exists public.my_trips();
create function public.my_trips()
returns table(id uuid, created_at timestamptz, status text, service text, vehicle text, direction text, flight text,
  origin text, destination text, trip_date date, trip_time text, pax int, bags int, fare int, payment text, comments text,
  name text, email text, phone text, voucher_status text, voucher_number int, voucher_company text, voucher_rut text,
  voucher_cost_center text, voucher_note text, voucher_extra int, voucher_approved_at timestamptz,
  driver_name text, driver_phone text, driver_vehicle text, driver_plate text)
language sql stable security definer set search_path = public as $$
  select b.id, b.created_at, b.status, b.service, b.vehicle, b.direction, b.flight, b.origin, b.destination, b.trip_date,
    b.trip_time, b.pax, b.bags, b.fare, b.payment, b.comments, b.name, b.email, b.phone, b.voucher_status, b.voucher_number,
    b.voucher_company, b.voucher_rut, b.voucher_cost_center, b.voucher_note, b.voucher_extra, b.voucher_approved_at,
    d.name, d.phone, d.vehicle, d.plate
  from public.bookings b left join public.drivers d on d.id = b.driver_id
  where auth.uid() is not null and (b.user_id = auth.uid() or lower(b.email) = public.my_email())
  order by b.trip_date desc, b.trip_time desc
  limit 200
$$;
grant execute on function public.my_trips() to authenticated;
