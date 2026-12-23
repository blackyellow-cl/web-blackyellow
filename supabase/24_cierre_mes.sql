-- 24) Registro del cierre de mes: qué informe de comisiones se envió a cada conductor
create table if not exists public.month_closures (
  month text not null,
  driver_id uuid not null references public.drivers(id) on delete cascade,
  trips int, total int, commission int,
  emailed boolean not null default false,
  sent_at timestamptz not null default now(),
  primary key (month, driver_id)
);
alter table public.month_closures enable row level security;
drop policy if exists "admin ve cierres" on public.month_closures;
create policy "admin ve cierres" on public.month_closures for select to authenticated using (public.is_admin());
grant select on public.month_closures to authenticated;
