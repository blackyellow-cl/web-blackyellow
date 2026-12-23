-- Black & Yellow · Seguridad de reservas web
-- Copia y pega TODO este archivo en Supabase → SQL Editor → Run.
-- Aplica solo a reservas que crean clientes o visitantes; los administradores no tienen límites.
--  1. Máximo 6 reservas por hora con el mismo teléfono o correo (una ida con retorno cuenta 2).
--  2. Máximo 40 reservas web en 10 minutos en total (freno contra bots).
--  3. Un valor informado nunca puede ser menor a $15.000.
--  4. Una reserva web no puede marcarse como "WhatsApp" ni como "Precio negociado".
--  5. Desde la web solo se puede elegir Efectivo, Tarjeta a bordo o pagar con Webpay
--     ("Paga B&Y" lo marca el equipo; "Pago online" solo lo marca Transbank al confirmar el pago).
--  Además agrega las columnas del pago online con Webpay.

alter table public.bookings add column if not exists webpay_token text;
alter table public.bookings add column if not exists paid_at timestamptz;
alter table public.bookings add column if not exists paid_amount integer;
alter table public.bookings add column if not exists webpay_auth text;
alter table public.bookings add column if not exists webpay_card text;
create index if not exists bookings_webpay_token_idx on public.bookings (webpay_token);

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

drop trigger if exists booking_insert_guard on public.bookings;
create trigger booking_insert_guard before insert on public.bookings
  for each row execute function public.check_booking_insert();

create index if not exists bookings_created_at_idx on public.bookings (created_at desc);
