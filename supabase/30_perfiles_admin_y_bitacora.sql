-- 30) Perfil para cada administrador y bitácora: quién hizo cada gestión en reservas y conductores.
-- Ejecutar en 5 bloques.

-- ===== Bloque 1 de 5: perfil de administrador =====
alter table public.admins add column if not exists name text;
alter table public.admins add column if not exists email text;
alter table public.admins add column if not exists active boolean not null default true;
update public.admins a set email = u.email from auth.users u where u.id = a.user_id and a.email is null;

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as
$$ select exists (select 1 from public.admins where user_id = auth.uid() and active) $$;

drop policy if exists "admins ven admins" on public.admins;
create policy "admins ven admins" on public.admins for select to authenticated using (public.is_admin());

-- El administrador pone su propio nombre (se muestra en la bitácora)
create or replace function public.admin_set_name(p_name text)
returns text language sql security definer set search_path = public as $$
  update public.admins set name = nullif(trim(left(p_name, 60)), '') where user_id = auth.uid() returning name
$$;
revoke all on function public.admin_set_name(text) from public;
grant execute on function public.admin_set_name(text) to authenticated;

-- ===== Bloque 2 de 5: bitácora =====
create table if not exists public.audit_log (
  id bigserial primary key,
  at timestamptz not null default now(),
  actor_id uuid,
  actor_name text,
  actor_role text,            -- admin · conductor · cliente · sistema
  entity text not null,       -- reserva · conductor
  entity_id uuid,
  action text not null,       -- texto corto para leer
  detail jsonb
);
create index if not exists audit_log_entity on public.audit_log (entity_id, at desc);
create index if not exists audit_log_at on public.audit_log (at desc);
alter table public.audit_log enable row level security;
drop policy if exists "admin lee bitacora" on public.audit_log;
create policy "admin lee bitacora" on public.audit_log for select to authenticated using (public.is_admin());
revoke insert, update, delete on public.audit_log from anon, authenticated;
grant select on public.audit_log to authenticated;

-- Quién está haciendo el cambio
create or replace function public.audit_actor(out a_id uuid, out a_name text, out a_role text)
language plpgsql stable security definer set search_path = public as $$
declare d record;
begin
  a_id := auth.uid();
  if a_id is null then a_name := 'Sistema'; a_role := 'sistema'; return; end if;
  select coalesce(nullif(name, ''), email, 'Administrador') into a_name from public.admins where user_id = a_id;
  if found then a_role := 'admin'; return; end if;
  select id, name, mobile into d from public.drivers where id = public.my_driver_id();
  if found then a_name := coalesce('Móvil ' || d.mobile || ' · ', '') || d.name; a_role := 'conductor'; return; end if;
  a_name := 'Cliente'; a_role := 'cliente';
end $$;

-- ===== Bloque 3 de 5: registro automático de cambios en reservas =====
create or replace function public.audit_bk_d1(o public.bookings, n public.bookings, ch jsonb)
returns text[] language plpgsql stable security definer set search_path = public as $$
declare parts text[] := '{}'; dn text;
begin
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

