-- Black & Yellow · Sistema de reservas (parte 1)
-- Pegar completo en Supabase → SQL Editor → New query → Run

create extension if not exists pgcrypto;

-- Conductores
create table if not exists public.drivers (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  name text not null,
  phone text not null,
  vehicle text,
  plate text,
  active boolean not null default true
);

-- Reservas
create table if not exists public.bookings (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  status text not null default 'pendiente'
    check (status in ('pendiente','confirmada','realizada','cancelada')),
  service text not null,
  vehicle text not null,
  direction text,
  flight text,
  origin text not null,
  destination text not null,
  trip_date date not null,
  trip_time text not null,
  pax int not null check (pax between 1 and 60),
  bags int not null check (bags between 0 and 60),
  name text not null,
  phone text not null,
  email text not null,
  comments text,
  fare int,
  commune text,
  lang text default 'es',
  driver_id uuid references public.drivers(id) on delete set null,
  admin_notified boolean not null default false,
  client_notified boolean not null default false,
  user_id uuid references auth.users(id) on delete set null
);
create index if not exists bookings_date_idx on public.bookings (trip_date, trip_time);

-- Administradores (se agregan a mano, ver al final)
create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as
$$ select exists (select 1 from public.admins where user_id = auth.uid()) $$;

alter table public.drivers  enable row level security;
alter table public.bookings enable row level security;
alter table public.admins   enable row level security;

-- Cualquiera puede ENVIAR una reserva nueva (solo pendiente, sin conductor)
drop policy if exists "enviar reserva" on public.bookings;
create policy "enviar reserva" on public.bookings for insert to anon, authenticated
  with check (status = 'pendiente' and driver_id is null and admin_notified = false and client_notified = false
              and (user_id is null or user_id = auth.uid()));

-- Administradores ven y editan todas las reservas
drop policy if exists "admin ve reservas" on public.bookings;
create policy "admin ve reservas" on public.bookings for select to authenticated using (public.is_admin());
drop policy if exists "admin edita reservas" on public.bookings;
create policy "admin edita reservas" on public.bookings for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- Clientes con cuenta ven solo sus reservas (para la parte 3)
drop policy if exists "cliente ve sus reservas" on public.bookings;
create policy "cliente ve sus reservas" on public.bookings for select to authenticated using (user_id = auth.uid());

-- Conductores: solo administradores
drop policy if exists "admin conductores" on public.drivers;
create policy "admin conductores" on public.drivers for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- Admins: cada uno puede ver si es admin
drop policy if exists "ver admin propio" on public.admins;
create policy "ver admin propio" on public.admins for select to authenticated using (user_id = auth.uid());

grant insert on public.bookings to anon, authenticated;
grant select, update on public.bookings to authenticated;
grant select, insert, update, delete on public.drivers to authenticated;
grant select on public.admins to authenticated;
grant execute on function public.is_admin() to anon, authenticated;
