-- 25) Número de móvil de cada conductor (Móvil 25, Móvil 40…): único por conductor
alter table public.drivers add column if not exists mobile integer check (mobile is null or mobile > 0);
create unique index if not exists drivers_mobile_idx on public.drivers (mobile) where mobile is not null;