create or replace function public.audit_bk_d2(o public.bookings, n public.bookings, ch jsonb)
returns text[] language plpgsql stable set search_path = public as $$
declare parts text[] := '{}'; k text; ed text[] := '{}';
begin
  if ch ? 'fare' then parts := parts || ('Valor ' || coalesce('$' || replace(to_char(o.fare, 'FM999,999,999'), ',', '.'), '—')
    || ' → ' || coalesce('$' || replace(to_char(n.fare, 'FM999,999,999'), ',', '.'), '—')); end if;
  if ch ? 'payment' then parts := parts || ('Pago: ' || coalesce(o.payment, '—') || ' → ' || coalesce(n.payment, '—')); end if;
  if ch ? 'no_commission' then parts := parts || (case when coalesce(n.no_commission, false)
    then 'Marcó sin comisión' || coalesce(' (' || n.no_commission_reason || ')', '') else 'Volvió a cobrar comisión' end); end if;
  if ch ? 'voucher_status' then parts := parts || ('Vale: ' || coalesce(n.voucher_status, '—')); end if;
  if ch ? 'invoice_status' then parts := parts || ('Factura: ' || coalesce(n.invoice_status, '—')); end if;
  foreach k in array array['trip_date','trip_time','origin','destination','pax','bags','vehicle','service','direction','flight','name','phone','email'] loop
    if ch ? k then ed := ed || case k when 'trip_date' then 'fecha' when 'trip_time' then 'hora' when 'origin' then 'origen'
      when 'destination' then 'destino' when 'pax' then 'pasajeros' when 'bags' then 'maletas' when 'vehicle' then 'vehículo'
      when 'service' then 'servicio' when 'direction' then 'trayecto' when 'flight' then 'vuelo' when 'name' then 'nombre'
      when 'phone' then 'teléfono' else 'correo' end; end if;
  end loop;
  if array_length(ed, 1) > 0 then parts := parts || ('Editó ' || array_to_string(ed, ', ')); end if;
  return parts;
end $$;

create or replace function public.audit_bookings()
returns trigger language plpgsql security definer set search_path = public as $$
declare ac record; o jsonb; n jsonb; ch jsonb := '{}'; parts text[]; k text;
  tracked text[] := array['status','driver_id','trip_state','accepted_at','fare','payment','trip_date','trip_time','origin','destination',
    'pax','bags','vehicle','service','direction','flight','name','phone','email','drv_vehicle','drv_plate','voucher_status','invoice_status','landed_at','no_commission'];
begin
  ac := public.audit_actor();
  if tg_op = 'INSERT' then
    insert into public.audit_log(actor_id, actor_name, actor_role, entity, entity_id, action, detail)
    values (ac.a_id, ac.a_name, ac.a_role, 'reserva', new.id,
      case when ac.a_role = 'admin' then 'Creó la reserva' else 'Reserva recibida (' || coalesce(new.source, 'web') || ')' end,
      jsonb_build_object('valor', new.fare, 'pago', new.payment));
    return new;
  elsif tg_op = 'DELETE' then
    insert into public.audit_log(actor_id, actor_name, actor_role, entity, entity_id, action, detail)
    values (ac.a_id, ac.a_name, ac.a_role, 'reserva', old.id, 'Eliminó el viaje',
      jsonb_build_object('fecha', old.trip_date, 'hora', old.trip_time, 'origen', old.origin, 'destino', old.destination, 'valor', old.fare));
    return old;
  end if;
  o := to_jsonb(old); n := to_jsonb(new);
  foreach k in array tracked loop
    if (o -> k) is distinct from (n -> k) then ch := ch || jsonb_build_object(k, jsonb_build_array(o -> k, n -> k)); end if;
  end loop;
  if ch = '{}'::jsonb then return new; end if;
  if ac.a_role = 'admin' and new.driver_id is not null and new.driver_id = public.my_driver_id()
     and (ch - array['trip_state','accepted_at','landed_at','status']) = '{}'::jsonb then
    ac.a_name := (select coalesce('Móvil ' || mobile || ' · ', '') || name from public.drivers where id = new.driver_id);
    ac.a_role := 'conductor';
  end if;
  parts := public.audit_bk_d1(old, new, ch) || public.audit_bk_d2(old, new, ch);
  if array_length(parts, 1) is null then parts := array['Actualizó datos']; end if;
  insert into public.audit_log(actor_id, actor_name, actor_role, entity, entity_id, action, detail)
  values (ac.a_id, ac.a_name, ac.a_role, 'reserva', new.id, array_to_string(parts, ' · '), ch);
  return new;
end $$;

drop trigger if exists audit_bookings on public.bookings;
create trigger audit_bookings after insert or update or delete on public.bookings for each row execute function public.audit_bookings();

