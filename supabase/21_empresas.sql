-- 21) Portal para empresas: empresas, empleados, centros de costo, límites de gasto y facturación mensual.
create table if not exists public.companies (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  rut text,
  billing text not null default 'por_viaje' check (billing in ('mensual', 'por_viaje')),
  monthly_limit integer check (monthly_limit is null or monthly_limit > 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.company_members (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  email text not null,
  name text,
  role text not null default 'empleado' check (role in ('admin', 'empleado')),
  monthly_limit integer check (monthly_limit is null or monthly_limit > 0),
  created_at timestamptz not null default now()
);
create unique index if not exists company_members_email_idx on public.company_members (lower(email));
create table if not exists public.cost_centers (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null,
  unique (company_id, name)
);
alter table public.bookings add column if not exists company_id uuid references public.companies(id);
alter table public.bookings add column if not exists cost_center text;
alter table public.bookings add column if not exists booked_by text;
create index if not exists bookings_company_idx on public.bookings (company_id, trip_date);

alter table public.companies enable row level security;
alter table public.company_members enable row level security;
alter table public.cost_centers enable row level security;
drop policy if exists "admin empresas" on public.companies;
create policy "admin empresas" on public.companies for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "admin miembros" on public.company_members;
create policy "admin miembros" on public.company_members for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "admin centros" on public.cost_centers;
create policy "admin centros" on public.cost_centers for all to authenticated using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.companies, public.company_members, public.cost_centers to authenticated;

-- Miembro de empresa del usuario conectado (correo confirmado)
create or replace function public.my_member()
returns public.company_members language sql stable security definer set search_path = public, auth as $$
  select m.* from public.company_members m
  join public.companies c on c.id = m.company_id and c.active
  join auth.users u on lower(u.email) = lower(m.email)
  where u.id = auth.uid() and u.email_confirmed_at is not null
  limit 1
$$;
revoke all on function public.my_member() from public, anon;

-- Gasto del mes (sin canceladas) de una empresa, o de un empleado si se indica el correo
create or replace function public.company_spent(p_company uuid, p_email text, p_month date)
returns integer language sql stable security definer set search_path = public as $$
  select coalesce(sum(fare), 0)::int from public.bookings
  where company_id = p_company and status <> 'cancelada'
    and trip_date >= date_trunc('month', p_month)::date and trip_date < (date_trunc('month', p_month) + interval '1 month')::date
    and (p_email is null or lower(booked_by) = lower(p_email))
$$;
revoke all on function public.company_spent(uuid, text, date) from public, anon, authenticated;

-- Datos de la empresa para "Mi cuenta" y el formulario de reserva
create or replace function public.my_company()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m public.company_members; c public.companies; m0 date := (now() at time zone 'America/Santiago')::date;
begin
  m := public.my_member();
  if m.id is null then return null; end if;
  select * into c from public.companies where id = m.company_id;
  return jsonb_build_object('id', c.id, 'name', c.name, 'rut', c.rut, 'billing', c.billing, 'role', m.role,
    'company_limit', c.monthly_limit, 'my_limit', m.monthly_limit,
    'company_spent', public.company_spent(c.id, null, m0), 'my_spent', public.company_spent(c.id, m.email, m0),
    'cost_centers', coalesce((select jsonb_agg(name order by name) from public.cost_centers where company_id = c.id), '[]'::jsonb));
end $$;
revoke all on function public.my_company() from public, anon;
grant execute on function public.my_company() to authenticated;

-- Viajes de la empresa de un mes: el administrador de la empresa ve todos; el empleado, los suyos
create or replace function public.company_trips(p_month text)
returns table(id uuid, trip_date date, trip_time text, status text, service text, vehicle text, origin text, destination text,
  name text, booked_by text, cost_center text, fare int, payment text, driver_name text)
language plpgsql stable security definer set search_path = public as $$
declare m public.company_members; d date;
begin
  m := public.my_member();
  if m.id is null then raise exception 'Sin empresa'; end if;
  d := to_date(coalesce(nullif(p_month, ''), to_char(now() at time zone 'America/Santiago', 'YYYY-MM')) || '-01', 'YYYY-MM-DD');
  return query select b.id, b.trip_date, b.trip_time, b.status, b.service, b.vehicle, b.origin, b.destination,
      b.name, b.booked_by, b.cost_center, b.fare, b.payment, dr.name
    from public.bookings b left join public.drivers dr on dr.id = b.driver_id
    where b.company_id = m.company_id and b.trip_date >= d and b.trip_date < (d + interval '1 month')::date
      and (m.role = 'admin' or lower(b.booked_by) = lower(m.email))
    order by b.trip_date, b.trip_time;
end $$;
revoke all on function public.company_trips(text) from public, anon;
grant execute on function public.company_trips(text) to authenticated;

-- Reservas a nombre de una empresa: valida el empleado, el centro de costo y los límites; fija la forma de pago
create or replace function public.check_company_booking()
returns trigger language plpgsql security definer set search_path = public as $$
declare m public.company_members; c public.companies; mon date; lim_c int; lim_m int;
begin
  if new.company_id is null then return new; end if;
  if public.is_admin() then
    if new.cost_center is not null and not exists (select 1 from public.cost_centers where company_id = new.company_id and name = new.cost_center)
      then raise exception 'Centro de costo no válido'; end if;
    return new;
  end if;
  m := public.my_member();
  if m.id is null or m.company_id is distinct from new.company_id then raise exception 'No perteneces a esta empresa'; end if;
  select * into c from public.companies where id = new.company_id;
  if exists (select 1 from public.cost_centers where company_id = c.id) then
    if new.cost_center is null or not exists (select 1 from public.cost_centers where company_id = c.id and name = new.cost_center)
      then raise exception 'Elige un centro de costo'; end if;
  else new.cost_center := null; end if;
  new.booked_by := m.email;
  if c.billing = 'mensual' then new.payment := 'Factura mensual (empresa)'; end if;
  mon := new.trip_date;
  if c.monthly_limit is not null and public.company_spent(c.id, null, mon) + coalesce(new.fare, 0) > c.monthly_limit
    then raise exception 'Se supera el límite mensual de la empresa'; end if;
  if m.monthly_limit is not null and public.company_spent(c.id, m.email, mon) + coalesce(new.fare, 0) > m.monthly_limit
    then raise exception 'Se supera tu límite mensual'; end if;
  return new;
end $$;
drop trigger if exists booking_company_guard on public.bookings;
create trigger booking_company_guard before insert on public.bookings
  for each row execute function public.check_company_booking();

-- Seguridad de reservas web: se permite 'Factura mensual (empresa)' en reservas de empresa
create or replace function public.check_booking_insert()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  digits text := right(regexp_replace(coalesce(new.phone, ''), '\D', '', 'g'), 9);
  mail   text := lower(trim(coalesce(new.email, '')));
  n int;
begin
  if public.is_admin() then
    return new;
  end if;

  if new.source is distinct from 'web' then
    raise exception 'Origen de reserva no permitido';
  end if;
  if coalesce(new.comments, '') ilike '%precio negociado%' then
    raise exception 'Texto no permitido en comentarios';
  end if;
  new.webpay_token := null; new.paid_at := null; new.paid_amount := null; new.webpay_auth := null; new.webpay_card := null;
  if new.payment is not null and new.payment not in ('Efectivo', 'Tarjeta a bordo', 'Webpay (pendiente)')
     and not (new.company_id is not null and new.payment = 'Factura mensual (empresa)') then
    raise exception 'Forma de pago no permitida';
  end if;
  if new.fare is not null and new.fare < 15000 then
    raise exception 'Valor fuera de rango';
  end if;

  if public.is_tester() then
    return new;
  end if;

  select count(*) into n from public.bookings
   where created_at > now() - interval '60 minutes'
     and ((length(digits) >= 8 and right(regexp_replace(coalesce(phone, ''), '\D', '', 'g'), 9) = digits)
          or (mail <> '' and lower(trim(coalesce(email, ''))) = mail));
  if n >= 6 then
    raise exception 'Demasiadas reservas seguidas, escríbenos por WhatsApp';
  end if;

  select count(*) into n from public.bookings
   where created_at > now() - interval '10 minutes' and source = 'web';
  if n >= 40 then
    raise exception 'Demasiadas reservas seguidas, escríbenos por WhatsApp';
  end if;

  return new;
end $$;
