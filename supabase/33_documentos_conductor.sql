-- 33) Documentos del conductor: foto de perfil, certificado de antecedentes, hoja de vida del conductor,
--     licencia de conducir y cédula de identidad.
--     · El conductor los sube desde la app; la Torre de Control los revisa y aprueba en el panel.
--     · Licencia, cédula y antecedentes guardan su fecha de vencimiento; la app avisa 30 días antes.
--     · Si la licencia o la cédula están vencidas, el conductor no puede aceptar reservas en la app.
--     · La foto aprobada la ve el pasajero en el seguimiento del viaje.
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
  kind text not null check (kind in ('foto', 'antecedentes', 'hoja_vida', 'licencia', 'cedula')),
  path text not null,
  expires date,
  status text not null default 'pendiente' check (status in ('pendiente', 'aprobado', 'rechazado')),
  note text,
  uploaded_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid,
  unique (driver_id, kind)
);
alter table public.driver_docs enable row level security;
drop policy if exists "admin ve documentos" on public.driver_docs;
create policy "admin ve documentos" on public.driver_docs for select to authenticated using (public.is_admin());
alter table public.drivers add column if not exists photo_url text;

-- ===== Parte 3: el conductor ve y guarda sus documentos =====
create or replace function public.driver_docs_list()
returns setof public.driver_docs language sql stable security definer set search_path = public as $$
  select * from public.driver_docs where driver_id = public.my_driver_id() order by kind
$$;
create or replace function public.driver_doc_save(p_kind text, p_path text, p_expires date default null)
returns void language plpgsql security definer set search_path = public as $$
declare did uuid := public.my_driver_id();
begin
  if did is null then raise exception 'Tu cuenta de conductor no está activa'; end if;
  if split_part(p_path, '/', 1) <> did::text then raise exception 'Archivo no válido'; end if;
  if p_kind in ('licencia', 'cedula', 'antecedentes') and p_expires is null then raise exception 'Falta la fecha de vencimiento'; end if;
  insert into public.driver_docs (driver_id, kind, path, expires, status, note, uploaded_at, reviewed_at, reviewed_by)
  values (did, p_kind, p_path, p_expires, 'pendiente', null, now(), null, null)
  on conflict (driver_id, kind) do update set path = excluded.path, expires = excluded.expires, status = 'pendiente',
    note = null, uploaded_at = now(), reviewed_at = null, reviewed_by = null;
end $$;
revoke all on function public.driver_docs_list() from public;
revoke all on function public.driver_doc_save(text, text, date) from public;
grant execute on function public.driver_docs_list() to authenticated;
grant execute on function public.driver_doc_save(text, text, date) to authenticated;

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
      when 'hoja_vida' then 'la hoja de vida del conductor' when 'licencia' then 'la licencia' else 'la cédula' end || coalesce(' (' || nullif(p_note, '') || ')', ''));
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
