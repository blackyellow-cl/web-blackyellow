-- Agregar un administrador (cada uno con su propio perfil y nombre).
-- 1) Crea el usuario en Authentication → Users → Add user (correo + contraseña, marca "Auto Confirm User").
-- 2) Cambia el correo y el nombre de abajo y ejecuta esto en SQL Editor.
insert into public.admins (user_id, email, name)
select id, email, 'Nombre Apellido' from auth.users where email = 'correo@ejemplo.cl'
on conflict (user_id) do update set email = excluded.email, name = excluded.name, active = true;

-- Para quitarle el acceso a un administrador sin borrar su historial:
-- update public.admins set active = false where email = 'correo@ejemplo.cl';
