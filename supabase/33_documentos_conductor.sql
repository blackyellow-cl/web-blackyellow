-- 33) Documentos del conductor: foto de perfil, certificado de antecedentes, hoja de vida del conductor,
--     licencia de conducir y cédula de identidad.
--     · El conductor los sube desde la app; la Torre de Control los revisa y aprueba en el panel.
--     · Licencia, cédula y antecedentes guardan su fecha de vencimiento; la app avisa 30 días antes.
--     · Si la licencia o la cédula están vencidas, el conductor no puede aceptar reservas en la app.
--     · La foto aprobada la ve el pasajero en el seguimiento del viaje.
--     · Documentos de cada vehículo (por patente): padrón, permiso de circulación, revisión técnica y SOAP.
--       Con permiso, revisión técnica o SOAP vencidos no puede aceptar reservas con ese vehículo.
--     · Antecedentes y hoja de vida guardan folio y código de verificación (la app los lee del PDF).
--     Pegar cada parte por separado en el editor SQL de Supabase.

-- ===== Parte 1: carpetas de archivos (Storage) =====
insert into storage.buckets (id, name, public) values ('driver-docs', 'driver-docs', false) on conflict (id) do nothing;
insert into storage.buckets (id, name, public) values ('driver-photos', 'driver-photos', true) on conflict (id) do nothing;
drop policy if exists "conductor sube sus documentos" on storage.objects;
create policy "conductor sube sus documentos" on storage.objects for insert to authenticated
  with check (bucket_id in ('driver-docs', 'driver-photos') and (storage.foldername(name))[1] = public.my_driver_id()::text);
drop policy if exists "conductor ve sus documentos" on storage.objects;
create policy "conductor ve sus documentos" on storage.objects for select to authenticated
  using (bucket_id in ('driver-docs', 'driver-photos') and ((storage.foldername(name))[1] = public.my_driver_id()::text or public.is_admin()));

-- ===== Parte 2: tabla de documentos =====
create table if not exists public.driver_docs (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.drivers(id) on delete cascade,
  kind text not null check (kind in ('foto', 'antecedentes', 'hoja_vida', 'licencia', 'cedula', 'padron', 'permiso', 'revision', 'soap')),
  plate text not null default '',
  path text not null,
  path2 text,
  folio text,
  vcode text,
  expires date,
  status text not null default 'pendiente' check (status in ('pendiente', 'aprobado', 'rechazado')),
  note text,
  uploaded_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid,
  unique (driver_id, kind, plate)
);
alter table public.driver_docs enable row level security;
revoke all on public.driver_docs from anon;
grant select on public.driver_docs to authenticated;
drop policy if exists "admin ve documentos" on public.driver_docs;
create policy "admin ve documentos" on public.driver_docs for select to authenticated using (public.is_admin());
alter table public.drivers add column if not exists photo_url text;

-- ===== Parte 3: el conductor ve y guarda sus documentos =====
create or replace function public.driver_docs_list()
returns setof public.driver_docs language sql stable security definer set search_path = public as $$
  select * from public.driver_docs where driver_id = public.my_driver_id() order by kind
