-- Perfiles de clientes, direcciones frecuentes y vales de rendición

create table if not exists public.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  name text,
  phone text,
  company_name text,
  company_rut text,
  cost_center text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.addresses (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  label text not null,
  address text not null,
  commune text,
  created_at timestamptz not null default now()
);
create index if not exists addresses_user_idx on public.addresses (user_id);

alter table public.bookings add column if not exists voucher_status text;
alter table public.bookings drop constraint if exists bookings_voucher_status_check;
alter table public.bookings add constraint bookings_voucher_status_check
  check (voucher_status is null or voucher_status in ('solicitado','aprobado','rechazado'));
alter table public.bookings add column if not exists voucher_requested_at timestamptz;
alter table public.bookings add column if not exists voucher_company text;
alter table public.bookings add column if not exists voucher_rut text;
alter table public.bookings add column if not exists voucher_cost_center text;
alter table public.bookings add column if not exists voucher_note text;
alter table public.bookings add column if not exists voucher_number int;
alter table public.bookings add column if not exists voucher_extra int not null default 0;
create sequence if not exists public.voucher_seq start 1;

-- Correo confirmado del usuario actual (evita que alguien vea reservas ajenas con un correo no verificado)
create or replace function public.my_email()
returns text language sql stable security definer set search_path = public, auth as
$$ select lower(email) from auth.users where id = auth.uid() and email_confirmed_at is not null $$;

alter table public.profiles  enable row level security;
alter table public.addresses enable row level security;

drop policy if exists "perfil propio" on public.profiles;
create policy "perfil propio" on public.profiles for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "admin ve perfiles" on public.profiles;
create policy "admin ve perfiles" on public.profiles for select to authenticated using (public.is_admin());

drop policy if exists "direcciones propias" on public.addresses;
create policy "direcciones propias" on public.addresses for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- El cliente ve sus reservas: las hechas con su cuenta y las hechas antes con el mismo correo
drop policy if exists "cliente ve sus reservas" on public.bookings;
create policy "cliente ve sus reservas" on public.bookings for select to authenticated
  using (user_id = auth.uid() or lower(email) = public.my_email());

-- Solicitar un vale (solo viajes realizados del propio cliente)
create or replace function public.request_voucher(p_booking uuid, p_company text, p_rut text, p_cost_center text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id = p_booking;
  if b.id is null then raise exception 'not found'; end if;
  if not (b.user_id = auth.uid() or lower(b.email) = public.my_email()) then raise exception 'forbidden'; end if;
  if b.status <> 'realizada' then raise exception 'not completed'; end if;
  if b.voucher_status in ('solicitado','aprobado') then raise exception 'already requested'; end if;
  update public.bookings set voucher_status = 'solicitado', voucher_requested_at = now(),
    voucher_company = nullif(trim(p_company),''), voucher_rut = nullif(trim(p_rut),''),
    voucher_cost_center = nullif(trim(p_cost_center),''), voucher_note = nullif(trim(p_note),''),
    user_id = coalesce(b.user_id, auth.uid())
  where id = p_booking;
end $$;

-- Aprobar o rechazar (solo administradores); al aprobar se asigna un número de vale
create or replace function public.review_voucher(p_booking uuid, p_approve boolean, p_extra int default 0)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  update public.bookings set
    voucher_status = case when p_approve then 'aprobado' else 'rechazado' end,
    voucher_extra = case when p_approve then greatest(coalesce(p_extra,0),0) else voucher_extra end,
    voucher_number = case when p_approve then coalesce(voucher_number, nextval('public.voucher_seq')) else voucher_number end
  where id = p_booking and voucher_status = 'solicitado';
end $$;

-- Historial del cliente con los datos del conductor asignado
create or replace function public.my_trips()
returns table(id uuid, created_at timestamptz, status text, service text, vehicle text, direction text, flight text,
  origin text, destination text, trip_date date, trip_time text, pax int, bags int, fare int, payment text, comments text,
  name text, email text, phone text, voucher_status text, voucher_number int, voucher_company text, voucher_rut text,
  voucher_cost_center text, voucher_note text, voucher_extra int, driver_name text, driver_phone text, driver_vehicle text, driver_plate text)
language sql stable security definer set search_path = public as $$
  select b.id, b.created_at, b.status, b.service, b.vehicle, b.direction, b.flight, b.origin, b.destination, b.trip_date,
    b.trip_time, b.pax, b.bags, b.fare, b.payment, b.comments, b.name, b.email, b.phone, b.voucher_status, b.voucher_number,
    b.voucher_company, b.voucher_rut, b.voucher_cost_center, b.voucher_note, b.voucher_extra, d.name, d.phone, d.vehicle, d.plate
  from public.bookings b left join public.drivers d on d.id = b.driver_id
  where auth.uid() is not null and (b.user_id = auth.uid() or lower(b.email) = public.my_email())
  order by b.trip_date desc, b.trip_time desc
  limit 200
$$;

grant execute on function public.my_email() to authenticated;
grant execute on function public.my_trips() to authenticated;
grant select, insert, update, delete on public.profiles, public.addresses to authenticated;
grant select, insert, update, delete on public.profiles, public.addresses to service_role;
grant usage on sequence public.voucher_seq to service_role;
grant execute on function public.request_voucher(uuid,text,text,text,text) to authenticated;
grant execute on function public.review_voucher(uuid,boolean,int) to authenticated;
