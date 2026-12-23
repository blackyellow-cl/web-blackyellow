-- 25) Número de móvil de cada conductor (Móvil 25, Móvil 40…).
--     Único entre los conductores ACTIVOS: si un conductor se va, se desactiva (su historial queda)
--     y su número se puede asignar a un conductor nuevo.
alter table public.drivers add column if not exists mobile integer check (mobile is null or mobile > 0);
drop index if exists public.drivers_mobile_idx;
create unique index if not exists drivers_mobile_active_idx on public.drivers (mobile) where mobile is not null and active;
