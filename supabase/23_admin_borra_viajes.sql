-- 23) Los administradores pueden eliminar viajes desde la ficha del conductor
--     (la valoración y el chat del viaje se borran con él).
drop policy if exists "admin borra reservas" on public.bookings;
create policy "admin borra reservas" on public.bookings for delete to authenticated using (public.is_admin());
grant delete on public.bookings to authenticated;
