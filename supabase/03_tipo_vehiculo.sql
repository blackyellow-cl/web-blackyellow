alter table public.drivers add column if not exists vehicle_type text not null default 'Sedán';
alter table public.drivers drop constraint if exists drivers_vehicle_type_check;
alter table public.drivers add constraint drivers_vehicle_type_check check (vehicle_type in ('Sedán','Van'));
