-- 34) Protocolos del servicio: la Torre de Control los edita en el panel y los conductores los leen en la app.
--     Cuando un protocolo cambia, el conductor debe volver a marcar "Leído y entendido".
--     Pegar cada parte por separado en el editor SQL de Supabase.

-- ===== Parte 1: tablas =====
create table if not exists public.protocols (
  id uuid primary key default gen_random_uuid(),
  ord int not null default 100,
  icon text,
  title text not null check (char_length(title) <= 120),
  body text not null default '' check (char_length(body) <= 20000),
  active boolean not null default true,
  updated_at timestamptz not null default now()
);
create table if not exists public.protocol_acks (
  driver_id uuid not null references public.drivers(id) on delete cascade,
  protocol_id uuid not null references public.protocols(id) on delete cascade,
  acked_at timestamptz not null default now(),
  primary key (driver_id, protocol_id)
);
alter table public.protocols enable row level security;
alter table public.protocol_acks enable row level security;
revoke all on public.protocols, public.protocol_acks from anon;
grant select, insert, update, delete on public.protocols to authenticated;
grant select on public.protocol_acks to authenticated;
drop policy if exists "leen protocolos" on public.protocols;
create policy "leen protocolos" on public.protocols for select to authenticated using (public.is_admin() or (active and public.my_driver_id() is not null));
drop policy if exists "admin edita protocolos" on public.protocols;
create policy "admin edita protocolos" on public.protocols for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "admin ve lecturas" on public.protocol_acks;
create policy "admin ve lecturas" on public.protocol_acks for select to authenticated using (public.is_admin());
create or replace function public.protocols_touch() returns trigger language plpgsql as $$
begin
  if new.title is distinct from old.title or new.body is distinct from old.body then new.updated_at := now(); end if;
  return new;
end $$;
drop trigger if exists protocols_touch on public.protocols;
create trigger protocols_touch before update on public.protocols for each row execute function public.protocols_touch();

-- ===== Parte 2: el conductor lee y confirma =====
create or replace function public.driver_protocols()
returns table(id uuid, ord int, icon text, title text, body text, updated_at timestamptz, acked boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.ord, p.icon, p.title, p.body, p.updated_at,
         exists (select 1 from public.protocol_acks a where a.protocol_id = p.id and a.driver_id = public.my_driver_id() and a.acked_at >= p.updated_at)
  from public.protocols p
  where p.active and public.my_driver_id() is not null
  order by p.ord, p.title
$$;
create or replace function public.driver_protocol_ack(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare did uuid := public.my_driver_id();
begin
  if did is null then raise exception 'Tu cuenta de conductor no está activa'; end if;
  insert into public.protocol_acks (driver_id, protocol_id, acked_at) values (did, p_id, now())
  on conflict (driver_id, protocol_id) do update set acked_at = now();
end $$;
revoke all on function public.driver_protocols() from public;
revoke all on function public.driver_protocol_ack(uuid) from public;
grant execute on function public.driver_protocols() to authenticated;
grant execute on function public.driver_protocol_ack(uuid) to authenticated;

-- ===== Parte 3: primer borrador (1 de 2) =====
insert into public.protocols (ord, icon, title, body)
select v.ord, v.icon, v.title, v.body from (values
 (10, '🤝', 'Presentación y trato',
  E'- Vehículo limpio por dentro y por fuera, sin olores, antes de cada servicio.\n- Presentación personal ordenada.\n- Saluda al pasajero por su nombre y preséntate como conductor de Black & Yellow.\n- Ayuda con el equipaje al subir y al bajar.\n- Trato amable y respetuoso en todo momento. No discutas con el pasajero: si hay un problema, avisa a la Torre de Control.\n- Música y temperatura a gusto del pasajero.'),
 (20, '⏰', 'Puntualidad y llegada',
  E'- **Entra en servicio** en la app al menos 20 minutos antes de tu viaje.\n- Marca **En camino** cuando salgas hacia el punto de retiro.\n- Puedes marcar **Llegué** como máximo 10 minutos antes de la hora del servicio.\n- Desde el 5 de enero de 2027 debes estar en la ubicación de retiro para marcar tu llegada.\n- Si vas a llegar tarde, avisa de inmediato a la Torre de Control.'),
 (30, '✈️', 'Retiros en el aeropuerto (SCL)',
  E'- Punto de encuentro: **Expreso 1**.\n- Vuelos nacionales: **Puerta 3**. Vuelos internacionales: **Puerta 5**.\n- Revisa el estado del vuelo en la app antes de ir.\n- La espera de cortesía es de 30 minutos desde el aterrizaje del vuelo, siempre que no haya contacto con el pasajero.'),
 (40, '⏳', 'Espera de cortesía y pasajero que no se presenta',
  E'- Retiros en la ciudad: **15 minutos** de espera, contados desde la hora de la reserva (no desde que llegas).\n- Retiros en el aeropuerto: **30 minutos** desde el aterrizaje, si no hay contacto con el pasajero.\n- Cumplida la espera y sin contacto, marca **Pasajero no se presentó** en la app.\n- Si el viaje era **Paga B&Y**, se te paga completo. Si el pago era a bordo (efectivo o tarjeta), no hay pago.')
) as v(ord, icon, title, body)
where not exists (select 1 from public.protocols p where p.title = v.title);

-- ===== Parte 4: primer borrador (2 de 2) =====
insert into public.protocols (ord, icon, title, body)
select v.ord, v.icon, v.title, v.body from (values
 (50, '💳', 'Pagos y comisión',
  E'- **Efectivo o tarjeta a bordo:** cobras al pasajero el valor acordado, sin recargos.\n- **Paga B&Y:** el pasajero ya pagó. **No le cobres.** Se te paga en la liquidación semanal (lunes a domingo).\n- La comisión de Black & Yellow es del 13% del total de cada viaje y se descuenta a fin de mes.\n- El precio acordado no cambia: sin recargos por tráfico, desvíos ni peajes.'),
 (60, '📱', 'Uso de la app',
  E'- Las reservas disponibles se aceptan desde la app: la toma el primero que la acepta.\n- La app revisa que alcances a llegar: necesitas 30 minutos de margen después de tu servicio anterior.\n- Puedes devolver un servicio hasta **3 horas antes**. Después, avisa a la Torre de Control.\n- Desde el 4 de enero de 2027 los viajes se deben finalizar en el destino.\n- Mantén tus documentos al día en **Mis documentos**: con la licencia o la cédula vencida no puedes aceptar reservas.'),
 (70, '🧳', 'Capacidad y equipaje',
  E'- Sedán: máximo 4 pasajeros. Van: máximo 7 pasajeros.\n- Con el vehículo completo no se lleva equipaje extra.\n- Si el equipaje no cabe, avisa a la Torre de Control antes de iniciar el viaje.'),
 (80, '🚨', 'Imprevistos y emergencias',
  E'- **Si confirmamos, llegamos:** un servicio aceptado no se cancela.\n- Ante cualquier imprevisto (pana, accidente, atraso, problema con el pasajero), avisa de inmediato a la Torre de Control por WhatsApp: **+56 9 5016 0664**.\n- En una emergencia, primero llama al 131 (ambulancia), 132 (bomberos) o 133 (Carabineros).')
) as v(ord, icon, title, body)
where not exists (select 1 from public.protocols p where p.title = v.title);
