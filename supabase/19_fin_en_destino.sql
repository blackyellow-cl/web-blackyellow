-- 19) Desde el 4 de enero de 2027 el conductor debe estar en el destino para finalizar el viaje.
-- Radio permitido: 300 m en la ciudad, 3 km en el aeropuerto.
alter table public.bookings add column if not exists end_dist_m integer;
alter table public.bookings add column if not exists end_at timestamptz;
alter table public.bookings add column if not exists end_ok boolean;

create or replace function public.driver_end_check(p_id uuid, p_dlat double precision, p_dlng double precision,
  p_lat double precision, p_lng double precision, p_acc double precision default 0)
returns jsonb language plpgsql security definer set search_path = public as $$
declare b public.bookings; air boolean; radius int; dist numeric; ok boolean; enforce boolean;
begin
  select * into b from public.bookings where id = p_id and driver_id = public.my_driver_id() for update;
  if not found then raise exception 'Servicio no encontrado'; end if;
  if b.status <> 'confirmada' then raise exception 'Este servicio ya no está activo'; end if;
  if p_lat is null or p_lng is null or p_dlat is null or p_dlng is null then raise exception 'Ubicación no disponible'; end if;
  air := coalesce(b.destination, '') ilike 'Aeropuerto SCL%';
  radius := case when air then 3000 else 300 end;
  dist := 2 * 6371000 * asin(sqrt(power(sin(radians(p_lat - p_dlat) / 2), 2)
          + cos(radians(p_dlat)) * cos(radians(p_lat)) * power(sin(radians(p_lng - p_dlng) / 2), 2)));
  ok := dist - least(coalesce(p_acc, 0), 150) <= radius;
  enforce := now() >= timestamptz '2027-01-04 00:00:00 America/Santiago';
  update public.bookings set end_dist_m = round(dist), end_at = now(), end_ok = ok where id = p_id;
  return jsonb_build_object('dist', round(dist), 'radius', radius, 'ok', ok, 'enforce', enforce);
end $$;
revoke all on function public.driver_end_check(uuid, double precision, double precision, double precision, double precision, double precision) from public;
grant execute on function public.driver_end_check(uuid, double precision, double precision, double precision, double precision, double precision) to authenticated;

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
    elsif greatest(sat, case when td is not null and tt ~ '^\d{1,2}:\d{2}' then (td + tt::time) at time zone 'America/Santiago' else sat end) > now() - interval '15 minutes'
      then raise exception 'Aún no se cumple la espera de cortesía'; end if;
    update public.bookings
       set trip_state = 'no_show', state_at = now(), status = 'cancelada', driver_lat = null, driver_lng = null,
           comments = concat_ws(E'\n', nullif(comments, ''), 'Pasajero no se presentó (marcado por el conductor ' || to_char(now() at time zone 'America/Santiago', 'DD-MM HH24:MI') || ')')
     where id = p_id;
    return 'no_show';
  end if;
  if array_position(ord, p_state) is null then raise exception 'Estado no válido'; end if;
  -- Llegué / Iniciar / Finalizar: recién desde 10 minutos antes de la hora del servicio (hora de retiro o de llegada del vuelo)
  if p_state in ('llegue', 'en_viaje', 'finalizado') and td is not null and tt ~ '^\d{1,2}:\d{2}'
     and now() < ((td + tt::time) at time zone 'America/Santiago') - interval '10 minutes' then
    raise exception 'Aún es muy temprano: podrás marcar tu llegada desde 10 minutos antes de la hora del servicio';
  end if;
  -- Desde el 5 de enero de 2027: para marcar "Llegué" el conductor debe estar en el punto de retiro (verificado en los últimos 5 minutos)
  if p_state = 'llegue' and cur is distinct from 'llegue' and now() >= timestamptz '2027-01-05 00:00:00 America/Santiago'
     and not exists (select 1 from public.bookings x where x.id = p_id and x.arrive_ok and x.arrive_at > now() - interval '5 minutes') then
    raise exception 'Debes estar en el punto de retiro para marcar tu llegada';
  end if;
  -- Desde el 4 de enero de 2027: para finalizar el viaje el conductor debe estar en el destino (verificado en los últimos 5 minutos)
  if p_state = 'finalizado' and cur is distinct from 'finalizado' and now() >= timestamptz '2027-01-04 00:00:00 America/Santiago'
     and not exists (select 1 from public.bookings x where x.id = p_id and x.end_ok and x.end_at > now() - interval '5 minutes') then
    raise exception 'Debes estar en el destino para finalizar el viaje';
  end if;
  if coalesce(array_position(ord, cur), 0) >= array_position(ord, p_state) then return cur; end if;
  update public.bookings
     set trip_state = p_state, state_at = now(), accepted_at = coalesce(accepted_at, now()),
         status = case when p_state = 'finalizado' then 'realizada' else status end,
         driver_lat = case when p_state = 'finalizado' then null else driver_lat end,
         driver_lng = case when p_state = 'finalizado' then null else driver_lng end
   where id = p_id;
  return p_state;
end $$;
