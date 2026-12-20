-- Agregar un administrador.
-- 1) Crea el usuario en Authentication → Users → Add user (correo + contraseña, marca "Auto Confirm User").
-- 2) Cambia el correo de abajo y ejecuta esto en SQL Editor.
insert into public.admins (user_id)
select id from auth.users where email = 'reservasblackyellow@gmail.com'
on conflict do nothing;
