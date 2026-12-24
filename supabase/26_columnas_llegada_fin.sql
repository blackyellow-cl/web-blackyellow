-- 26) Columnas de llegada y fin de viaje (de SQL 17 y 19) que faltaban en la base: sin ellas falla "Voy en camino", "Llegué" y "Finalicé".
alter table public.bookings add column if not exists pickup_lat double precision;
alter table public.bookings add column if not exists pickup_lng double precision;
alter table public.bookings add column if not exists arrive_dist_m integer;
alter table public.bookings add column if not exists arrive_at timestamptz;
alter table public.bookings add column if not exists arrive_ok boolean;
alter table public.bookings add column if not exists end_dist_m integer;
alter table public.bookings add column if not exists end_at timestamptz;
alter table public.bookings add column if not exists end_ok boolean;