-- ===== Bloque 4 de 5: registro de cambios en conductores =====
create or replace function public.audit_drivers()
returns trigger language plpgsql security definer set search_path = public as $$
declare ac record; o jsonb; n jsonb; ch jsonb := '{}'; k text; act text;
  tracked text[] := array['name','phone','email','mobile','vehicle_type','vehicle','plate','vehicles','active'];
begin
  ac := public.audit_actor();
  if tg_op = 'INSERT' then
    insert into public.audit_log(actor_id, actor_name, actor_role, entity, entity_id, action)
    values (ac.a_id, ac.a_name, ac.a_role, 'conductor', new.id, 'Agregó al conductor ' || coalesce('Móvil ' || new.mobile || ' · ', '') || new.name);
    return new;
  elsif tg_op = 'DELETE' then
    insert into public.audit_log(actor_id, actor_name, actor_role, entity, entity_id, action)
    values (ac.a_id, ac.a_name, ac.a_role, 'conductor', old.id, 'Eliminó al conductor ' || old.name);
    return old;
  end if;
  o := to_jsonb(old); n := to_jsonb(new);
  foreach k in array tracked loop
    if (o -> k) is distinct from (n -> k) then ch := ch || jsonb_build_object(k, jsonb_build_array(o -> k, n -> k)); end if;
  end loop;
  if ch = '{}'::jsonb then return new; end if;   -- "En servicio" y ubicación no se registran
  act := case when ch ? 'active' then (case when new.active then 'Activó' else 'Desactivó' end) || ' al conductor ' else 'Editó al conductor ' end
         || coalesce('Móvil ' || new.mobile || ' · ', '') || new.name;
  insert into public.audit_log(actor_id, actor_name, actor_role, entity, entity_id, action, detail)
  values (ac.a_id, ac.a_name, ac.a_role, 'conductor', new.id, act, ch);
  return new;
end $$;
drop trigger if exists audit_drivers on public.drivers;
create trigger audit_drivers after insert or update or delete on public.drivers for each row execute function public.audit_drivers();

-- ===== Bloque 5 de 5: perfil principal (dueño) que agrega y desactiva administradores =====
alter table public.admins add column if not exists is_owner boolean not null default false;
update public.admins set is_owner = true where lower(email) = 'reservasblackyellow@gmail.com';

create or replace function public.is_owner()
returns boolean language sql stable security definer set search_path = public as
$$ select exists (select 1 from public.admins where user_id = auth.uid() and active and is_owner) $$;
grant execute on function public.is_owner() to authenticated;

create or replace function public.admin_set_active(p_user uuid, p_active boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Solo el perfil principal puede hacer esto'; end if;
  if p_user = auth.uid() then raise exception 'No puedes desactivar tu propio perfil'; end if;
  update public.admins set active = p_active where user_id = p_user and not is_owner;
  if not found then raise exception 'Administrador no encontrado'; end if;
  insert into public.audit_log(actor_id, actor_name, actor_role, entity, entity_id, action)
  select auth.uid(), (select coalesce(nullif(name,''), email) from public.admins where user_id = auth.uid()), 'admin', 'administrador', p_user,
         (case when p_active then 'Activó al administrador ' else 'Desactivó al administrador ' end) || coalesce(nullif(name,''), email)
    from public.admins where user_id = p_user;
end $$;
revoke all on function public.admin_set_active(uuid, boolean) from public;
grant execute on function public.admin_set_active(uuid, boolean) to authenticated;

-- Solo para el servidor (agregar administradores desde el panel)
create or replace function public.auth_user_id(p_email text)
returns uuid language sql stable security definer set search_path = public, auth as
$$ select id from auth.users where lower(email) = lower(trim(p_email)) limit 1 $$;
revoke all on function public.auth_user_id(text) from public, anon, authenticated;
grant execute on function public.auth_user_id(text) to service_role;
