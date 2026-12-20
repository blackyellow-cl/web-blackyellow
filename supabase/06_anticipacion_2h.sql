drop policy if exists "enviar reserva" on public.bookings;
create policy "enviar reserva" on public.bookings for insert to anon, authenticated
  with check (status = 'pendiente' and driver_id is null and admin_notified = false and client_notified = false
              and (user_id is null or user_id = auth.uid())
              and (trip_date + trip_time::time) >= (now() at time zone 'America/Santiago') + interval '110 minutes');
