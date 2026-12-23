-- 15) El cliente cancela su reserva desde la web (Mi viaje o Mi cuenta)
-- Regla: hasta 2 horas antes con reembolso total de lo pagado a Black & Yellow (web/transferencia);
-- con menos de 2 horas no hay reembolso. No se puede cancelar si el conductor ya va en camino.
alter table public.bookings add column if not exists cancel_mail_sent boolean not null default false;

create or replace function public.client_cancel_booking(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare b public.bookings; start timestamptz; hrs numeric; prepaid boolean; refund boolean; note text;
begin
  if p_id is null then raise exception 'Reserva no encontrada'; end if;
  select * into b from public.bookings where id = p_id for update;
  if not found then raise exception 'Reserva no encontrada'; end if;
  if b.status not in ('pendiente', 'confirmada') then raise exception 'Esta reserva ya no se puede cancelar'; end if;
  if b.trip_state is not null then raise exception 'Tu conductor ya va en camino'; end if;
  if b.trip_time ~ '^\d{1,2}:\d{2}' then start := (b.trip_date + b.trip_time::time) at time zone 'America/Santiago';
  else start := (b.trip_date + time '00:00') at time zone 'America/Santiago'; end if;
  if start < now() then raise exception 'La hora del servicio ya pasó'; end if;
  hrs := extract(epoch from (start - now())) / 3600;
  prepaid := coalesce(b.payment, '') ~* '(online|webpay\)|transferencia|paga b&y)' or b.paid_at is not null;
  refund := prepaid and hrs >= 2;
  note := 'Cancelada por el cliente desde la web con ' || case when hrs >= 1 then floor(hrs)::text || ' h' else floor(hrs * 60)::text || ' min' end || ' de anticipación'
    || case when not prepaid then '.' when refund then ': corresponde reembolso total.' else ': menos de 2 h, no corresponde reembolso.' end;
  update public.bookings set status = 'cancelada', comments = concat_ws(E'\n', nullif(comments, ''), note) where id = p_id;
  return jsonb_build_object('id', p_id, 'prepaid', prepaid, 'refund', refund, 'hours', round(hrs, 1));
end $$;
revoke all on function public.client_cancel_booking(uuid) from public, anon, authenticated;

-- Desde "Mi viaje" (N° de reserva + últimos 4 dígitos del teléfono)
create or replace function public.trip_cancel(p_ref text, p_last4 text)
returns jsonb language sql security definer set search_path = public as $$
  select public.client_cancel_booking(public.trip_booking(p_ref, p_last4))
$$;
revoke all on function public.trip_cancel(text, text) from public;
grant execute on function public.trip_cancel(text, text) to anon, authenticated;

-- Desde "Mi cuenta" (cliente con sesión iniciada)
create or replace function public.my_cancel(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or not exists (select 1 from public.bookings b where b.id = p_id and (b.user_id = auth.uid() or lower(b.email) = public.my_email()))
    then raise exception 'Reserva no encontrada'; end if;
  return public.client_cancel_booking(p_id);
end $$;
revoke all on function public.my_cancel(uuid) from public;
grant execute on function public.my_cancel(uuid) to authenticated;
