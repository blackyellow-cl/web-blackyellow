-- 32) Reservas ofrecidas en la app: el panel "lanza" reservas pendientes y el primer conductor
--     con ese tipo de vehículo que la acepta se queda con ella (como en Cabify).
--     · Prioridad: los conductores con nota bajo 4,8 (con 5 o más valoraciones) la ven 5 minutos después.
--       Mientras no tengan 5 valoraciones, todos tienen prioridad.
--     · El conductor puede devolver un servicio aceptado hasta 3 horas antes: vuelve a Disponibles.
--     · La van ve también las reservas de sedán (menos Taxi punto a punto); el sedán solo las de sedán.
--     · Nunca dos servicios del mismo conductor con menos de 30 minutos entre sus horas de inicio.
--     Pegar cada parte por separado en el editor SQL de Supabase.

-- ===== Parte 1: columnas y prioridad =====
alter table public.bookings add column if not exists offered_at timestamptz;
alter table public.bookings add column if not exists offered_by uuid;
alter table public.bookings add column if not exists est_min int;
create index if not exists bookings_offered_idx on public.bookings (offered_at) where offered_at is not null and driver_id is null;
alter table public.drivers add column if not exists push_token text;
create or replace function public.driver_prio(p_driver uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select count(*) < 5 or avg(r.stars) >= 4.8
  from public.ratings r join public.bookings b on b.id = r.booking_id
  where b.driver_id = p_driver and r.role = 'pasajero' and r.stars is not null
$$;
create or replace function public.driver_fits(d public.drivers, p_vehicle text, p_service text)
returns boolean language sql stable set search_path = public as $$
  with t as (select coalesce(d.vehicle_type, 'Sedán') v union select case when x ->> 't' = 'Van' then 'Van' else 'Sedán' end
             from jsonb_array_elements(coalesce(d.vehicles, '[]'::jsonb)) x)
  select exists (select 1 from t where v = p_vehicle)
      or (p_vehicle = 'Sedán' and coalesce(p_service, '') <> 'Taxi' and exists (select 1 from t where v = 'Van'))
$$;
create or replace function public.driver_push_token(p_token text)
returns void language sql security definer set search_path = public as $$
  update public.drivers set push_token = nullif(p_token, '') where id = public.my_driver_id()
$$;
revoke all on function public.driver_prio(uuid) from public;
grant execute on function public.driver_push_token(text) to authenticated;

-- ===== Parte 2: el panel lanza o retira una reserva =====
create or replace function public.admin_offer(p_id uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare ac record; r public.bookings;
begin
  if not public.is_admin() then raise exception 'Solo administradores'; end if;
  update public.bookings set offered_at = case when p_on then now() else null end, offered_by = case when p_on then auth.uid() else null end
   where id = p_id and status = 'pendiente' and driver_id is null returning * into r;
  if not found then raise exception 'La reserva ya tiene conductor o no está pendiente'; end if;
  ac := public.audit_actor();
  insert into public.audit_log(actor_id, actor_name, actor_role, entity, entity_id, action)
  values (ac.a_id, ac.a_name, ac.a_role, 'reserva', p_id, case when p_on then 'Lanzó la reserva a la app (' || r.vehicle || ')' else 'Retiró la reserva de la app' end);
end $$;
revoke all on function public.admin_offer(uuid, boolean) from public;
grant execute on function public.admin_offer(uuid, boolean) to authenticated;

-- ===== Parte 3: lo que ve el conductor en Disponibles =====
create or replace function public.driver_offers()
returns table(id uuid, service text, vehicle text, direction text, flight text, origin text, destination text,
  trip_date date, trip_time text, pax int, bags int, payment text, fare int, comments text, offered_at timestamptz)
language sql stable security definer set search_path = public as $$
  select b.id, b.service, b.vehicle, b.direction, b.flight, b.origin, b.destination,
    b.trip_date, b.trip_time, b.pax, b.bags, b.payment, b.fare, b.comments, b.offered_at
  from public.bookings b, public.drivers d
  where d.id = public.my_driver_id() and d.active
    and b.offered_at is not null and b.driver_id is null and b.status = 'pendiente'
    and b.trip_date >= (now() at time zone 'America/Santiago')::date
    and (b.offered_at <= now() - interval '5 minutes' or public.driver_prio(d.id))
    and public.driver_fits(d, b.vehicle, b.service)
  order by b.trip_date, b.trip_time
  limit 100
$$;
revoke all on function public.driver_offers() from public;
grant execute on function public.driver_offers() to authenticated;

-- ===== Parte 4: aceptar un servicio =====
drop function if exists public.driver_take(uuid);
create or replace function public.driver_take(p_id uuid, p_est_min int default null)
returns text language plpgsql security definer set search_path = public as $$
declare d public.drivers; b public.bookings; vv text; vp text; x jsonb; t0 timestamp; c record;
begin
  d := (select dr from public.drivers dr where dr.id = public.my_driver_id() and dr.active);
  if d.id is null then raise exception 'Tu cuenta de conductor no está activa'; end if;
  b := (select bk from public.bookings bk where bk.id = p_id);
  if b.id is null or b.driver_id is not null or b.status <> 'pendiente' or b.offered_at is null then return 'tomada'; end if;
  if b.offered_at > now() - interval '5 minutes' and not public.driver_prio(d.id) then return 'espera'; end if;
  if not public.driver_fits(d, b.vehicle, b.service) then raise exception 'Este servicio es para otro tipo de vehículo'; end if;
  if coalesce(d.vehicle_type, 'Sedán') = b.vehicle then vv := d.vehicle; vp := d.plate;
  else
    x := (select e from jsonb_array_elements(coalesce(d.vehicles, '[]'::jsonb)) e where e ->> 't' = b.vehicle limit 1);
    if x is null and coalesce(d.vehicle_type, 'Sedán') = 'Van' then vv := d.vehicle; vp := d.plate;
    elsif x is null then x := (select e from jsonb_array_elements(coalesce(d.vehicles, '[]'::jsonb)) e where e ->> 't' = 'Van' limit 1); end if;
    if x is not null then vv := x ->> 'v'; vp := x ->> 'p'; end if;
  end if;
  t0 := b.trip_date + left(b.trip_time, 5)::time;
  for c in select trip_date, trip_time from public.bookings
           where driver_id = d.id and status = 'confirmada' and trip_date between b.trip_date - 1 and b.trip_date + 1 loop
    if abs(extract(epoch from (c.trip_date + left(c.trip_time, 5)::time) - t0)) < 1800 then return 'choque'; end if;
  end loop;
  update public.bookings set driver_id = d.id, status = 'confirmada', accepted_at = now(), est_min = p_est_min,
         trip_state = null, state_at = null, drv_vehicle = nullif(vv, ''), drv_plate = nullif(vp, '')
   where id = p_id and driver_id is null and status = 'pendiente' and offered_at is not null;
  if not found then return 'tomada'; end if;
  return 'ok';
end $$;
revoke all on function public.driver_take(uuid, int) from public;
grant execute on function public.driver_take(uuid, int) to authenticated;

-- ===== Parte 5: devolver un servicio (hasta 3 horas antes) =====
create or replace function public.driver_release(p_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare b public.bookings;
begin
  b := (select bk from public.bookings bk where bk.id = p_id and bk.driver_id = public.my_driver_id());
  if b.id is null or b.status <> 'confirmada' then raise exception 'Servicio no encontrado'; end if;
  if b.trip_state is not null then return 'iniciado'; end if;
  if ((b.trip_date + left(b.trip_time, 5)::time) at time zone 'America/Santiago') < now() + interval '3 hours' then return 'tarde'; end if;
  update public.bookings set driver_id = null, status = 'pendiente', accepted_at = null, drv_vehicle = null, drv_plate = null,
         est_min = null, driver_lat = null, driver_lng = null, enroute_sent = false, offered_at = now()
   where id = p_id;
  return 'ok';
end $$;
revoke all on function public.driver_release(uuid) from public;
grant execute on function public.driver_release(uuid) to authenticated;

-- ===== Parte 6: en la Actividad se ve "Aceptó el servicio desde la app" y "Devolvió el servicio" =====
create or replace function public.audit_bk_d1(o public.bookings, n public.bookings, ch jsonb)
returns text[] language plpgsql stable security definer set search_path = public as $$
declare parts text[] := '{}'; dn text;
begin
  if ch ? 'driver_id' and o.driver_id is null and n.driver_id is not null and n.offered_at is not null and n.driver_id = public.my_driver_id() then
    return array['Aceptó el servicio desde la app'];
  end if;
  if ch ? 'driver_id' and n.driver_id is null and o.driver_id = public.my_driver_id() then
    return array['Devolvió el servicio (vuelve a Disponibles)'];
  end if;
  if ch ? 'status' then
    parts := parts || case n.status when 'confirmada' then 'Confirmó' when 'cancelada' then 'Canceló' when 'realizada' then 'Marcó realizada'
      when 'pendiente' then 'Volvió a pendiente' else 'Estado: ' || n.status end;
  end if;
  if ch ? 'driver_id' then
    dn := (select coalesce('Móvil ' || mobile || ' · ', '') || name from public.drivers where id = n.driver_id);
    parts := parts || case when n.driver_id is null then 'Quitó el conductor' else 'Asignó a ' || coalesce(dn, 'conductor') end;
  end if;
  if ch ? 'accepted_at' and n.accepted_at is not null and o.accepted_at is null and not (ch ? 'trip_state') then
    parts := parts || 'Aceptó el servicio'::text;
  end if;
  if ch ? 'trip_state' then
    parts := parts || case n.trip_state when 'en_camino' then 'En camino' when 'llegue' then 'Llegó al retiro' when 'en_viaje' then 'Inició el viaje'
      when 'finalizado' then 'Finalizó el viaje' when 'no_show' then 'Pasajero no se presentó' else 'Estado del viaje: ' || coalesce(n.trip_state, '—') end;
  end if;
  if ch ? 'landed_at' and n.landed_at is not null then parts := parts || 'Marcó vuelo aterrizado'::text; end if;
  return parts;
end $$;
