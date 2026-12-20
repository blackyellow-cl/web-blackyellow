-- Black & Yellow · Google Calendar y alerta de reservas sin conductor
-- La clave real se pega solo en Supabase (no en este archivo).
create table if not exists public.app_secrets (name text primary key, value text not null);
alter table public.app_secrets enable row level security;
revoke all on public.app_secrets from anon, authenticated;
grant select on public.app_secrets to service_role;
insert into public.app_secrets (name, value) values ('calendar_token', 'PEGAR_CLAVE_AQUI')
  on conflict (name) do update set value = excluded.value;

alter table public.bookings add column if not exists unassigned_alert boolean not null default false;
