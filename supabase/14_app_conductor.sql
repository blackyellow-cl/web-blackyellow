-- Black & Yellow · App del conductor
-- Copia y pega TODO este archivo en Supabase → SQL Editor → Run (después del 13).
-- El conductor entra con el MISMO correo que tiene en su ficha del panel (pestaña Conductores),
-- una vez confirmado ese correo. Solo ve y cambia sus propios servicios.

alter table public.bookings add column if not exists trip_state text;      -- en_camino | llegue | en_viaje | finalizado
alter table public.bookings add column if not exists state_at timestamptz;
alter table public.bookings add column if not exists accepted_at timestamptz;
alter table public.bookings add column if not exists driver_lat double precision;
alter table public.bookings add column if not exists driver_lng double precision;
alter table public.bookings add column if not exists driver_loc_at timestamptz;
alter table public.bookings add column if not exists enroute_sent boolean not null default false;

-- ¿Qué conductor es el usuario conectado? (correo confirmado e igual al de su ficha, conductor activo)
create or replace function public.my_driver_id()
returns uuid language sql stable security definer set search_path = public, auth as $$
  select d.id from public.drivers d
  join auth.users u on lower(u.email) = lower(d.email)
  where u.id = auth.uid() and u.email_confirmed_at is not null and d.active
  limit 1
$$;

create or replace function public.driver_me()
returns table(id uuid, name text, phone text, vehicle text, plate text, vehicle_type text)
language sql stable security definer set search_path = public as $$
  select d.id, d.name, d.phone, d.vehicle, d.plate, d.vehicle_type from public.drivers d where d.id = public.my_driver_id()
$$;

-- Servicios del conductor: desde ayer en adelante, más los realizados de los últimos 7 días
alter table public.bookings add column if not exists landed_at timestamptz;
drop function if exists public.driver_trips();
create or replace function public.driver_trips()
returns table(id uuid, status text, service text, vehicle text, direction text, flight text, origin text, destination text,
  trip_date date, trip_time text, pax int, bags int, name text, phone text, payment text, fare int, comments text,
  trip_state text, accepted_at timestamptz, state_at timestamptz, lang text, landed_at timestamptz)
language sql stable security definer set search_path = public as $$
  select b.id, b.status, b.service, b.vehicle, b.direction, b.flight, b.origin, b.destination,
    b.trip_date, b.trip_time, b.pax, b.bags, b.name, b.phone, b.payment, b.fare, b.comments,
    b.trip_state, b.accepted_at, b.state_at, coalesce(b.lang, 'es'), b.landed_at
  from public.bookings b
  where b.driver_id = public.my_driver_id() and public.my_driver_id() is not null
    and b.status in ('confirmada', 'realizada')
    and b.trip_date >= (now() at time zone 'America/Santiago')::date - case when b.status = 'realizada' then 7 else 1 end
  order by b.trip_date, b.trip_time
  limit 200
$$;

