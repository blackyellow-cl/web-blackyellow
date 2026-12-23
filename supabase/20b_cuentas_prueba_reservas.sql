-- 20b) Las cuentas de prueba no tienen límite de reservas por hora
create or replace function public.check_booking_insert()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  digits text := right(regexp_replace(coalesce(new.phone, ''), '\D', '', 'g'), 9);
  mail   text := lower(trim(coalesce(new.email, '')));
  n int;
begin
  if public.is_admin() then
    return new;
  end if;

  if new.source is distinct from 'web' then
    raise exception 'Origen de reserva no permitido';
  end if;
  if coalesce(new.comments, '') ilike '%precio negociado%' then
    raise exception 'Texto no permitido en comentarios';
  end if;
  new.webpay_token := null; new.paid_at := null; new.paid_amount := null; new.webpay_auth := null; new.webpay_card := null;
  if new.payment is not null and new.payment not in ('Efectivo', 'Tarjeta a bordo', 'Webpay (pendiente)') then
    raise exception 'Forma de pago no permitida';
  end if;
  if new.fare is not null and new.fare < 15000 then
    raise exception 'Valor fuera de rango';
  end if;

  if public.is_tester() then
    return new;
  end if;

  select count(*) into n from public.bookings
   where created_at > now() - interval '60 minutes'
     and ((length(digits) >= 8 and right(regexp_replace(coalesce(phone, ''), '\D', '', 'g'), 9) = digits)
          or (mail <> '' and lower(trim(coalesce(email, ''))) = mail));
  if n >= 6 then
    raise exception 'Demasiadas reservas seguidas, escríbenos por WhatsApp';
  end if;

  select count(*) into n from public.bookings
   where created_at > now() - interval '10 minutes' and source = 'web';
  if n >= 40 then
    raise exception 'Demasiadas reservas seguidas, escríbenos por WhatsApp';
  end if;

  return new;
end $$;


-- Las cuentas de prueba tampoco tienen la anticipación mínima de 2 horas
drop policy if exists "enviar reserva" on public.bookings;
create policy "enviar reserva" on public.bookings for insert to anon, authenticated
  with check (status = 'pendiente' and driver_id is null and admin_notified = false and client_notified = false
              and (user_id is null or user_id = auth.uid())
              and ((trip_date + trip_time::time) >= (now() at time zone 'America/Santiago') + interval '110 minutes' or public.is_tester()));