$$;
drop function if exists public.driver_doc_save(text, text, date, text, text, text);
create or replace function public.driver_doc_save(p_kind text, p_path text, p_expires date default null, p_plate text default '', p_folio text default null, p_code text default null, p_path2 text default null)
returns void language plpgsql security definer set search_path = public as $$
declare did uuid := public.my_driver_id(); pl text := upper(regexp_replace(coalesce(p_plate, ''), '[^A-Za-z0-9]', '', 'g'));
begin
  if did is null then raise exception 'Tu cuenta de conductor no está activa'; end if;
  if split_part(p_path, '/', 1) <> did::text then raise exception 'Archivo no válido'; end if;
  if p_kind in ('licencia', 'cedula', 'antecedentes', 'permiso', 'revision', 'soap') and p_expires is null then raise exception 'Falta la fecha de vencimiento'; end if;
  if p_kind in ('padron', 'permiso', 'revision', 'soap') and pl = '' then raise exception 'Falta la patente'; end if;
  if p_kind not in ('padron', 'permiso', 'revision', 'soap') then pl := ''; end if;
  if p_path2 is not null and split_part(p_path2, '/', 1) <> did::text then raise exception 'Archivo no válido'; end if;
  if p_kind in ('licencia', 'cedula') and p_path2 is null and p_path !~* '\.pdf$' then raise exception 'Falta el reverso del documento'; end if;
  insert into public.driver_docs (driver_id, kind, plate, path, path2, expires, folio, vcode, status, note, uploaded_at, reviewed_at, reviewed_by)
  values (did, p_kind, pl, p_path, p_path2, p_expires, nullif(trim(p_folio), ''), nullif(trim(p_code), ''), 'pendiente', null, now(), null, null)
  on conflict (driver_id, kind, plate) do update set path = excluded.path, path2 = excluded.path2, expires = excluded.expires, folio = excluded.folio, vcode = excluded.vcode,
    status = 'pendiente', note = null, uploaded_at = now(), reviewed_at = null, reviewed_by = null;
end $$;
-- ===== Parte 3b: vehículos del conductor =====
create or replace function public.driver_vehicles()
returns table(t text, v text, p text) language sql stable security definer set search_path = public as $$
  select coalesce(d.vehicle_type, 'Sedán'), d.vehicle, upper(regexp_replace(coalesce(d.plate, ''), '[^A-Za-z0-9]', '', 'g')) from public.drivers d where d.id = public.my_driver_id() and coalesce(d.plate, '') <> ''
  union all
  select case when x ->> 't' = 'Van' then 'Van' else 'Sedán' end, x ->> 'v', upper(regexp_replace(coalesce(x ->> 'p', ''), '[^A-Za-z0-9]', '', 'g'))
  from public.drivers d, jsonb_array_elements(coalesce(d.vehicles, '[]'::jsonb)) x where d.id = public.my_driver_id() and coalesce(x ->> 'p', '') <> ''
$$;
revoke all on function public.driver_vehicles() from public;
grant execute on function public.driver_vehicles() to authenticated;
-- ===== Parte 3c: permisos de las funciones del conductor =====
revoke all on function public.driver_docs_list() from public;
revoke all on function public.driver_doc_save(text, text, date, text, text, text, text) from public;
grant execute on function public.driver_docs_list() to authenticated;
grant execute on function public.driver_doc_save(text, text, date, text, text, text, text) to authenticated;