create or replace function public.driver_accept(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.bookings set accepted_at = coalesce(accepted_at, now())
   where id = p_id and driver_id = public.my_driver_id() and status = 'confirmada';
  if not found then raise exception 'Servicio no encontrado'; end if;
end $$;

-- Avanza el estado en orden: en_camino → llegue → en_viaje → finalizado (finalizado marca la reserva como realizada)
create or replace function public.driver_state(p_id uuid, p_state text)
returns text language plpgsql security definer set search_path = public as $$
declare cur text; st text; sat timestamptz; lat timestamptz; air boolean; td date; tt text; ord text[] := array['en_camino', 'llegue', 'en_viaje', 'finalizado'];
begin
  select trip_state, status, state_at, landed_at, (service = 'Aeropuerto' and direction ilike '%desde%'), trip_date, trip_time into cur, st, sat, lat, air, td, tt
    from public.bookings where id = p_id and driver_id = public.my_driver_id() for update;
  if not found then raise exception 'Servicio no encontrado'; end if;
  if st <> 'confirmada' then raise exception 'Este servicio ya no está activo'; end if;
  -- Pasajero no se presentó, solo desde "Llegué":
  --   ciudad: cumplidos 15 minutos desde la llegada del conductor
  --   aeropuerto: cumplidos 30 minutos desde el aterrizaje y sin mensajes del pasajero desde entonces
  if p_state = 'no_show' then
    if cur is distinct from 'llegue' then raise exception 'Aún no se cumple la espera de cortesía'; end if;
    if air then
      -- Sin hora de aterrizaje respaldada: se usa la hora de llegada que indicó el cliente al reservar
      if lat is null and td is not null and tt ~ '^\d{1,2}:\d{2}' then lat := (td + tt::time) at time zone 'America/Santiago'; end if;
      if lat is null or lat > now() - interval '30 minutes' then raise exception 'Aún no se cumple la espera de cortesía (30 minutos desde el aterrizaje)'; end if;
      if exists (select 1 from public.trip_messages m where m.booking_id = p_id and m.sender = 'pasajero' and m.created_at >= lat)
        then raise exception 'El pasajero se comunicó después del aterrizaje: coordina con la Torre de Control'; end if;
    elsif sat > now() - interval '15 minutes' then raise exception 'Aún no se cumple la espera de cortesía'; end if;
    update public.bookings
       set trip_state = 'no_show', state_at = now(), status = 'cancelada', driver_lat = null, driver_lng = null,
           comments = concat_ws(E'\n', nullif(comments, ''), 'Pasajero no se presentó (marcado por el conductor ' || to_char(now() at time zone 'America/Santiago', 'DD-MM HH24:MI') || ')')
     where id = p_id;
    return 'no_show';
  end if;
  if array_position(ord, p_state) is null then raise exception 'Estado no válido'; end if;
  if coalesce(array_position(ord, cur), 0) >= array_position(ord, p_state) then return cur; end if;
  update public.bookings
     set trip_state = p_state, state_at = now(), accepted_at = coalesce(accepted_at, now()),
         status = case when p_state = 'finalizado' then 'realizada' else status end,
         driver_lat = case when p_state = 'finalizado' then null else driver_lat end,
         driver_lng = case when p_state = 'finalizado' then null else driver_lng end
   where id = p_id;
  return p_state;
end $$;

-- Retiro en el aeropuerto: el conductor marca que el vuelo aterrizó (inicia los 30 minutos de cortesía).
-- Cuando se conecte la API de vuelos, landed_at se llenará automáticamente con la hora real de aterrizaje.
create or replace function public.driver_landed(p_id uuid)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare r timestamptz;
begin
  update public.bookings set landed_at = coalesce(landed_at, now())
   where id = p_id and driver_id = public.my_driver_id() and status = 'confirmada'
     and service = 'Aeropuerto' and direction ilike '%desde%' and trip_state in ('en_camino', 'llegue')
  returning landed_at into r;
  if r is null then raise exception 'No se pudo registrar el aterrizaje'; end if;
  return r;
end $$;
revoke all on function public.driver_landed(uuid) from public;
grant execute on function public.driver_landed(uuid) to authenticated;

-- Ubicación en vivo: solo mientras el servicio está en curso
create or replace function public.driver_loc(p_id uuid, p_lat double precision, p_lng double precision)
returns void language sql security definer set search_path = public as $$
  update public.bookings set driver_lat = p_lat, driver_lng = p_lng, driver_loc_at = now()
   where id = p_id and driver_id = public.my_driver_id() and status = 'confirmada'
     and trip_state in ('en_camino', 'llegue', 'en_viaje')
     and p_lat between -60 and -15 and p_lng between -80 and -60
$$;

revoke all on function public.my_driver_id() from public;
revoke all on function public.driver_me() from public;
revoke all on function public.driver_trips() from public;
revoke all on function public.driver_accept(uuid) from public;
revoke all on function public.driver_state(uuid, text) from public;
revoke all on function public.driver_loc(uuid, double precision, double precision) from public;
grant execute on function public.my_driver_id() to authenticated;
grant execute on function public.driver_me() to authenticated;
grant execute on function public.driver_trips() to authenticated;
grant execute on function public.driver_accept(uuid) to authenticated;
grant execute on function public.driver_state(uuid, text) to authenticated;
grant execute on function public.driver_loc(uuid, double precision, double precision) to authenticated;

-- "Mi viaje": el cliente ve también el estado y la ubicación del auto (solo mientras el viaje está en curso)
drop function if exists public.trip_lookup(text, text);
create function public.trip_lookup(p_ref text, p_last4 text)
returns table(ref text, status text, service text, vehicle text, direction text, flight text, origin text, destination text,
  trip_date date, trip_time text, pax int, payment text, fare int, name text, lang text,
  driver_name text, driver_phone text, driver_vehicle text, driver_plate text,
  trip_state text, driver_lat double precision, driver_lng double precision, driver_loc_at timestamptz)
language sql stable security definer set search_path = public as $$
  select upper(left(b.id::text, 8)), b.status, b.service, b.vehicle, b.direction, b.flight, b.origin, b.destination,
    b.trip_date, b.trip_time, b.pax, b.payment, b.fare, split_part(b.name, ' ', 1), coalesce(b.lang, 'es'),
    case when b.status = 'confirmada' then d.name end,
    case when b.status = 'confirmada' then d.phone end,
    case when b.status = 'confirmada' then d.vehicle end,
    case when b.status = 'confirmada' then d.plate end,
    b.trip_state,
    case when b.status = 'confirmada' and b.trip_state in ('en_camino', 'llegue', 'en_viaje') then b.driver_lat end,
    case when b.status = 'confirmada' and b.trip_state in ('en_camino', 'llegue', 'en_viaje') then b.driver_lng end,
    case when b.status = 'confirmada' and b.trip_state in ('en_camino', 'llegue', 'en_viaje') then b.driver_loc_at end
  from public.bookings b left join public.drivers d on d.id = b.driver_id
  where length(coalesce(p_ref, '')) = 8 and length(coalesce(p_last4, '')) = 4
    and upper(left(b.id::text, 8)) = upper(p_ref)
    and right(regexp_replace(b.phone, '\D', '', 'g'), 4) = p_last4
    and b.trip_date >= (now() at time zone 'America/Santiago')::date - 3
  limit 1
$$;
revoke all on function public.trip_lookup(text, text) from public;
grant execute on function public.trip_lookup(text, text) to anon, authenticated;

-- ===== Chat conductor ↔ pasajero (activo mientras el servicio está en curso) =====
create table if not exists public.trip_messages (
  id bigint generated always as identity primary key,
  booking_id uuid not null references public.bookings(id) on delete cascade,
  sender text not null check (sender in ('conductor', 'pasajero')),
  body text not null check (length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create index if not exists trip_messages_booking_idx on public.trip_messages (booking_id, id);
alter table public.trip_messages enable row level security;
drop policy if exists "admin lee chats" on public.trip_messages;
create policy "admin lee chats" on public.trip_messages for select using (public.is_admin());
alter table public.bookings add column if not exists msg_mail_at timestamptz;

create or replace function public.chat_open(b public.bookings)
returns boolean language sql immutable as $$
  select b.status = 'confirmada' and b.trip_state in ('en_camino', 'llegue', 'en_viaje')
$$;

-- Conductor
create or replace function public.driver_msgs(p_id uuid, p_after bigint default 0)
returns table(id bigint, sender text, body text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select m.id, m.sender, m.body, m.created_at from public.trip_messages m
  join public.bookings b on b.id = m.booking_id
  where b.id = p_id and b.driver_id = public.my_driver_id() and m.id > coalesce(p_after, 0)
  order by m.id limit 200
$$;
create or replace function public.driver_send(p_id uuid, p_body text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id = p_id and driver_id = public.my_driver_id();
  if not found or not public.chat_open(b) then raise exception 'El chat no está activo'; end if;
  if (select count(*) from public.trip_messages where booking_id = p_id and sender = 'conductor' and created_at > now() - interval '10 minutes') >= 30
    then raise exception 'Demasiados mensajes'; end if;
  insert into public.trip_messages(booking_id, sender, body) values (p_id, 'conductor', left(trim(p_body), 500));
end $$;

-- Pasajero (con N° de reserva + últimos 4 dígitos, igual que "Mi viaje")
create or replace function public.trip_booking(p_ref text, p_last4 text)
returns uuid language sql stable security definer set search_path = public as $$
  select b.id from public.bookings b
  where length(coalesce(p_ref, '')) = 8 and length(coalesce(p_last4, '')) = 4
    and upper(left(b.id::text, 8)) = upper(p_ref)
    and right(regexp_replace(b.phone, '\D', '', 'g'), 4) = p_last4
    and b.trip_date >= (now() at time zone 'America/Santiago')::date - 3
  limit 1
$$;
create or replace function public.trip_msgs(p_ref text, p_last4 text, p_after bigint default 0)
returns table(id bigint, sender text, body text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select m.id, m.sender, m.body, m.created_at from public.trip_messages m
  where m.booking_id = public.trip_booking(p_ref, p_last4) and m.id > coalesce(p_after, 0)
  order by m.id limit 200
$$;
create or replace function public.trip_send(p_ref text, p_last4 text, p_body text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id = public.trip_booking(p_ref, p_last4);
  if not found or not public.chat_open(b) then raise exception 'El chat no está activo'; end if;
  if (select count(*) from public.trip_messages where booking_id = b.id and sender = 'pasajero' and created_at > now() - interval '10 minutes') >= 30
    then raise exception 'Demasiados mensajes'; end if;
  insert into public.trip_messages(booking_id, sender, body) values (b.id, 'pasajero', left(trim(p_body), 500));
end $$;

revoke all on function public.trip_booking(text, text) from public;
revoke all on function public.driver_msgs(uuid, bigint) from public;
revoke all on function public.driver_send(uuid, text) from public;
revoke all on function public.trip_msgs(text, text, bigint) from public;
revoke all on function public.trip_send(text, text, text) from public;
grant execute on function public.driver_msgs(uuid, bigint) to authenticated;
grant execute on function public.driver_send(uuid, text) to authenticated;
grant execute on function public.trip_msgs(text, text, bigint) to anon, authenticated;
grant execute on function public.trip_send(text, text, text) to anon, authenticated;
