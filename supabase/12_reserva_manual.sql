-- Black & Yellow · Reservas cargadas a mano desde el panel (WhatsApp, teléfono)
alter table public.bookings add column if not exists source text not null default 'web';
drop policy if exists "admin crea reservas" on public.bookings;
create policy "admin crea reservas" on public.bookings for insert to authenticated with check (public.is_admin());