-- ===== Parte 4: el panel aprueba o rechaza; la foto aprobada pasa al perfil =====
create or replace function public.admin_doc_review(p_id uuid, p_ok boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare d public.driver_docs; ac record;
begin
  if not public.is_admin() then raise exception 'Solo administradores'; end if;
  update public.driver_docs set status = case when p_ok then 'aprobado' else 'rechazado' end, note = nullif(p_note, ''),
         reviewed_at = now(), reviewed_by = auth.uid()
   where id = p_id returning * into d;
  if not found then raise exception 'Documento no encontrado'; end if;
  if d.kind = 'foto' and p_ok then
    update public.drivers set photo_url = 'https://xgbqatipekvydhgsvezu.supabase.co/storage/v1/object/public/driver-photos/' || d.path where id = d.driver_id;
  end if;
  ac := public.audit_actor();
  insert into public.audit_log(actor_id, actor_name, actor_role, entity, entity_id, action)
  values (ac.a_id, ac.a_name, ac.a_role, 'conductor', d.driver_id,
    (case when p_ok then 'Aprobó ' else 'Rechazó ' end) || case d.kind when 'foto' then 'la foto' when 'antecedentes' then 'el certificado de antecedentes'
      when 'hoja_vida' then 'la hoja de vida del conductor' when 'licencia' then 'la licencia' when 'cedula' then 'la cédula'
      when 'padron' then 'el padrón' when 'permiso' then 'el permiso de circulación' when 'revision' then 'la revisión técnica' else 'el SOAP' end
      || case when d.plate <> '' then ' de ' || d.plate else '' end || coalesce(' (' || nullif(p_note, '') || ')', ''));
end $$;
revoke all on function public.admin_doc_review(uuid, boolean, text) from public;
grant execute on function public.admin_doc_review(uuid, boolean, text) to authenticated;

-- ===== Parte 5: licencia o cédula vencida = no puede aceptar reservas; foto en el seguimiento =====
create or replace function public.driver_docs_block(p_driver uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.driver_docs where driver_id = p_driver and kind in ('licencia', 'cedula')
                 and expires < (now() at time zone 'America/Santiago')::date)
$$;
revoke all on function public.driver_docs_block(uuid) from public;
create or replace function public.vehicle_docs_block(p_driver uuid, p_plate text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.driver_docs where driver_id = p_driver and kind in ('permiso', 'revision', 'soap')
                 and plate = upper(regexp_replace(coalesce(p_plate, ''), '[^A-Za-z0-9]', '', 'g'))
                 and expires < (now() at time zone 'America/Santiago')::date)
$$;
revoke all on function public.vehicle_docs_block(uuid, text) from public;
create or replace function public.trip_driver_photo(p_ref text, p_last4 text)
returns text language sql stable security definer set search_path = public as $$
  select d.photo_url from public.bookings b join public.drivers d on d.id = b.driver_id
  where length(coalesce(p_ref, '')) = 8 and length(coalesce(p_last4, '')) = 4
    and upper(left(b.id::text, 8)) = upper(p_ref)
    and right(regexp_replace(b.phone, '\D', '', 'g'), 4) = p_last4
    and b.status = 'confirmada'
  limit 1
$$;
revoke all on function public.trip_driver_photo(text, text) from public;
grant execute on function public.trip_driver_photo(text, text) to anon, authenticated;

-- ===== Parte 6: aceptar servicios revisa que la licencia y la cédula estén vigentes =====
create or replace function public.driver_take(p_id uuid, p_est_min int default null)
returns text language plpgsql security definer set search_path = public as $$
declare d public.drivers; b public.bookings; vv text; vp text; x jsonb; t0 timestamp; c record;
begin
  d := (select dr from public.drivers dr where dr.id = public.my_driver_id() and dr.active);
  if d.id is null then raise exception 'Tu cuenta de conductor no está activa'; end if;
  b := (select bk from public.bookings bk where bk.id = p_id);
  if b.id is null or b.driver_id is not null or b.status <> 'pendiente' or b.offered_at is null then return 'tomada'; end if;
  if public.driver_docs_block(d.id) then return 'docs'; end if;
  if b.offered_at > now() - interval '5 minutes' and not public.driver_prio(d.id) then return 'espera'; end if;
  if not public.driver_fits(d, b.vehicle, b.service) then raise exception 'Este servicio es para otro tipo de vehículo'; end if;
  if coalesce(d.vehicle_type, 'Sedán') = b.vehicle then vv := d.vehicle; vp := d.plate;
  else
    x := (select e from jsonb_array_elements(coalesce(d.vehicles, '[]'::jsonb)) e where e ->> 't' = b.vehicle limit 1);
    if x is null and coalesce(d.vehicle_type, 'Sedán') = 'Van' then vv := d.vehicle; vp := d.plate;
    elsif x is null then x := (select e from jsonb_array_elements(coalesce(d.vehicles, '[]'::jsonb)) e where e ->> 't' = 'Van' limit 1); end if;
    if x is not null then vv := x ->> 'v'; vp := x ->> 'p'; end if;
  end if;
  if public.vehicle_docs_block(d.id, vp) then return 'vdocs'; end if;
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
