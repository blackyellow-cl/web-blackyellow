alter table public.drivers  add column if not exists email text;
alter table public.bookings add column if not exists payment text;
alter table public.bookings drop constraint if exists bookings_payment_check;
alter table public.bookings add constraint bookings_payment_check check (payment is null or payment in ('Efectivo','Tarjeta a bordo'));
